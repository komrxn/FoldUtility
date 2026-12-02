import Foundation
import XCTest

@testable import FoldCore

final class SensorDiagnosticsTests: XCTestCase {
    func testDiagnosticSummarySeparatesReadRateFromChangedAngles() throws {
        var diagnostics = SensorDiagnostics()
        diagnostics.record(.status(.connected))
        diagnostics.record(.sample(LidSample(degrees: 95, timestamp: 10)))
        diagnostics.record(.sample(LidSample(degrees: 95, timestamp: 10.1)))
        diagnostics.record(.sample(LidSample(degrees: 96, timestamp: 10.2)))
        let summary = diagnostics.summary(modelIdentifier: "TestMac", osVersion: "testOS")
        XCTAssertEqual(summary.sampleCount, 3)
        XCTAssertEqual(summary.distinctAngleCount, 2)
        XCTAssertEqual(summary.readRateHz, 10, accuracy: 0.0001)
        XCTAssertEqual(summary.status, .connected)
        let decoded = try JSONDecoder().decode(
            SensorDiagnosticSummary.self, from: JSONEncoder().encode(summary))
        XCTAssertEqual(decoded.lastAngle, 96)
        XCTAssertEqual(decoded.modelIdentifier, "TestMac")
    }
}
