import ServiceManagement

@MainActor protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}
@MainActor private struct MainAppLoginService: LoginItemService {
    var status: SMAppService.Status { SMAppService.mainApp.status }
    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}
@MainActor final class LoginItemController {
    private let service: any LoginItemService
    init(service: (any LoginItemService)? = nil) { self.service = service ?? MainAppLoginService() }
    var enabled: Bool { service.status == .enabled }
    var requiresApproval: Bool { service.status == .requiresApproval }
    func setEnabled(_ enabled: Bool) throws {
        if enabled { try service.register() } else { try service.unregister() }
    }
}
