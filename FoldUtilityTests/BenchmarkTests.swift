import XCTest

@testable import FoldUtility

final class BenchmarkTests: XCTestCase {
    func testInvalidArgumentsFailBeforeAnyCaptureOrWindowIsCreated() {
        for args in [
            [], ["--scenario", "bad", "--output", "/tmp/a.json"],
            ["--scenario", "active", "--seconds", "nan", "--output", "/tmp/a.json"],
            ["--scenario", "idle", "--seconds", "0", "--output", "/tmp/a.json"],
            ["--scenario", "cycles", "--cycles", "10001", "--output", "/tmp/a.json"],
        ] {
            XCTAssertThrowsError(try BenchmarkOptions.parse(args))
        }
    }
    func testDefaultsAndExplicitIdleMode() throws {
        let options = try BenchmarkOptions.parse([
            "--scenario", "idle", "--mode", "paused", "--output", "/tmp/a.json",
        ])
        XCTAssertEqual(options.seconds, 300)
        XCTAssertEqual(options.mode, "paused")
        XCTAssertEqual(options.cycles, 100)
    }
}
