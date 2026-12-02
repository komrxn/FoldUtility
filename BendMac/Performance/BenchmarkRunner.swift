import AppKit
import CoreGraphics
import Darwin
import FoldCore

struct BenchmarkReport: Codable {
    var scenario: String
    var mode: String
    var model = SystemModel.identifier
    var os = ProcessInfo.processInfo.operatingSystemVersionString
    var permissionGranted = CGPreflightScreenCaptureAccess()
    var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    var displayHz = 0
    var seconds = 0.0
    var cpuPercentOfOneCore = 0.0
    var residentStartBytes: UInt64 = 0
    var residentEndBytes: UInt64 = 0
    var residentPeakBytes: UInt64 = 0
    var hidReads = 0
    var captureFrames = 0
    var draws = 0
    var activeSeconds = 0.0
    var presentedFrames = 0
    var presentationSeconds = 0.0
    var presentedFramesPerSecond: Double?
    var presentationIntervalP95Milliseconds: Double?
    var maximumInFlight = 0
    var maximumRetainedBuffers = 0
    var retainedAfterStop = 0
    var gpuSamples = 0
    var gpuP95Milliseconds: Double?
    var renderRates: [Int] = []
    var phases: [String] = []
    var completedCycles = 0
    var clearedAfterStop = false
    var error: String?
}

