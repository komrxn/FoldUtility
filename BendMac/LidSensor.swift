import FoldCore
import Foundation
import IOKit.hid
import os

protocol LidSensorTransport: AnyObject {
    func readReport() throws -> [UInt8]
    func close()
}

/// Public, read-only IOKit transport; Apple's feature-report payload is undocumented.
/// Manager creation, discovery and synchronous reads happen only on the worker queue.
private final class HIDTransport: LidSensorTransport {
    private var manager: IOHIDManager?
    private var device: IOHIDDevice?
    private var nextDiscovery: TimeInterval = 0
    private var lastFailure: SensorFailure = .missing
    private var terminalDenied: SensorFailure?
    private let log = Logger(subsystem: "local.foldutility.app", category: "sensor")

    func readReport() throws -> [UInt8] {
        if let terminalDenied { throw terminalDenied }
        if device == nil {
            guard ProcessInfo.processInfo.systemUptime >= nextDiscovery else { throw lastFailure }
            nextDiscovery = ProcessInfo.processInfo.systemUptime + 1
            try discover()
        }
        guard let device else { throw SensorFailure.missing }
        var bytes = [UInt8](repeating: 0, count: 8)
        var count = bytes.count
        let result = IOHIDDeviceGetReport(device, kIOHIDReportTypeFeature, 1, &bytes, &count)
        guard result == kIOReturnSuccess else {
            lastFailure = failure(result, operation: "feature report")
            releaseDevice()
            throw lastFailure
        }
        guard (0...bytes.count).contains(count) else {
            throw SensorFailure.readError(code: nil, detail: "Invalid report length")
        }
        return Array(bytes.prefix(count))
    }

    private func discover() throws {
        if manager == nil {
            let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
            // TYPE-EXCEPTION: IOKit accepts a heterogeneous CF property dictionary.
            // Matching is limited to Apple's sensor usage, never keyboards/input monitoring.
            let match: [String: Any] = [
                kIOHIDVendorIDKey: 0x05AC,
                kIOHIDPrimaryUsagePageKey: 0x20,
                kIOHIDPrimaryUsageKey: 0x8A,
            ]
            IOHIDManagerSetDeviceMatching(manager, match as CFDictionary)
            let result = IOHIDManagerOpen(manager, 0)
            guard result == kIOReturnSuccess else {
                lastFailure = failure(result, operation: "manager open")
                throw lastFailure
            }
            self.manager = manager
        }
        guard let manager,
            let candidates = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>, !candidates.isEmpty
        else {
            lastFailure = .missing
            throw lastFailure
        }
        var openFailure: SensorFailure?
        for candidate in candidates {
            let result = IOHIDDeviceOpen(candidate, 0)
            if result == kIOReturnSuccess {
                device = candidate
                return
            }
            openFailure = failure(result, operation: "device open")
        }
        lastFailure = openFailure ?? .missing
        throw lastFailure
    }

    private func failure(_ code: IOReturn, operation: String) -> SensorFailure {
        if code == kIOReturnNotPrivileged || code == kIOReturnNotPermitted {
            let denied = SensorFailure.denied(code: code)
            terminalDenied = denied
            return denied
        }
        if code == kIOReturnNoDevice { return .missing }
        return .readError(code: code, detail: operation)
    }

    private func releaseDevice() {
        if let device {
            let result = IOHIDDeviceClose(device, 0)
            if result != kIOReturnSuccess { log.debug("Device cleanup result: \(result)") }
        }
        device = nil
    }

    func close() {
        releaseDevice()
        if let manager {
            let result = IOHIDManagerClose(manager, 0)
            if result != kIOReturnSuccess { log.debug("Manager cleanup result: \(result)") }
        }
        manager = nil
        terminalDenied = nil
        lastFailure = .missing
        nextDiscovery = 0
    }
    deinit { close() }
}

