import XCTest

@testable import FoldUtility

final class DistributionTests: XCTestCase {
    func testPublisherLinksAcceptOnlyAbsoluteHTTPSWithoutCredentials() {
        XCTAssertEqual(
            AppInfo.webURL("https://publisher.com/privacy.html")?.absoluteString,
            "https://publisher.com/privacy.html")
        for value in [
            nil, "", "http://publisher.com", "file:///tmp/private", "javascript:alert(1)",
            "https://user:password@publisher.com", "https:///privacy",
        ] {
            XCTAssertNil(AppInfo.webURL(value), "Invalid publisher link: \(value ?? "nil")")
        }
    }

    func testPrivacyManifestAndFullLicenseAreIncludedInTheBuiltApp() throws {
        let manifest = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        XCTAssertNoThrow(
            try PropertyListSerialization.propertyList(from: Data(contentsOf: manifest), format: nil))
        let license = try XCTUnwrap(Bundle.main.url(forResource: "ThirdPartyNotices", withExtension: "txt"))
        let text = try String(contentsOf: license, encoding: .utf8)
        XCTAssertTrue(text.contains("Copyright (c) 2026 BendMac contributors"))
        XCTAssertTrue(text.contains("THE SOFTWARE IS PROVIDED \"AS IS\""))
    }
}
