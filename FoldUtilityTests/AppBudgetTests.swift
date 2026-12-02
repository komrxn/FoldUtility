import FoldCore
import XCTest

@testable import FoldUtility

final class AppBudgetTests: XCTestCase {
    @MainActor func testBackgroundDisabledModelSchedulesNoSensorReads() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "FoldUtilityTests.\(UUID().uuidString)"))
        let transport = SensorTransportDouble(result: .success([1, 114, 0]))
        let sensor = LidSensor(transport: transport)
        let model = AppModel(defaults: defaults, sensor: sensor)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(transport.readCount, 0)
        XCTAssertNil(model.overlay)
        XCTAssertNil(model.renderer)
        XCTAssertFalse(model.frames.hasFrame)
        model.disable()
        sensor.stop()
    }

    @MainActor func testVisibleStudioResumesSensorAndClosingStopsIt() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "FoldUtilityTests.\(UUID().uuidString)"))
        let transport = SensorTransportDouble(result: .success([1, 114, 0]))
        let sensor = LidSensor(transport: transport)
        let model = AppModel(defaults: defaults, sensor: sensor)
        model.studioVisible = true
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertGreaterThan(transport.readCount, 0)
        XCTAssertEqual(model.sensorAngle, 114)
        model.studioVisible = false
        let count = transport.readCount
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(transport.readCount, count)
        XCTAssertNil(model.overlay)
        model.disable()
        sensor.stop()
    }
}
