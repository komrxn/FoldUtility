import AppKit
import Carbon
import FoldCore
import MetalKit
import ScreenCaptureKit
import ServiceManagement
import SwiftUI

/// Main-actor adapter. The reducer alone decides desktop lifecycle; Preview owns no capture.
@MainActor final class AppModel: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var starting = false
    @Published private(set) var phase: EffectPhase = .disabled
    @Published var status = "Ready to preview. Apply to arm the lid effect."
    var statusText: String { language.text(status, status) }
    @Published private(set) var sensorAngle: Double?
    @Published private(set) var sensorStatus: SensorStatus = .missing
    private var latestSensorAngle: Double?
    private var lastSensorRead: TimeInterval?
    @Published var studioVisible = false {
        didSet {
            if !studioVisible {
                previewPlaying = false
                previewFollowsLid = false
            }
            updateBudget()
            updateTimer()
        }
    }
    @Published var previewAngle = 95.0
    @Published var previewPlaying = false {
        didSet {
            if oldValue && !previewPlaying { previewAngle = animatedPreviewAngle }
            updateBudget()
            updateTimer()
        }
    }
    @Published var previewFollowsLid = false {
        didSet {
            if oldValue && !previewFollowsLid { previewAngle = animatedPreviewAngle }
            if previewFollowsLid {
                previewPlaying = false
                previewMotion = DisplayMotion()
                animatedPreviewAngle = latestSensorAngle ?? draftTuning.workingAngle
                previewMotion.reset(to: animatedPreviewAngle)
                if let latestSensorAngle, let lastSensorRead {
                    previewMotion.ingest(LidSample(degrees: latestSensorAngle, timestamp: lastSensorRead))
                }
                lastPreviewFrame = ProcessInfo.processInfo.systemUptime
            }
            updateBudget()
        }
    }
    @Published var draftTuning = Tuning()
    @Published private(set) var appliedTuning = Tuning()
    @Published var selectedStyle: EffectStyle = .frost {
        willSet { draftsByStyle[selectedStyle] = draftTuning.sanitized() }
        didSet {
            draftTuning = draftsByStyle[selectedStyle] ?? Tuning.defaults(for: selectedStyle)
            saveSettings()
        }
    }
    @Published private(set) var appliedStyle: EffectStyle = .frost
    @Published var sound = false {
        didSet {
            openingSound.enabled = sound
            saveSettings()
        }
    }
    @Published var holdEffect = false {
        didSet {
            machine.holdEffect = holdEffect
            saveSettings()
        }
    }
    @Published var language: AppLanguage = .english { didSet { saveSettings() } }
    let compatibilityCatalog: CompatibilityCatalog?
    let modelIdentifier = SystemModel.identifier
    var compatibility: CompatibilityAssessment {
        compatibilityCatalog?.assessment(modelIdentifier: modelIdentifier, runtime: sensorStatus)
            ?? CompatibilityAssessment(
                category: .unknown, automaticAvailable: sensorStatus == .connected,
                evidence: "Catalogue unavailable; runtime sensor read determines availability.", testedOS: nil
            )
    }
    @Published private(set) var openAtLogin = SMAppService.mainApp.status == .enabled
    @Published private(set) var wantsEnabled = false
    let frames = FrameStore()
    let previewFrames = FrameStore()
    let sensor: LidSensor
    let capture: DesktopCapture
    let permission: PermissionCoordinator
    let session: SessionMonitor
    private let loginItem: LoginItemController
    private let openingSound = OpeningSoundController()
    private let desktop = OverlayController()
    var overlay: OverlayWindow? { desktop.window }
    var renderer: BendRenderer? { desktop.renderer }
    var workBudget: WorkBudget { budget }
    var scheduledTimerFPS: Int { timerFPS }
    private var machine = EffectStateMachine()
    private var timer: Timer?
    private var timerFPS = 0
    private var governor = EnergyGovernor()
    private var measuredGPU: Double?
    private var lastGPUCheck = 0.0
    private var lastBudgetRefresh = 0.0
    private var sessionTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var shutdownTask: Task<Void, Never>?
    private var renderAngle = 105.0
    private var opacity = 1.0
    private var dimensions = RenderDimensions.preview
    private var playStart: TimeInterval = 0
    private var animatedPreviewAngle = 95.0
    private var previewMotion = DisplayMotion()
    private var lastPreviewFrame: TimeInterval?
    private var budget = EnergyPolicy.budget(for: EnergyInput(phase: .disabled))
    private var restoringPreferences = true
    private let preferences: Preferences
    private var saved = SavedSettings()
    private var draftsByStyle: [EffectStyle: Tuning] = [:]
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init(
        defaults: UserDefaults = .standard, sensor: LidSensor? = nil, backend: (any CaptureBackend)? = nil,
        permission: PermissionCoordinator? = nil, session: SessionMonitor? = nil,
        loginItem: LoginItemController? = nil
    ) {
        self.session = session ?? SessionMonitor()
        self.loginItem = loginItem ?? LoginItemController()
        preferences = Preferences(defaults: defaults)
        let loaded = preferences.load()
        saved = loaded
        var catalogueWarning: String?
        do { compatibilityCatalog = try CompatibilityCatalog.bundled() } catch {
            compatibilityCatalog = nil
            catalogueWarning = "Compatibility catalogue could not be loaded: \(error.localizedDescription)"
        }
        self.sensor = sensor ?? LidSensor()
        self.permission = permission ?? PermissionCoordinator()
        capture = DesktopCapture(frames: frames, backend: backend)
        draftsByStyle = Dictionary(
            uniqueKeysWithValues: EffectStyle.allCases.map {
                ($0, loaded.tuningByStyle[$0.rawValue] ?? Tuning.defaults(for: $0))
            })
        selectedStyle = loaded.selectedStyle
        appliedStyle = loaded.appliedStyle
        draftTuning = loaded.tuningByStyle[selectedStyle.rawValue] ?? Tuning()
        appliedTuning = loaded.tuningByStyle[appliedStyle.rawValue] ?? Tuning()
        machine.tuning = appliedTuning
        renderAngle = appliedTuning.workingAngle
        previewAngle = draftTuning.workingAngle
        sound = loaded.soundEnabled
        openingSound.enabled = sound
        holdEffect = loaded.holdEffect
        machine.holdEffect = holdEffect
        language = loaded.language
        if let warning = preferences.loadWarning ?? catalogueWarning { status = warning }
        restoringPreferences = false
        self.sensor.setPollingHz(0)
        self.sensor.start { [weak self] event in self?.receiveSensor(event) }
        capture.onError = { [weak self] generation, error in
            guard let self, generation == self.machine.generation else { return }
            self.status = "Capture stopped: \(error.localizedDescription)"
            self.send(.captureFailed(requiresUserAction: Self.requiresUserAction(error)))
        }
        capture.onFirstFrame = { [weak self] generation in self?.send(.captureReady(generation: generation)) }
        observeSystemEvents()
        if loaded.enabledIntent {
            send(.enable)
            if !self.permission.allowAutomaticStart {
                status = "Screen Recording is required. Apply when you are ready to allow access."
                send(.captureFailed(requiresUserAction: true))
            }
        }
        if !self.session.isActive { interruptSession() }
    }
    deinit {
        sessionTask?.cancel()
        retryTask?.cancel()
        timer?.invalidate()
        sensor.stop()
        for (center, observer) in observers { center.removeObserver(observer) }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
    private func saveSettings() {
        guard !restoringPreferences else { return }
        saved.selectedStyle = selectedStyle
        saved.appliedStyle = appliedStyle
        saved.enabledIntent = wantsEnabled
        saved.soundEnabled = sound
        saved.holdEffect = holdEffect
        saved.language = language
        do { try preferences.save(saved) } catch {
            status = "Settings could not be saved: \(error.localizedDescription)"
        }
    }
    private func receiveSensor(_ event: SensorEvent) {
        switch event {
        case .sample(let sample):
            let now = ProcessInfo.processInfo.systemUptime
            guard sample.degrees.isFinite, (0...180).contains(sample.degrees), sample.timestamp.isFinite,
                (0...0.5).contains(now - sample.timestamp)
            else { return }
            latestSensorAngle = sample.degrees
            lastSensorRead = sample.timestamp
            if studioVisible {
                if sensorAngle != sample.degrees { sensorAngle = sample.degrees }
                if previewFollowsLid { previewMotion.ingest(sample) }
            }
            send(.sample(sample))
        case .status(let value):
            if sensorStatus != value { sensorStatus = value }
            if value != .connected {
                lastSensorRead = nil
                latestSensorAngle = nil
                sensorAngle = nil
                previewMotion = DisplayMotion()
                animatedPreviewAngle = draftTuning.workingAngle
                previewMotion.reset(to: animatedPreviewAngle)
            }
            send(.sensorStatus(value))
        }
    }
    private func send(_ event: EffectEvent) {
        let oldPhase = phase
        if case .sample(let sample) = event, sample.degrees >= appliedTuning.workingAngle,
            oldPhase == .active || oldPhase == .settling
        {
            openingSound.handle(.opened, workingAngle: appliedTuning.workingAngle)
        }
        let commands = machine.reduce(event, now: ProcessInfo.processInfo.systemUptime)
        if machine.phase == .active, oldPhase != .active && oldPhase != .settling {
            openingSound.handle(.visible, workingAngle: appliedTuning.workingAngle)
        }
        switch event {
        case .captureReady: break
        case .sample(let sample):
            openingSound.handle(.sample(sample.degrees), workingAngle: appliedTuning.workingAngle)
        case .pause: openingSound.handle(.paused, workingAngle: appliedTuning.workingAngle)
        case .sleep, .sessionLost, .captureFailed, .thermalCritical:
            openingSound.handle(.interrupted, workingAngle: appliedTuning.workingAngle)
        case .tick:
            if oldPhase == .settling && machine.phase == .armed {
                openingSound.handle(.autoCleared, workingAngle: appliedTuning.workingAngle)
            }
        default: break
        }
        if phase != machine.phase { phase = machine.phase }
        if phase == .suspended {
            previewPlaying = false
            previewFollowsLid = false
        }
        if phase != .needsAttention {
            retryTask?.cancel()
            retryTask = nil
        }
        if phase == .needsAttention, oldPhase != phase {
            let generation = machine.generation
            retryTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard let self, self.machine.generation == generation else { return }
                self.send(.tick)
            }
        }
        if wantsEnabled != machine.enabledIntent {
            wantsEnabled = machine.enabledIntent
            saveSettings()
            updatePauseShortcut()
        }
        let ready = phase == .armed || phase == .active || phase == .settling
        if enabled != ready { enabled = ready }
        if starting != (phase == .preparing) { starting = phase == .preparing }
        for command in commands {
            switch command {
            case .stopCapture: invalidateCapture()
            case .hideOverlay: desktop.hideAndRelease()
            case .startCapture(let generation): startCapture(generation: generation)
            case .arm: status = "Armed. Closing prepares capture; the effect appears below the working angle."
            case .render(let angle, let alpha):
                renderAngle = angle
                opacity = alpha
                // The first draw may only use a fresh frame from this generation.
                if phase != .preparing, frames.snapshot?.generation == machine.generation {
                    desktop.show(fps: max(1, budget.renderFPS))
                }
            case .attention(let reason):
                if reason == .sensor { status = "The lid sensor is unavailable or stopped responding." }
                if reason == .thermal { status = "Paused while your Mac cools down." }
            }
        }
        if phase != oldPhase
            || ((phase == .active || phase == .settling || phase == .preparing)
                && ProcessInfo.processInfo.systemUptime - lastBudgetRefresh >= 0.5)
        {
            updateBudget()
        }
        updateTimer()
    }
    private func invalidateCapture() {
        let pending = sessionTask
        pending?.cancel()
        sessionTask = nil
        let previousShutdown = shutdownTask
        let drain = capture.invalidate()
        shutdownTask = Task {
            await previousShutdown?.value
            await drain.value
            await pending?.value
        }
    }
    private func startCapture(generation: UInt64) {
        let previousShutdown = shutdownTask
        sessionTask = Task { [weak self] in
            await previousShutdown?.value
            guard let self, self.machine.generation == generation, self.phase == .preparing, !Task.isCancelled
            else { return }
            guard self.permission.allowAutomaticStart else {
                self.status = "Allow Screen Recording in System Settings, then Apply again."
                self.send(.captureFailed(requiresUserAction: true))
                return
            }
            guard let screen = DisplaySelector.builtInScreen, let displayID = screen.displayID else {
                self.status = "The active built-in display is unavailable."
                self.send(.captureFailed(requiresUserAction: true))
                return
            }
            do {
                self.dimensions = RenderDimensions.forDisplay(displayID)
                self.desktop.onFailure = { [weak self] error in
                    guard let self, self.machine.generation == generation else { return }
                    self.status = "Rendering stopped: \(error.localizedDescription)"
                    self.send(.captureFailed(requiresUserAction: true))
                }
                try self.desktop.prepare(screen: screen, frames: self.frames) { [weak self] in
                    self?.parameters() ?? BendParameters()
                }
                self.desktop.renderer?.beforeDraw = { [weak self] in self?.send(.tick) }
                self.desktop.applyBudget(self.budget)
                guard let windowID = self.desktop.windowID else { throw CaptureError.overlayUnavailable }
                try await self.capture.start(
                    displayID: displayID, excludingWindowIDs: [windowID], generation: generation)
                guard self.machine.generation == generation, !Task.isCancelled else { return }
                // SCK start completion is not a frame. onFirstFrame owns the preparing → active transition.
            } catch is CancellationError {
                return
            } catch {
                guard self.machine.generation == generation, !Task.isCancelled else { return }
                self.status = "Could not capture the desktop: \(error.localizedDescription)"
                self.send(.captureFailed(requiresUserAction: Self.requiresUserAction(error)))
            }
        }
    }
    private func updateBudget() {
        let now = ProcessInfo.processInfo.systemUptime
        lastBudgetRefresh = now
        var input = EnergyInput(phase: phase)
        input.studioVisible = studioVisible
        input.previewMoving = previewPlaying || previewFollowsLid
        input.previewFollowsLid = previewFollowsLid
        input.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        input.displayHz = DisplaySelector.builtInScreen?.maximumFramesPerSecond ?? 60
        if renderer == nil {
            measuredGPU = nil
            lastGPUCheck = 0
        } else if now - lastGPUCheck >= 0.5 {
            let times = renderer?.metrics.gpuMilliseconds.sorted() ?? []
            measuredGPU = times.count >= 20 ? times[Int(Double(times.count - 1) * 0.95)] : nil
            lastGPUCheck = now
        }
        input.gpuP95Milliseconds = measuredGPU
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: input.thermal = .nominal
        case .fair: input.thermal = .fair
        case .serious: input.thermal = .serious
        case .critical: input.thermal = .critical
        @unknown default: input.thermal = .serious
        }
        let changed = governor.budget(for: input, now: now)
        sensor.setPollingHz(changed.pollingHz)
        if changed.captureFPS > 0,
            changed.captureFPS != budget.captureFPS
                || changed.maximumDrawableDimension != budget.maximumDrawableDimension
        {
            Task { [weak self] in
                await self?.capture.setBudget(
                    fps: changed.captureFPS,
                    maximumDimension: changed.maximumDrawableDimension)
            }
        }
        desktop.applyBudget(changed)
        budget = changed
        updateTimer()
    }
    private func updateTimer() {
        // Preparing has no visible MTKView yet. Both visible animations advance
        // on their display callbacks rather than a second, independent clock.
        guard phase == .preparing else {
            timer?.invalidate()
            timer = nil
            timerFPS = 0
            return
        }
        let fps = 30
        guard timer == nil || timerFPS != fps else { return }
        timer?.invalidate()
        timerFPS = fps
        let timer = Timer(timeInterval: 1 / Double(fps), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        self.timer = timer
        timer.tolerance = 0.001
        RunLoop.main.add(timer, forMode: .common)
    }
    private func tick() {
        if phase != .active && phase != .settling { send(.tick) }
    }
    func advancePreviewFrame() {
        guard studioVisible, previewPlaying || previewFollowsLid else {
            lastPreviewFrame = nil
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(1 / 15.0, max(1 / 240.0, now - (lastPreviewFrame ?? now)))
        lastPreviewFrame = now
        if previewPlaying, studioVisible {
            let t = (now - playStart) / 4.2
            if t >= 1 {
                animatedPreviewAngle = draftTuning.workingAngle
                previewPlaying = false
            } else {
                animatedPreviewAngle =
                    draftTuning.workingAngle - (draftTuning.workingAngle - 18) * pow(sin(t * .pi), 2)
            }
        } else if previewFollowsLid {
            animatedPreviewAngle = previewMotion.advance(now: now, dt: dt, maximumAngle: 180)
        }
        if now - lastBudgetRefresh >= 0.5 { updateBudget() }
    }
    func enable() {
        send(.enable)
        if !session.isActive {
            interruptSession()
            return
        }
        sensor.reconnect()
        guard permission.requestForUserApply() else {
            status = "Screen Recording was not granted. Preview remains available."
            send(.captureFailed(requiresUserAction: true))
            return
        }
    }
    func disable(message: String = "Paused. Your desktop is back to normal.", preserveIntent: Bool = false) {
        send(preserveIntent ? .sessionLost : .pause)
        status = message
    }
    func playPreview() {
        guard studioVisible else { return }
        previewFollowsLid = false
        playStart = ProcessInfo.processInfo.systemUptime
        lastPreviewFrame = playStart
        animatedPreviewAngle = draftTuning.workingAngle
        previewPlaying = true
    }
    func parameters(preview: Bool = false) -> BendParameters {
        let tuning = (preview ? draftTuning : appliedTuning).sanitized()
        var p = BendParameters()
        p.angleDegrees = Float(preview ? displayedPreviewAngle : renderAngle)
        p.workingAngle = Float(preview ? tuning.workingAngle : machine.referenceAngle)
        p.perspective = Float(tuning.perspective)
        p.stretch = Float(tuning.stretch)
        p.blur = Float(tuning.blur)
        p.blurStarts = Float(tuning.blurStarts)
        p.blurSpread = Float(tuning.blurSpread)
        p.shadow = Float(tuning.shadow)
        p.style = Float(EffectStyle.allCases.firstIndex(of: preview ? selectedStyle : appliedStyle) ?? 2)
        let size = preview ? RenderDimensions.preview.meters : dimensions.meters
        p.displayWidthMeters = size.x
        p.displayHeightMeters = size.y
        p.opacity = Float(preview ? 1 : opacity)
        return p
    }
    var displayedPreviewAngle: Double {
        previewPlaying || previewFollowsLid ? animatedPreviewAngle : previewAngle
    }
    func resetDraft() { draftTuning = Tuning.defaults(for: selectedStyle) }
    func useCurrentAngle() {
        guard let angle = latestSensorAngle, let lastSensorRead,
            ProcessInfo.processInfo.systemUptime - lastSensorRead <= 0.5, sensorStatus == .connected,
            (40...120).contains(angle)
        else {
            status = language.text(
                "A fresh angle between 40° and 120° is required.", "Нужен свежий угол в диапазоне 40–120°.")
            return
        }
        draftTuning.workingAngle = angle
    }
    func applyDraft() async {
        draftTuning = draftTuning.sanitized()
        draftsByStyle[selectedStyle] = draftTuning
        appliedTuning = draftTuning
        appliedStyle = selectedStyle
        saved.tuningByStyle[selectedStyle.rawValue] = appliedTuning
        machine.tuning = appliedTuning
        saveSettings()
        guard compatibility.automaticAvailable else {
            status = language.text(
                "This Mac has no readable lid-angle sensor. Manual Preview remains available.",
                "Датчик угла крышки недоступен. Ручной Preview работает.")
            return
        }
        enable()
    }
    func setOpenAtLogin(_ on: Bool) {
        do {
            try loginItem.setEnabled(on)
        } catch { status = "Could not change Open at login: \(error.localizedDescription)" }
        if loginItem.requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        refreshOpenAtLogin()
    }
    func refreshOpenAtLogin() { openAtLogin = loginItem.enabled }
    private static func requiresUserAction(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == SCStreamErrorDomain
            && [
                SCStreamError.Code.userDeclined.rawValue, SCStreamError.Code.userStopped.rawValue,
                SCStreamError.Code.missingEntitlements.rawValue,
            ].contains(error.code)
    }
    private func observeSystemEvents() {
        session.onInterrupt = { [weak self] in self?.interruptSession() }
        session.onActive = { [weak self] in self?.resumeSession() }
        observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { model in
            model.send(.sessionLost)
            model.resumeSession()
        }
        observe(NotificationCenter.default, ProcessInfo.thermalStateDidChangeNotification) { model in
            if ProcessInfo.processInfo.thermalState == .critical {
                model.send(.thermalCritical)
            } else {
                model.resumeSession()
                model.updateBudget()
            }
        }
        observe(NotificationCenter.default, NSNotification.Name.NSProcessInfoPowerStateDidChange) {
            $0.updateBudget()
        }
    }
    private func interruptSession() {
        sensor.setSuspended(true)
        lastSensorRead = nil
        latestSensorAngle = nil
        sensorAngle = nil
        send(.sessionLost)
    }
    private func resumeSession() {
        guard session.isActive, ProcessInfo.processInfo.thermalState != .critical else { return }
        sensor.reconnect()
        sensor.setSuspended(false)
        send(.resume)
    }
    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        action: @escaping @MainActor (AppModel) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        observers.append((center, token))
    }
    private func updatePauseShortcut() {
        if !wantsEnabled {
            if let hotKey {
                UnregisterEventHotKey(hotKey)
                self.hotKey = nil
            }
            if let handler {
                RemoveEventHandler(handler)
                self.handler = nil
            }
            return
        }
        guard hotKey == nil else { return }
        installPauseShortcut()
    }
    private func installPauseShortcut() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, context in
                guard let context else { return OSStatus(eventNotHandledErr) }
                let model = Unmanaged<AppModel>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated { model.disable(message: "Paused with ⌘⇧Escape.") }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr else {
            status = "Could not register emergency shortcut: \(installed)"
            return
        }
        let registered = RegisterEventHotKey(
            UInt32(kVK_Escape), UInt32(cmdKey | shiftKey), EventHotKeyID(signature: 0x464F_4C44, id: 1),
            GetApplicationEventTarget(), 0, &hotKey)
        if registered != noErr {
            if let handler {
                RemoveEventHandler(handler)
                self.handler = nil
            }
            status = "Could not register emergency shortcut: \(registered)"
        }
    }
}
