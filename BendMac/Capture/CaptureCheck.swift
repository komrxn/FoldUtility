import AppKit
import CoreGraphics
import CoreVideo

/// Explicit, permission-gated development check. Only counters are emitted, never pixels.
struct CaptureCheckResult: Codable {
    var model = SystemModel.identifier
    var os = ProcessInfo.processInfo.operatingSystemVersionString
    var permissionGranted = false
    var frameCount = 0
    var idleCount = 0
    var firstFrameMilliseconds: Double?
    var maximumActivityGapMilliseconds = 0.0
    var width = 0
    var height = 0
    var clearedAfterStop = false
    var error: String?
}
@MainActor enum CaptureCheck {
    static func run() async -> CaptureCheckResult {
        var result = CaptureCheckResult()
        result.permissionGranted = CGPreflightScreenCaptureAccess()
        guard result.permissionGranted else {
            result.error = "Screen Recording has not been granted to this build."
            return result
        }
        guard let screen = DisplaySelector.builtInScreen, let id = screen.displayID else {
            result.error = "Built-in display is unavailable."
            return result
        }
        let frames = FrameStore()
        let capture = DesktopCapture(frames: frames)
        let overlay = OverlayController()
        let started = ProcessInfo.processInfo.systemUptime
        capture.onFirstFrame = { _ in
            result.firstFrameMilliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
        }
        capture.onError = { _, error in result.error = error.localizedDescription }
        do {
            try overlay.prepare(screen: screen, frames: frames) { BendParameters() }
            guard let windowID = overlay.windowID else { throw CaptureError.overlayUnavailable }
            try await capture.start(displayID: id, excludingWindowIDs: [windowID], generation: 1)
            for _ in 0..<200 {
                try await Task.sleep(for: .milliseconds(50))
                if let last = frames.lastActivity {
                    result.maximumActivityGapMilliseconds = max(
                        result.maximumActivityGapMilliseconds,
                        (ProcessInfo.processInfo.systemUptime - last) * 1000)
                }
            }
            result.frameCount = capture.frameCount
            result.idleCount = frames.idleCount
            if let frame = frames.snapshot {
                result.width = CVPixelBufferGetWidth(frame.pixelBuffer)
                result.height = CVPixelBufferGetHeight(frame.pixelBuffer)
            }
            if result.firstFrameMilliseconds == nil { result.error = "No fresh first frame arrived." }
        } catch { result.error = error.localizedDescription }
        await capture.stop()
        overlay.hideAndRelease()
        result.clearedAfterStop = !frames.hasFrame && overlay.window == nil
        return result
    }
}
