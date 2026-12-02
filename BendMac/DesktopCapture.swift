import AppKit
import CoreMedia
import FoldCore
import ScreenCaptureKit
import os

enum CaptureError: LocalizedError {
    case displayUnavailable, overlayUnavailable
    var errorDescription: String? {
        switch self {
        case .displayUnavailable: return "The active built-in display is unavailable."
        case .overlayUnavailable: return "The overlay could not be safely excluded from capture."
        }
    }
}

enum CaptureOutput {
    case frame(CVPixelBuffer, timestamp: TimeInterval, displayTime: UInt64)
    case idle(timestamp: TimeInterval)
    case failure(Error)
}
@MainActor protocol CaptureStream: AnyObject {
    func start() async throws
    func stop() async throws
    func setBudget(fps: Int, maximumDimension: Int) async throws
}
@MainActor protocol CaptureBackend {
    func prepare(
        displayID: CGDirectDisplayID, excludingWindowIDs: Set<CGWindowID>,
        onOutput: @escaping (CaptureOutput) -> Void
    ) async throws -> any CaptureStream
}

@MainActor final class DesktopCapture {
    let frames: FrameStore
    private let backend: any CaptureBackend
    private var stream: (any CaptureStream)?
    private var lease: UInt64 = 0
    private var desiredFPS = 60
    private var desiredDimension = 0
    private var rateTask: Task<Void, Never>?
    var onError: ((UInt64, Error) -> Void)?
    var onFirstFrame: ((UInt64) -> Void)?
    private var captureGeneration: UInt64?
    var frameCount: Int { frames.acceptedCount }
    private let log = Logger(subsystem: "local.foldutility.app", category: "capture")

    init(frames: FrameStore, backend: (any CaptureBackend)? = nil) {
        self.frames = frames
        self.backend = backend ?? NativeCaptureBackend()
    }
    func start(displayID: CGDirectDisplayID, excludingWindowIDs: Set<CGWindowID>, generation: UInt64)
        async throws
    {
        let trace = PerformanceTrace.signposter.beginInterval("CaptureStart")
        defer { PerformanceTrace.signposter.endInterval("CaptureStart", trace) }
        lease &+= 1
        let request = lease
        frames.activate(generation: generation)
        let frames = frames
        let readiness = FirstFrameLatch()
        captureGeneration = generation
        let created: any CaptureStream
        do {
            created = try await backend.prepare(displayID: displayID, excludingWindowIDs: excludingWindowIDs)
            { [weak self] output in
                switch output {
                case .frame(let pixel, let timestamp, let displayTime):
                    guard
                        frames.accept(
                            pixel, generation: generation, timestamp: timestamp, displayTime: displayTime)
                    else { return }
                    // Only the first complete frame needs a main-actor callback. Normal frames stay off main.
                    if frames.freshFrame(generation: generation, now: ProcessInfo.processInfo.systemUptime)
                        != nil,
                        readiness.claim()
                    {
                        Task { @MainActor [weak self] in
                            guard let self, self.lease == request else { return }
                            guard
                                frames.freshFrame(
                                    generation: generation, now: ProcessInfo.processInfo.systemUptime) != nil
                            else {
                                readiness.release()
                                return
                            }
                            self.onFirstFrame?(generation)
                        }
                    }
                case .idle(let timestamp): frames.heartbeat(generation: generation, timestamp: timestamp)
                case .failure(let error):
                    Task { @MainActor [weak self] in
                        guard let self, self.lease == request else { return }
                        self.onError?(generation, error)
                    }
                }
            }
        } catch {
            guard lease == request, !Task.isCancelled else { throw CancellationError() }
            frames.clear()
            throw error
        }
        guard lease == request, !Task.isCancelled else {
            await stopObsolete(created)
            throw CancellationError()
        }
        stream = created
        do {
            try await created.start()
            guard lease == request, !Task.isCancelled else {
                await stopObsolete(created)
                throw CancellationError()
            }
            try await created.setBudget(fps: desiredFPS, maximumDimension: desiredDimension)
        } catch {
            if lease == request {
                stream = nil
                frames.clear()
                await stopObsolete(created)
            }
            throw error
        }
    }
    /// Invalidates delivery now. The returned task drains OS shutdown before the next start.
    @discardableResult func invalidate() -> Task<Void, Never> {
        lease &+= 1
        frames.clear()
        captureGeneration = nil
        rateTask?.cancel()
        rateTask = nil
        let old = stream
        stream = nil
        return Task { if let old { await stopObsolete(old) } }
    }
    func stop() async {
        let trace = PerformanceTrace.signposter.beginInterval("CaptureStop")
        defer { PerformanceTrace.signposter.endInterval("CaptureStop", trace) }
        await invalidate().value
    }
    func setFrameRate(_ fps: Int) async {
        await setBudget(fps: fps, maximumDimension: desiredDimension)
    }
    func setBudget(fps: Int, maximumDimension: Int) async {
        desiredFPS = min(Int(Int32.max), max(1, fps))
        desiredDimension = max(0, maximumDimension)
        guard rateTask == nil, let stream else { return }
        let request = lease
        rateTask = Task {
            defer { if lease == request { rateTask = nil } }
            while lease == request, !Task.isCancelled {
                let rate = desiredFPS
                let dimension = desiredDimension
                do { try await stream.setBudget(fps: rate, maximumDimension: dimension) } catch {
                    guard lease == request else { return }
                    if let captureGeneration { onError?(captureGeneration, error) }
                    return
                }
                if rate == desiredFPS && dimension == desiredDimension { return }
            }
        }
        await rateTask?.value
    }
    private func stopObsolete(_ stream: any CaptureStream) async {
        do { try await stream.stop() } catch {
            log.debug("Stream cleanup: \(error.localizedDescription, privacy: .public)")
        }
    }
}

