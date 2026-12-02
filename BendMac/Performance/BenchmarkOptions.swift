import Foundation

struct BenchmarkOptions {
    let scenario: String
    let mode: String
    let seconds: Double
    let cycles: Int
    let output: URL
    enum Invalid: Error { case arguments }
    static func parse(_ arguments: [String]) throws -> BenchmarkOptions {
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.count > index + 1 else { return nil }
            return arguments[index + 1]
        }
        guard let scenario = value("--scenario"), ["idle", "active", "cycles"].contains(scenario),
            let output = value("--output"), output.hasPrefix("/"),
            let seconds = Double(value("--seconds") ?? (scenario == "idle" ? "300" : "30")),
            seconds.isFinite, (1...1800).contains(seconds),
            let cycles = Int(value("--cycles") ?? "100"), (1...1000).contains(cycles),
            ["armed", "paused"].contains(value("--mode") ?? "armed")
        else { throw Invalid.arguments }
        return BenchmarkOptions(
            scenario: scenario, mode: value("--mode") ?? "armed", seconds: seconds,
            cycles: cycles, output: URL(fileURLWithPath: output))
    }
}
