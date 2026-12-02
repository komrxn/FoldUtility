import AppKit
import CoreVideo
import XCTest

@testable import FoldUtility

final class CaptureTests: XCTestCase {
    @MainActor func testCaptureAppliesResolutionBudgetAndRestoresNativeSize() async throws {
        let backend = CaptureBackendDouble()
        let capture = DesktopCapture(frames: FrameStore(), backend: backend)
        await capture.setBudget(fps: 20, maximumDimension: 1920)
        let start = Task { try await capture.start(displayID: 1, excludingWindowIDs: [42], generation: 1) }
        await Task.yield()
        backend.finishLookup()
        try await start.value
        XCTAssertEqual(backend.stream.lastFPS, 20)
        XCTAssertEqual(backend.stream.maximumDimension, 1920)
        await capture.setBudget(fps: 60, maximumDimension: 0)
        XCTAssertEqual(backend.stream.lastFPS, 60)
        XCTAssertEqual(backend.stream.maximumDimension, 0)
        await capture.setBudget(fps: 144, maximumDimension: 0)
        XCTAssertEqual(backend.stream.lastFPS, 144, "Capture must keep up with the selected display rate")
        await capture.stop()
        await capture.setBudget(fps: 30, maximumDimension: 1280)
        XCTAssertEqual(backend.stream.lastFPS, 144, "Stopped streams must receive no further updates")
    }

    @MainActor func testCancelDuringContentLookupDropsOldStream() async throws {
        let backend = CaptureBackendDouble()
        let capture = DesktopCapture(frames: FrameStore(), backend: backend)
        let start = Task { try await capture.start(displayID: 1, excludingWindowIDs: [42], generation: 7) }
        await Task.yield()
        XCTAssertTrue(backend.lookupPending)
        await capture.stop()
        backend.finishLookup()
        do {
            try await start.value
            XCTFail("Cancelled lookup started capture")
        } catch is CancellationError {} catch { XCTFail("\(error)") }
        XCTAssertEqual(backend.stream.startCount, 0)
        XCTAssertEqual(backend.stream.stopCount, 1)
    }
    @MainActor func testStaleFirstFrameDoesNotPreventNextFreshFrameFromStartingEffect() async throws {
        let backend = CaptureBackendDouble()
        let capture = DesktopCapture(frames: FrameStore(), backend: backend)
        var ready = 0
        capture.onFirstFrame = { _ in ready += 1 }
        let start = Task { try await capture.start(displayID: 1, excludingWindowIDs: [42], generation: 7) }
        await Task.yield()
        backend.finishLookup()
        try await start.value
        let pixel = try makePixel()
        backend.output?(.frame(pixel, timestamp: ProcessInfo.processInfo.systemUptime - 1, displayTime: 0))
        await Task.yield()
        XCTAssertEqual(ready, 0)
        backend.output?(.frame(pixel, timestamp: ProcessInfo.processInfo.systemUptime, displayTime: 0))
        await Task.yield()
        XCTAssertEqual(ready, 1)
        backend.output?(.frame(pixel, timestamp: ProcessInfo.processInfo.systemUptime, displayTime: 0))
        await Task.yield()
        XCTAssertEqual(ready, 1)
        XCTAssertEqual(capture.frameCount, 3)
        await capture.stop()
    }
    func testLateFrameAfterSleepCannotShowOverlay() throws {
        let frames = FrameStore()
        frames.activate(generation: 7)
        let pixel = try makePixel()
        XCTAssertTrue(frames.accept(pixel, generation: 7, timestamp: 1))
        frames.clear()
        XCTAssertFalse(frames.accept(pixel, generation: 7, timestamp: 2))
        frames.activate(generation: 8)
        XCTAssertFalse(frames.accept(pixel, generation: 7, timestamp: 3))
        XCTAssertNil(frames.snapshot)
    }
    func testFilterExcludesOverlayButIncludesStudio() {
        let windows = CaptureFilterPolicy.excludedWindowIDs(available: [10, 11, 12], overlayIDs: [11])
        XCTAssertEqual(windows, [11])
        XCTAssertFalse(windows.contains(10))
        XCTAssertFalse(windows.contains(12))
    }
    func testExternalDisplayIsNeverSelected() {
        XCTAssertNil(DisplaySelector.select([DisplayCandidate(id: 3, builtIn: false, active: true)]))
        XCTAssertNil(DisplaySelector.select([DisplayCandidate(id: 1, builtIn: true, active: false)]))
        XCTAssertEqual(
            DisplaySelector.select([
                DisplayCandidate(id: 3, builtIn: false, active: true),
                DisplayCandidate(id: 1, builtIn: true, active: true),
            ]), 1)
    }
    func testIdleFrameKeepsCaptureHealthyWithoutReplacingTexture() throws {
        let frames = FrameStore()
        frames.activate(generation: 7)
        XCTAssertTrue(frames.accept(try makePixel(), generation: 7, timestamp: 1))
        let sequence = try XCTUnwrap(frames.snapshot).sequence
        frames.heartbeat(generation: 7, timestamp: 1.4)
        XCTAssertEqual(frames.snapshot?.sequence, sequence)
        XCTAssertEqual(frames.lastActivity, 1.4)
        frames.heartbeat(generation: 6, timestamp: 9)
        XCTAssertEqual(frames.lastActivity, 1.4)
    }
    @MainActor func testPermissionDeniedDoesNotRetryPrompt() {
        var requests = 0
        let permission = PermissionCoordinator(
            preflight: { false },
            request: {
                requests += 1
                return false
            })
        XCTAssertFalse(permission.requestForUserApply())
        for _ in 0..<100 { XCTAssertFalse(permission.allowAutomaticStart) }
        XCTAssertEqual(requests, 1)
    }
    func testOldOrFutureFrameCannotBePresented() throws {
        let frames = FrameStore()
        frames.activate(generation: 8)
        XCTAssertTrue(frames.accept(try makePixel(), generation: 8, timestamp: 1))
        XCTAssertNotNil(frames.freshFrame(generation: 8, now: 1.2))
        XCTAssertNil(frames.freshFrame(generation: 8, now: 1.251))
        XCTAssertNil(frames.freshFrame(generation: 8, now: 0.5))
        XCTAssertNil(frames.freshFrame(generation: 9, now: 1.2))
    }
    private func makePixel() throws -> CVPixelBuffer {
        var pixel: CVPixelBuffer?
        XCTAssertEqual(
            CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32BGRA, nil, &pixel), kCVReturnSuccess)
        return try XCTUnwrap(pixel)
    }
}

@MainActor final class CaptureBackendDouble: CaptureBackend {
    let stream = CaptureStreamDouble()
    private var lookup: CheckedContinuation<any CaptureStream, Error>?
    var output: ((CaptureOutput) -> Void)?
    var lookupPending: Bool { lookup != nil }
    func prepare(
        displayID: CGDirectDisplayID, excludingWindowIDs: Set<CGWindowID>,
        onOutput: @escaping (CaptureOutput) -> Void
    ) async throws -> any CaptureStream {
        output = onOutput
        return try await withCheckedThrowingContinuation { lookup = $0 }
    }
    func finishLookup() {
        lookup?.resume(returning: stream)
        lookup = nil
    }
}
@MainActor final class CaptureStreamDouble: CaptureStream {
    var startCount = 0
    var stopCount = 0
    var lastFPS = 0
    var maximumDimension = 0
    func start() async throws { startCount += 1 }
    func stop() async throws { stopCount += 1 }
    func setBudget(fps: Int, maximumDimension: Int) async throws {
        lastFPS = fps
        self.maximumDimension = maximumDimension
    }
}
