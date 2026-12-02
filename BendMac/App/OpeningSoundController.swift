import AppKit
import FoldCore
import os

@MainActor final class OpeningSoundController {
    var enabled = false { didSet { if !enabled { cancel() } } }
    private var state = OpeningSoundState()
    private var task: Task<Void, Never>?
    private var scheduledDeadline: TimeInterval?
    private let play: () -> Void
    init(play: (() -> Void)? = nil) {
        self.play =
            play ?? {
                guard let sound = NSSound(named: "Tink") else {
                    Logger(subsystem: "local.foldutility.app", category: "sound").error(
                        "System opening sound is unavailable")
                    return
                }
                sound.volume = 0.2
                _ = sound.play()
            }
    }
    func handle(_ event: EffectCompletion, workingAngle: Double) {
        guard enabled else { return }
        let now = ProcessInfo.processInfo.systemUptime
        _ = state.handle(event, now: now, workingAngle: workingAngle)
        guard state.deadline != scheduledDeadline else { return }
        task?.cancel()
        task = nil
        scheduledDeadline = state.deadline
        guard let deadline = state.deadline else { return }
        task = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0, deadline - ProcessInfo.processInfo.systemUptime)))
            } catch { return }
            guard let self, self.enabled, self.scheduledDeadline == deadline else { return }
            if self.state.handle(.tick, now: ProcessInfo.processInfo.systemUptime, workingAngle: workingAngle)
            {
                self.play()
            }
            self.task = nil
            self.scheduledDeadline = nil
        }
    }

    private func cancel() {
        task?.cancel()
        task = nil
        scheduledDeadline = nil
        state = OpeningSoundState()
    }
    deinit { task?.cancel() }
}
