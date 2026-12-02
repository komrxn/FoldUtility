import AppKit
import CoreGraphics

/// Public workspace events cover sleep and user switching. Lock notifications and the
/// lock dictionary key are undocumented macOS signals, isolated here for personal builds.
@MainActor final class SessionMonitor {
    enum Condition: Hashable { case awake, displayAwake, sessionActive, unlocked }
    private var conditions: [Condition: Bool] = [
        .awake: true, .displayAwake: true, .sessionActive: true, .unlocked: true,
    ]
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    var onInterrupt: (() -> Void)?
    var onActive: (() -> Void)?
    var isActive: Bool { conditions.values.allSatisfy { $0 } }
    init(observeSystem: Bool = true) {
        guard observeSystem else { return }
        refreshSession()
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification) { $0.set(.awake, false) }
        observe(workspace, NSWorkspace.didWakeNotification) {
            $0.refreshSession()
            $0.set(.awake, true)
        }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.set(.displayAwake, false) }
        observe(workspace, NSWorkspace.screensDidWakeNotification) {
            $0.refreshSession()
            $0.set(.displayAwake, true)
        }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.set(.sessionActive, false) }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) {
            $0.refreshSession()
            $0.set(.sessionActive, true)
        }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.set(.unlocked, false) }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.set(.unlocked, true) }
    }
    func set(_ condition: Condition, _ value: Bool) {
        let active = isActive
        conditions[condition] = value
        if active && !isActive { onInterrupt?() }
        if !active && isActive { onActive?() }
    }
    private func refreshSession() {
        // TYPE-EXCEPTION: CoreGraphics exposes heterogeneous session properties.
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else {
            set(.sessionActive, false)
            return
        }
        if let locked = session["CGSSessionScreenIsLocked"] as? Bool { set(.unlocked, !locked) }
        set(
            .sessionActive,
            session[kCGSessionOnConsoleKey as String] as? Bool == true
                && session[kCGSessionLoginDoneKey as String] as? Bool == true)
    }
    private func observe(
        _ center: NotificationCenter, _ name: Notification.Name,
        action: @escaping @MainActor (SessionMonitor) -> Void
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
        observers.append((center, token))
    }
    deinit { for (center, token) in observers { center.removeObserver(token) } }
}
