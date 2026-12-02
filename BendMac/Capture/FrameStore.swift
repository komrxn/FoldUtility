import CoreVideo
import Foundation

struct CapturedFrame {
    let pixelBuffer: CVPixelBuffer
    let sequence: UInt64
    let generation: UInt64
    let timestamp: TimeInterval
}

/// One latest source slot; invalidation is synchronous and does not wait for SCK shutdown.
final class FrameStore {
    private let lock = NSLock()
    private var current: CapturedFrame?
    private var acceptedGeneration: UInt64?
    private var sequence: UInt64 = 0
    private var activity: TimeInterval?
    private var displayTime: UInt64 = 0
    private var idleEvents = 0

    func activate(generation: UInt64) {
        lock.withLock {
            acceptedGeneration = generation
            current = nil
            activity = nil
            displayTime = 0
        }
    }
    @discardableResult func accept(
        _ pixelBuffer: CVPixelBuffer, generation: UInt64, timestamp: TimeInterval, displayTime: UInt64 = 0
    ) -> Bool {
        lock.withLock {
            guard acceptedGeneration == generation, timestamp.isFinite, timestamp >= 0,
                timestamp >= (current?.timestamp ?? 0)
            else { return false }
            sequence &+= 1
            current = CapturedFrame(
                pixelBuffer: pixelBuffer, sequence: sequence, generation: generation, timestamp: timestamp)
            activity = max(activity ?? 0, timestamp)
            self.displayTime = displayTime
            return true
        }
    }
    func heartbeat(generation: UInt64, timestamp: TimeInterval) {
        lock.withLock {
            guard acceptedGeneration == generation, timestamp.isFinite, timestamp >= 0 else { return }
            activity = max(activity ?? 0, timestamp)
            idleEvents += 1
        }
    }
    var idleCount: Int { lock.withLock { idleEvents } }
    var acceptedCount: Int { lock.withLock { Int(sequence) } }
    var snapshot: CapturedFrame? { lock.withLock { current } }
    var lastActivity: TimeInterval? { lock.withLock { activity } }
    func freshFrame(generation: UInt64, now: TimeInterval) -> CapturedFrame? {
        lock.withLock {
            guard let current, current.generation == generation, now.isFinite,
                (0...0.25).contains(now - current.timestamp)
            else { return nil }
            return current
        }
    }
    func get() -> CVPixelBuffer? { snapshot?.pixelBuffer }
    var hasFrame: Bool { snapshot != nil }
    func get(after time: UInt64) -> CVPixelBuffer? {
        lock.withLock { displayTime > time ? current?.pixelBuffer : nil }
    }
    func clear() {
        lock.withLock {
            acceptedGeneration = nil
            current = nil
            activity = nil
            displayTime = 0
        }
    }
}
