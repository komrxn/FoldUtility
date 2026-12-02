import CoreGraphics

@MainActor final class PermissionCoordinator {
    private let preflight: () -> Bool
    private let request: () -> Bool
    init(
        preflight: @escaping () -> Bool = CGPreflightScreenCaptureAccess,
        request: @escaping () -> Bool = CGRequestScreenCaptureAccess
    ) {
        self.preflight = preflight
        self.request = request
    }
    var allowAutomaticStart: Bool { preflight() }
    func requestForUserApply() -> Bool { preflight() || request() }
}
