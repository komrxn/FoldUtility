import FoldCore
import XCTest

@testable import FoldUtility

final class SensorTests: XCTestCase {
    @MainActor func testSuspensionInvalidatesReadAlreadyInFlight() async {
        let transport = BlockingSensorTransport()
        let source = LidSensor(transport: transport)
        let blocked = expectation(description: "Worker read entered")
        transport.onRead = { blocked.fulfill() }
        let fresh = expectation(description: "Post-resume sample")
        var angles: [Double] = []
        source.setPollingHz(30)
        source.start { event in
            if case .sample(let sample) = event {
                angles.append(sample.degrees)
                if sample.degrees == 123 {
                    source.stop()
                    fresh.fulfill()
                }
            }
        }
        await fulfillment(of: [blocked], timeout: 1)
        source.setSuspended(true)
        source.setSuspended(false)
        transport.release.signal()
        await fulfillment(of: [fresh], timeout: 1)
        XCTAssertEqual(angles, [123], "A read from before suspension must not enter the new session")
    }

    @MainActor func testRepeatedAngleRefreshesTimestamp() async {
        let transport = SensorTransportDouble(result: .success([1, 114, 0]))
        let source = LidSensor(transport: transport)
        let received = expectation(description: "Two valid readings")
        received.expectedFulfillmentCount = 2
        var samples: [LidSample] = []
        source.setPollingHz(30)
        source.start { event in
            if case .sample(let sample) = event, samples.count < 2 {
                samples.append(sample)
                received.fulfill()
            }
        }
        await fulfillment(of: [received], timeout: 1)
        source.stop()
        XCTAssertEqual(samples.map(\.degrees), [114, 114])
        guard samples.count == 2 else { return }
        XCTAssertGreaterThan(samples[1].timestamp, samples[0].timestamp)
        XCTAssertFalse(transport.readOnMain)
    }

    @MainActor func testDeniedIsNotMissing() async {
        let source = LidSensor(transport: SensorTransportDouble(result: .failure(.denied(code: -1))))
        let received = expectation(description: "Denied status")
        var result: SensorStatus?
        source.start { event in
            if case .status(let status) = event {
                result = status
                received.fulfill()
                source.stop()
            }
        }
        await fulfillment(of: [received], timeout: 1)
        XCTAssertEqual(result, .denied(code: -1))
    }

    func testUnknownModelWithReadableSensorIsAllowed() throws {
        let assessment = try CompatibilityCatalog.bundled().assessment(
            modelIdentifier: "MacFuture99,1", runtime: .connected
        )
        XCTAssertTrue(assessment.automaticAvailable)
        XCTAssertEqual(assessment.category, .unknown)
        XCTAssertNil(assessment.testedOS)
    }

    func testKnownProblemModelDoesNotOverrideRuntimeSuccess() throws {
        let catalogue = try CompatibilityCatalog.bundled()
        XCTAssertFalse(
            catalogue.assessment(modelIdentifier: "MacBookAir10,1", runtime: .missing).automaticAvailable)
        XCTAssertTrue(
            catalogue.assessment(modelIdentifier: "MacBookAir10,1", runtime: .connected).automaticAvailable)
    }

    @MainActor func testStopPreventsFurtherReads() async {
        let transport = SensorTransportDouble(result: .success([1, 100, 0]))
        let source = LidSensor(transport: transport)
        source.setPollingHz(30)
        let first = expectation(description: "First sample")
        source.start { event in
            if case .sample = event {
                source.stop()
                first.fulfill()
            }
        }
        await fulfillment(of: [first], timeout: 1)
        let count = transport.readCount
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(transport.readCount, count)
    }

    @MainActor func testZeroPollingRateDoesNotTouchHardware() async {
        let transport = SensorTransportDouble(result: .success([1, 100, 0]))
        let source = LidSensor(transport: transport)
        source.setPollingHz(0)
        source.start { _ in XCTFail("Paused source must not publish") }
        try? await Task.sleep(for: .milliseconds(100))
        source.stop()
        XCTAssertEqual(transport.readCount, 0)
    }
}

final class SensorTransportDouble: LidSensorTransport {
    private let lock = NSLock()
    private let result: Result<[UInt8], SensorFailure>
    private var reads = 0
    private var mainRead = false
    init(result: Result<[UInt8], SensorFailure>) { self.result = result }
    var readCount: Int { lock.withLock { reads } }
    var readOnMain: Bool { lock.withLock { mainRead } }
    func readReport() throws -> [UInt8] {
        lock.withLock {
            reads += 1
            mainRead = mainRead || Thread.isMainThread
        }
        return try result.get()
    }
    func close() {}
}

private final class BlockingSensorTransport: LidSensorTransport {
    let release = DispatchSemaphore(value: 0)
    var onRead: (() -> Void)?
    private var first = true
    func readReport() throws -> [UInt8] {
        if first {
            first = false
            onRead?()
            _ = release.wait(timeout: .now() + 1)
            return [1, 111, 0]
        }
        return [1, 123, 0]
    }
    func close() {}
}