final class LidSensor: LidAngleSource {
    enum PollingMode { case idle, watching, active }
    @MainActor var onAngle: ((Double?) -> Void)?
    private let queue = DispatchQueue(label: "local.foldutility.sensor", qos: .utility)
    private let lock = NSLock()
    private let transport: LidSensorTransport
    private var generation: UInt64 = 0
    private var requestedHz = 10
    private var suspended = false
    private var reads = 0
    var readCount: Int { lock.withLock { reads } }
    private var subscription: (@MainActor (SensorEvent) -> Void)?
    // Worker-queue confined; the lock protects only the subscription/configuration above.
    private var timer: DispatchSourceTimer?
    private var lastStatus: SensorStatus?

    init(transport: LidSensorTransport? = nil) { self.transport = transport ?? HIDTransport() }

    @MainActor func start() {
        start { [weak self] event in
            switch event {
            case .sample(let sample): self?.onAngle?(sample.degrees)
            case .status(let status):
                if status != .connected { self?.onAngle?(nil) }
            }
        }
    }

    func start(onEvent: @escaping @MainActor (SensorEvent) -> Void) {
        lock.withLock {
            generation &+= 1
            subscription = onEvent
        }
        queue.async { [weak self] in
            self?.lastStatus = nil
            self?.configureOnQueue()
        }
    }

    func setPollingHz(_ hz: Int) {
        let changed = lock.withLock {
            let hz = min(max(hz, 0), 30)
            guard hz != requestedHz else { return false }
            requestedHz = hz
            return true
        }
        if changed { reconfigure() }
    }
    func setMode(_ mode: PollingMode) { setPollingHz(mode == .active ? 30 : 10) }
    func setSuspended(_ value: Bool) {
        let changed = lock.withLock {
            guard value != suspended else { return false }
            suspended = value
            generation &+= 1
            return true
        }
        if changed { reconfigure() }
    }
    func reconnect() {
        queue.async { [weak self] in
            guard let self else { return }
            self.transport.close()
            self.lastStatus = nil
            self.configureOnQueue()
        }
    }
    func stop() {
        lock.withLock {
            generation &+= 1
            subscription = nil
        }
        reconfigure()
    }

    private func reconfigure() {
        queue.async { [weak self] in self?.configureOnQueue() }
    }
    private func configureOnQueue() {
        timer?.cancel()
        timer = nil
        let state = lock.withLock { (generation, subscription != nil, requestedHz, suspended) }
        guard state.1, state.2 > 0, !state.3 else {
            transport.close()
            lastStatus = nil
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0 / Double(state.2), leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in self?.poll(generation: state.0) }
        self.timer = timer
        timer.resume()
    }

    private func poll(generation request: UInt64) {
        let allowed = lock.withLock {
            request == generation && subscription != nil && requestedHz > 0 && !suspended
        }
        guard allowed else { return }
        lock.withLock { reads += 1 }
        let trace = PerformanceTrace.signposter.beginInterval("SensorRead")
        defer { PerformanceTrace.signposter.endInterval("SensorRead", trace) }
        do {
            let bytes = try transport.readReport()
            guard let degrees = LidReport.decode(bytes) else {
                throw SensorFailure.readError(code: nil, detail: "Malformed feature report")
            }
            publishStatus(.connected, generation: request)
            publish(
                .sample(LidSample(degrees: degrees, timestamp: ProcessInfo.processInfo.systemUptime)),
                generation: request)
        } catch let failure as SensorFailure {
            publishStatus(failure.status, generation: request)
            if case .denied = failure {
                timer?.cancel()
                timer = nil
            }
        } catch {
            publishStatus(.readError(code: nil, detail: error.localizedDescription), generation: request)
        }
    }
    private func publishStatus(_ status: SensorStatus, generation: UInt64) {
        guard status != lastStatus else { return }
        lastStatus = status
        publish(.status(status), generation: generation)
    }
    private func publish(_ event: SensorEvent, generation request: UInt64) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let callback = self.lock.withLock { request == self.generation ? self.subscription : nil }
            MainActor.assumeIsolated { callback?(event) }
        }
    }
    deinit {
        timer?.cancel()
        // Retaining the transport until queued work drains avoids closing during a synchronous read.
        let transport = transport
        queue.async { transport.close() }
    }
}
