import AppKit
import Combine
import FoldCore
import MetalKit
import SwiftUI
import XCTest

@testable import FoldUtility

final class PreviewIntegrationTests: XCTestCase {
    @MainActor func testCounterDoesNotRelayoutAt100Degrees() {
        let host = NSHostingView(rootView: AngleReadout(angle: 99))
        let size99 = host.fittingSize
        host.rootView = AngleReadout(angle: 100)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, size99.width, accuracy: 0.1)
        XCTAssertEqual(host.fittingSize.height, size99.height, accuracy: 0.1)
    }

    @MainActor func testChangingManualAngleActuallyRedrawsHostedMetalPreview() async throws {
        let model = try makeModel()
        model.studioVisible = true
        let host = NSHostingView(rootView: MetalPreview(model: model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
            model.studioVisible = false
            model.disable()
        }
        host.layoutSubtreeIfNeeded()
        let view = try XCTUnwrap(findMetal(host))
        let renderer = try XCTUnwrap(view.delegate as? BendRenderer)
        try await Task.sleep(for: .milliseconds(100))
        view.draw()
        let initial = renderer.metrics.draws
        XCTAssertGreaterThan(initial, 0)
        model.previewAngle = 45
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertGreaterThan(
            renderer.metrics.draws, initial,
            "Manual angle must reach the hosted NSView, not just its text label")
        XCTAssertEqual(renderer.parameters().angleDegrees, 45)
    }
    @MainActor func testPlayAdvancesOnlyFromTheDisplayCallback() async throws {
        let model = try makeModel()
        model.studioVisible = true
        let coordinator = MetalPreview.Coordinator(model: model)
        let renderer = try XCTUnwrap(coordinator.renderer)
        defer {
            model.studioVisible = false
            model.disable()
        }
        model.playPreview()
        let initial = renderer.parameters().angleDegrees
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(
            renderer.parameters().angleDegrees, initial,
            "Playback must not advance on a timer while no display frame is requested")
        XCTAssertEqual(model.scheduledTimerFPS, 0)
        renderer.beforeDraw?()
        XCTAssertLessThan(renderer.parameters().angleDegrees, initial)
    }
    @MainActor func testHostedPlaybackUsesRefreshBudgetAndPausesWhenStaticOrHidden() async throws {
        let model = try makeModel()
        model.studioVisible = true
        let host = NSHostingView(rootView: MetalPreview(model: model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
            model.studioVisible = false
            model.disable()
        }
        host.layoutSubtreeIfNeeded()
        let view = try XCTUnwrap(findMetal(host))
        XCTAssertTrue(view.isPaused)
        model.playPreview()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(view.isPaused)
        XCTAssertFalse(view.enableSetNeedsDisplay)
        XCTAssertEqual(view.preferredFramesPerSecond, model.workBudget.renderFPS)
        model.previewPlaying = false
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(view.isPaused)
        XCTAssertTrue(view.enableSetNeedsDisplay)
        model.previewFollowsLid = true
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(view.isPaused)
        model.studioVisible = false
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(view.isPaused)
        XCTAssertFalse(model.previewPlaying)
        XCTAssertFalse(model.previewFollowsLid)
    }
    @MainActor func testFollowLidDoesNotJumpBetweenDisplayCallbacks() async throws {
        let transport = PreviewSensorTransport(angle: 114)
        let model = try makeModel(sensor: LidSensor(transport: transport))
        model.studioVisible = true
        let firstReading = expectation(description: "Initial lid reading")
        let initialSubscription = model.$sensorAngle.filter { $0 == 114 }.prefix(1).sink { _ in
            firstReading.fulfill()
        }
        await fulfillment(of: [firstReading], timeout: 1)
        model.previewFollowsLid = true
        let coordinator = MetalPreview.Coordinator(model: model)
        let renderer = try XCTUnwrap(coordinator.renderer)
        renderer.beforeDraw?()
        let initial = renderer.parameters().angleDegrees
        let changedReading = expectation(description: "Changed lid reading")
        let changedSubscription = model.$sensorAngle.filter { $0 == 90 }.prefix(1).sink { _ in
            changedReading.fulfill()
        }
        transport.setAngle(90)
        await fulfillment(of: [changedReading], timeout: 1)
        XCTAssertEqual(
            renderer.parameters().angleDegrees, initial,
            "A 30 Hz sensor reading must be reconstructed on display frames, not jump immediately")
        renderer.beforeDraw?()
        XCTAssertLessThan(renderer.parameters().angleDegrees, initial)
        let displayed = renderer.parameters().angleDegrees
        model.previewFollowsLid = false
        XCTAssertEqual(renderer.parameters().angleDegrees, displayed)
        withExtendedLifetime((initialSubscription, changedSubscription)) {}
        model.studioVisible = false
        model.disable()
    }
    @MainActor func testVisibleSensorPublishesThreeChangingReadingsWithin120ms() async throws {
        let source = LidSensor(transport: ChangingSensorTransport())
        let model = try makeModel(sensor: source)
        let updates = expectation(description: "Low latency live readings")
        updates.expectedFulfillmentCount = 3
        var remaining = 3
        let subscription = model.$sensorAngle.compactMap { $0 }.sink { _ in
            if remaining > 0 {
                remaining -= 1
                updates.fulfill()
            }
        }
        model.studioVisible = true
        await fulfillment(of: [updates], timeout: 0.12)
        withExtendedLifetime(subscription) {}
        model.studioVisible = false
        model.disable()
    }
    @MainActor private func makeModel(sensor: LidSensor? = nil) throws -> AppModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "FoldUtilityTests.\(UUID().uuidString)"))
        return AppModel(
            defaults: defaults,
            sensor: sensor ?? LidSensor(transport: SensorTransportDouble(result: .success([1, 114, 0]))),
            session: SessionMonitor(observeSystem: false))
    }
    @MainActor private func findMetal(_ view: NSView) -> MTKView? {
        if let view = view as? MTKView { return view }
        return view.subviews.compactMap { findMetal($0) }.first
    }
}
private final class ChangingSensorTransport: LidSensorTransport {
    private var angle: UInt8 = 120
    func readReport() throws -> [UInt8] {
        angle -= 1
        return [1, angle, 0]
    }
    func close() {}
}
private final class PreviewSensorTransport: LidSensorTransport {
    private let lock = NSLock()
    private var angle: UInt8
    init(angle: UInt8) { self.angle = angle }
    func setAngle(_ value: UInt8) { lock.withLock { angle = value } }
    func readReport() throws -> [UInt8] { lock.withLock { [1, angle, 0] } }
    func close() {}
}
