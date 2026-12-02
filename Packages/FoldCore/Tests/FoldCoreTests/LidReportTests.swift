import XCTest

@testable import FoldCore

final class LidReportTests: XCTestCase {
    func testDecodeBoundaries() {
        for invalid: [UInt8] in [[], [1], [1, 95], [2, 95, 0], [1, 181, 0], [1, 0, 1]] {
            XCTAssertNil(LidReport.decode(invalid))
        }
        XCTAssertEqual(LidReport.decode([1, 0, 0]), 0)
        XCTAssertEqual(LidReport.decode([1, 95, 0]), 95)
        XCTAssertEqual(LidReport.decode([1, 180, 0, 0, 0]), 180)
    }
}
