import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var environment: AppEnvironment?
    private var pendingFiles: [URL] = []
    private let reopen = Notification.Name("dev.notchbase.app.showPreferences")

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Finder 与开发目录可能存在两份同标识的应用。让先启动的实例处理设置。
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
               $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
           }) {
            DistributedNotificationCenter.default().postNotificationName(
                reopen, object: nil, userInfo: nil, deliverImmediately: true
            )
            if !pendingFiles.isEmpty {
                let alert = NSAlert()
                alert.messageText = "另一份 NotchBase 已在运行"
                alert.informativeText = "请在已打开的 NotchBase 中选择「设置 → 模块与页面 → 导入…」。"
                alert.runModal()
            }
            NSApp.terminate(nil)
            return
        }
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(reopenSettings(_:)), name: reopen, object: nil
        )
        let environment = AppEnvironment()
        self.environment = environment
        environment.start()
        if !pendingFiles.isEmpty {
            environment.openSharedCards(pendingFiles)
            pendingFiles = []
        }
    }

    // 访达可能在 didFinishLaunching 之前送达。保留文件地址，启动后交给预览窗口。
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let environment else {
            pendingFiles = Array((pendingFiles + urls).prefix(2))
            return
        }
        environment.openSharedCards(urls)
    }

    /// 菜单栏图标隐藏时，也可从访达或聚焦搜索再次打开应用进入设置。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        environment?.showSettings()
        return false
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        environment?.refreshLoginStatus()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let warnings = environment?.quitWarnings, !warnings.isEmpty else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "退出 NotchBase？"
        alert.informativeText = warnings.joined(separator: "\n")
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "退出")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        environment?.stop()
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func reopenSettings(_ notification: Notification) {
        environment?.showSettings()
    }
}
