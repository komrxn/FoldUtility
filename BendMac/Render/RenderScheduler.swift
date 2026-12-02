import Foundation

/// No waiting on main: drop an obsolete draw when both command slots are occupied.
final class RenderInFlightGate {
    private let lock = NSLock()
    private var count = 0
    var available: Bool { lock.withLock { count < 2 } }
    func acquire() -> Bool {
        lock.withLock {
            guard count < 2 else { return false }
            count += 1
            return true
        }
    }
    func release() { lock.withLock { count -= 1 } }
}
struct RenderMetricsSnapshot {
    let draws: Int
    let blurBuilds: Int
    let textureAllocations: Int
    let inFlight: Int
    let maximumInFlight: Int
    let retainedBuffers: Int
    let gpuMilliseconds: [Double]
    let presentedFrames: Int
    let presentationSeconds: Double
    let presentationIntervalsMilliseconds: [Double]
}
final class RenderCounters {
    private let lock = NSLock()
    private var draws = 0
    private var inFlight = 0
    private var maximumInFlight = 0
    private var sources: [ObjectIdentifier: Int] = [:]
    private var gpuTimes: [Double] = []
    private var presentedFrames = 0
    private var firstPresentation: Double?
    private var lastPresentation: Double?
    private var presentationIntervals: [Double] = []
    func presented(at time: Double) {
        guard time.isFinite, time > 0 else { return }
        lock.withLock {
            if let lastPresentation {
                guard time > lastPresentation else { return }
                presentationIntervals.append((time - lastPresentation) * 1000)
                if presentationIntervals.count > 240 {
                    presentationIntervals.removeFirst(presentationIntervals.count - 240)
                }
            } else {
                firstPresentation = time
            }
            lastPresentation = time
            presentedFrames += 1
        }
    }
    func submitted(source: ObjectIdentifier?) {
        lock.withLock {
            draws += 1
            inFlight += 1
            maximumInFlight = max(maximumInFlight, inFlight)
            if let source { sources[source, default: 0] += 1 }
        }
    }
    func completed(source: ObjectIdentifier?, milliseconds: Double) {
        lock.withLock {
            inFlight -= 1
            if let source {
                if sources[source] == 1 { sources[source] = nil } else { sources[source, default: 1] -= 1 }
            }
            if milliseconds.isFinite, milliseconds > 0 {
                gpuTimes.append(milliseconds)
                if gpuTimes.count > 240 { gpuTimes.removeFirst(gpuTimes.count - 240) }
            }
        }
    }
    func snapshot(blurBuilds: Int, allocations: Int, latest: ObjectIdentifier?) -> RenderMetricsSnapshot {
        lock.withLock {
            var retained = Set(sources.keys)
            if let latest { retained.insert(latest) }
            return RenderMetricsSnapshot(
                draws: draws, blurBuilds: blurBuilds, textureAllocations: allocations, inFlight: inFlight,
                maximumInFlight: maximumInFlight, retainedBuffers: retained.count, gpuMilliseconds: gpuTimes,
                presentedFrames: presentedFrames,
                presentationSeconds: (lastPresentation ?? 0) - (firstPresentation ?? 0),
                presentationIntervalsMilliseconds: presentationIntervals)
        }
    }
}
