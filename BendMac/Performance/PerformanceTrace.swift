import os

/// Instruments only: interval names and timings, no screen contents or identifiers.
enum PerformanceTrace {
    static let signposter = OSSignposter(subsystem: "local.foldutility.app", category: "performance")
}