/// Explicit development mode. Never requests permissions, reads pixels, or saves screen contents.
@MainActor enum BenchmarkRunner {
    static func run(_ options: BenchmarkOptions) async -> BenchmarkReport {
        var report = BenchmarkReport(scenario: options.scenario, mode: options.mode)
        report.displayHz = DisplaySelector.builtInScreen?.maximumFramesPerSecond ?? 0
        let wallStart = ProcessInfo.processInfo.systemUptime
        let cpuStart = cpuTime()
        report.residentStartBytes = residentBytes()
        report.residentPeakBytes = report.residentStartBytes
        var gpuTimes: [Double] = []
        var presentationIntervals: [Double] = []
        var presentationGaps = 0
        do {
            if options.scenario == "idle" {
                let defaults = UserDefaults(suiteName: "local.foldutility.benchmark.\(UUID().uuidString)")!
                var settings = SavedSettings()
                settings.enabledIntent = options.mode == "armed"
                try Preferences(defaults: defaults).save(settings)
                let model = AppModel(defaults: defaults)
                defer {
                    model.disable()
                    defaults.removeObject(forKey: Preferences.storageKey)
                }
                try await Task.sleep(for: .seconds(2))
                let cpu = cpuTime()
                let start = ProcessInfo.processInfo.systemUptime
                let reads = model.sensor.readCount
                report.residentStartBytes = residentBytes()
                while ProcessInfo.processInfo.systemUptime - start < options.seconds {
                    recordPhase(String(describing: model.phase), into: &report)
                    report.residentPeakBytes = max(report.residentPeakBytes, residentBytes())
                    guard model.frames.acceptedCount == 0, model.renderer == nil,
                        model.scheduledTimerFPS == 0
                    else { throw CheckError.unexpectedIdleWork }
                    try await Task.sleep(for: .seconds(1))
                }
                report.seconds = ProcessInfo.processInfo.systemUptime - start
                report.cpuPercentOfOneCore = 100 * (cpuTime() - cpu) / report.seconds
                report.hidReads = model.sensor.readCount - reads
                report.captureFrames = model.frames.acceptedCount
                report.draws = model.renderer?.metrics.draws ?? 0
                let expected: EffectPhase = options.mode == "armed" ? .armed : .disabled
                if model.phase != expected {
                    report.error = "Idle ended in \(model.phase), expected \(expected)."
                }
                model.disable()
                report.clearedAfterStop = !model.frames.hasFrame && model.overlay == nil
            } else {
                guard report.permissionGranted else { throw CheckError.permissionRequired }
                guard let screen = DisplaySelector.builtInScreen, let id = screen.displayID else {
                    throw CaptureError.displayUnavailable
                }
                let frames = FrameStore()
                let capture = DesktopCapture(frames: frames)
                let overlay = OverlayController()
                var parameters = BendParameters()
                let meters = RenderDimensions.forDisplay(id).meters
                parameters.displayWidthMeters = meters.x
                parameters.displayHeightMeters = meters.y
                parameters.angleDegrees = 70
                var asynchronousError: Error?
                capture.onError = { _, error in asynchronousError = error }
                overlay.onFailure = { error in asynchronousError = error }
                let cycles = options.scenario == "cycles" ? options.cycles : 1
                for cycle in 0..<cycles {
                    do {
                        try overlay.prepare(screen: screen, frames: frames) { parameters }
                        guard let window = overlay.windowID else { throw CaptureError.overlayUnavailable }
                        try await capture.start(
                            displayID: id, excludingWindowIDs: [window], generation: UInt64(cycle + 1))
                        let readyUntil = ProcessInfo.processInfo.systemUptime + 2
                        while !frames.hasFrame && ProcessInfo.processInfo.systemUptime < readyUntil {
                            try await Task.sleep(for: .milliseconds(10))
                        }
                        guard frames.hasFrame else { throw CheckError.noFrame }
                        var governor = EnergyGovernor()
                        let activeStart = ProcessInfo.processInfo.systemUptime
                        overlay.renderer?.beforeDraw = {
                            let now = ProcessInfo.processInfo.systemUptime
                            parameters.angleDegrees = Float(65 + 20 * sin((now - activeStart) * 2))
                        }
                        let duration = options.scenario == "cycles" ? 0.12 : options.seconds
                        var lastBudgetCheck = -Double.infinity
                        var fps = 60
                        var lastBudget: WorkBudget?
                        while ProcessInfo.processInfo.systemUptime - activeStart < duration {
                            if let asynchronousError { throw asynchronousError }
                            let now = ProcessInfo.processInfo.systemUptime
                            if now - lastBudgetCheck >= 0.5 {
                                var input = EnergyInput(phase: .active)
                                input.displayHz = report.displayHz
                                input.lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
                                input.thermal = thermalLevel()
                                let times = overlay.renderer?.metrics.gpuMilliseconds.sorted() ?? []
                                input.gpuP95Milliseconds =
                                    times.count >= 20 ? times[Int(Double(times.count - 1) * 0.95)] : nil
                                let budget = governor.budget(for: input, now: now)
                                guard !budget.requiresClear else { throw CheckError.thermalCritical }
                                if budget != lastBudget {
                                    overlay.applyBudget(budget)
                                    await capture.setBudget(
                                        fps: budget.captureFPS,
                                        maximumDimension: budget.maximumDrawableDimension)
                                    lastBudget = budget
                                }
                                fps = budget.renderFPS
                                overlay.show(fps: fps)
                                if !report.renderRates.contains(fps) { report.renderRates.append(fps) }
                                lastBudgetCheck = now
                                report.residentPeakBytes = max(report.residentPeakBytes, residentBytes())
                            }
                            try await Task.sleep(for: .milliseconds(50))
                        }
                        report.activeSeconds += ProcessInfo.processInfo.systemUptime - activeStart
                        if let renderer = overlay.renderer {
                            let metrics = renderer.metrics
                            report.draws += metrics.draws
                            report.presentedFrames += metrics.presentedFrames
                            report.presentationSeconds += metrics.presentationSeconds
                            presentationGaps += max(0, metrics.presentedFrames - 1)
                            presentationIntervals.append(
                                contentsOf: metrics.presentationIntervalsMilliseconds)
                            if presentationIntervals.count > 4096 {
                                presentationIntervals.removeFirst(presentationIntervals.count - 4096)
                            }
                            report.maximumInFlight = max(report.maximumInFlight, metrics.maximumInFlight)
                            report.maximumRetainedBuffers = max(
                                report.maximumRetainedBuffers, metrics.retainedBuffers)
                            gpuTimes.append(contentsOf: metrics.gpuMilliseconds)
                            // Keep diagnostic memory bounded even for long runs.
                            if gpuTimes.count > 4096 { gpuTimes.removeFirst(gpuTimes.count - 4096) }
                            await capture.stop()
                            overlay.hideAndRelease()
                            for _ in 0..<200 where renderer.metrics.inFlight > 0 {
                                try await Task.sleep(for: .milliseconds(5))
                            }
                            report.retainedAfterStop = max(
                                report.retainedAfterStop, renderer.metrics.retainedBuffers)
                        } else {
                            await capture.stop()
                            overlay.hideAndRelease()
                        }
                        report.completedCycles += 1
                    } catch {
                        await capture.stop()
                        overlay.hideAndRelease()
                        throw error
                    }
                }
                report.captureFrames = capture.frameCount
                report.clearedAfterStop =
                    !frames.hasFrame && overlay.window == nil && report.retainedAfterStop == 0
                // Observe released buffers/driver caches after cycling, not just logical counters.
                if options.scenario == "cycles" { try await Task.sleep(for: .seconds(30)) }
            }
        } catch { report.error = error.localizedDescription }
        if report.seconds == 0 {
            report.seconds = ProcessInfo.processInfo.systemUptime - wallStart
            report.cpuPercentOfOneCore = 100 * (cpuTime() - cpuStart) / max(0.001, report.seconds)
        }
        report.residentEndBytes = residentBytes()
        report.residentPeakBytes = max(report.residentPeakBytes, report.residentEndBytes)
        report.gpuSamples = gpuTimes.count
        let sorted = gpuTimes.sorted()
        report.gpuP95Milliseconds = sorted.isEmpty ? nil : sorted[Int(Double(sorted.count - 1) * 0.95)]
        if report.presentationSeconds > 0 {
            report.presentedFramesPerSecond = Double(presentationGaps) / report.presentationSeconds
        }
        let intervals = presentationIntervals.sorted()
        report.presentationIntervalP95Milliseconds =
            intervals.isEmpty ? nil : intervals[Int(Double(intervals.count - 1) * 0.95)]
        return report
    }
    private static func recordPhase(_ phase: String, into report: inout BenchmarkReport) {
        if !report.phases.contains(phase) { report.phases.append(phase) }
    }
    private static func thermalLevel() -> ThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }
    private static func cpuTime() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
    }
    private static func residentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }
    private enum CheckError: LocalizedError {
        case permissionRequired, noFrame, unexpectedIdleWork, thermalCritical
        var errorDescription: String? {
            switch self {
            case .permissionRequired:
                return "Existing Screen Recording permission is required; benchmark will not request it."
            case .noFrame: return "Capture started without a complete frame."
            case .unexpectedIdleWork: return "Lid movement or unexpected work invalidated the idle scenario."
            case .thermalCritical: return "Critical thermal state stopped the benchmark."
            }
        }
    }
}