@MainActor private struct NativeCaptureBackend: CaptureBackend {
    func prepare(
        displayID: CGDirectDisplayID, excludingWindowIDs: Set<CGWindowID>,
        onOutput: @escaping (CaptureOutput) -> Void
    ) async throws -> any CaptureStream {
        guard CGDisplayIsBuiltin(displayID) != 0, CGDisplayIsActive(displayID) != 0 else {
            throw CaptureError.displayUnavailable
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw CaptureError.displayUnavailable
        }
        let available = Set(content.windows.map(\.windowID))
        guard !excludingWindowIDs.isEmpty, excludingWindowIDs.isSubset(of: available) else {
            throw CaptureError.overlayUnavailable
        }
        let excludedIDs = CaptureFilterPolicy.excludedWindowIDs(
            available: available, overlayIDs: excludingWindowIDs)
        let excluded = content.windows.filter { excludedIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let config = SCStreamConfiguration()
        let mode = CGDisplayCopyDisplayMode(displayID)
        config.width = mode?.pixelWidth ?? CGDisplayPixelsWide(displayID)
        config.height = mode?.pixelHeight ?? CGDisplayPixelsHigh(displayID)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 2
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = false
        config.capturesAudio = false
        return try NativeCaptureStream(filter: filter, configuration: config, onOutput: onOutput)
    }
}

private final class NativeCaptureStream: NSObject, CaptureStream, SCStreamOutput, SCStreamDelegate {
    @MainActor private var stream: SCStream!
    @MainActor private var configuration: SCStreamConfiguration
    private let nativeSize: SIMD2<Int>
    private let output: (CaptureOutput) -> Void
    private let queue = DispatchQueue(label: "local.foldutility.capture", qos: .userInteractive)
    private let ticksToSeconds: Double
    @MainActor init(
        filter: SCContentFilter, configuration: SCStreamConfiguration,
        onOutput: @escaping (CaptureOutput) -> Void
    ) throws {
        self.configuration = configuration
        nativeSize = SIMD2(configuration.width, configuration.height)
        output = onOutput
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        ticksToSeconds = Double(info.numer) / Double(info.denom) / 1_000_000_000
        super.init()
        stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
    }
    @MainActor func start() async throws { try await stream.startCapture() }
    @MainActor func stop() async throws { try await stream.stopCapture() }
    @MainActor func setBudget(fps: Int, maximumDimension: Int) async throws {
        let size = ResolutionBudget.size(width: nativeSize.x, height: nativeSize.y, maximum: maximumDimension)
        configuration.width = size.x
        configuration.height = size.y
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(fps))
        try await stream.updateConfiguration(configuration)
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { output(.failure(error)) }
    func stream(
        _ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType
    ) {
        // TYPE-EXCEPTION: ScreenCaptureKit exports heterogeneous frame attachment dictionaries.
        guard type == .screen, sampleBuffer.isValid,
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
            let raw = attachments.first?[.status] as? Int,
            let status = SCFrameStatus(rawValue: raw)
        else { return }
        if status == .idle {
            output(.idle(timestamp: ProcessInfo.processInfo.systemUptime))
            return
        }
        guard status == .complete, let pixel = sampleBuffer.imageBuffer else { return }
        let ticks = attachments.first?[.displayTime] as? UInt64 ?? 0
        let timestamp = ticks > 0 ? Double(ticks) * ticksToSeconds : ProcessInfo.processInfo.systemUptime
        output(.frame(pixel, timestamp: timestamp, displayTime: ticks))
    }
}

/// Claim at most one readiness callback; a stale callback can release the claim to retry.
private final class FirstFrameLatch {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool {
        lock.withLock {
            if claimed { return false }
            claimed = true
            return true
        }
    }
    func release() { lock.withLock { claimed = false } }
}
