import ServiceManagement

/// 开机自动启动（SMAppService，不需要额外的 Helper）。
@MainActor
final class LaunchAtLogin: ObservableObject {
    @Published private(set) var isEnabled: Bool
    /// 用户需要在“系统设置 › 通用 › 登录项”里手动允许。
    @Published private(set) var requiresApproval: Bool
    @Published private(set) var errorMessage: String?

    private let service = SMAppService.mainApp

    init() {
        let status = service.status
        self.isEnabled = status == .enabled
        self.requiresApproval = status == .requiresApproval
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    func openSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func refresh() {
        let status = service.status
        isEnabled = status == .enabled
        requiresApproval = status == .requiresApproval
    }
}
