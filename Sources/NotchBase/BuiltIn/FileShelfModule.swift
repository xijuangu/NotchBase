import AppKit
import SwiftUI

/// 只在内存中保留本次运行的文件引用。路径不写入偏好，也不读取或复制文件内容。
@MainActor
final class FileShelfModule: FileDropReceiving, ConfigurableModule, ObservableObject {
    let id = "file-shelf"
    let title = "文件中转"
    let icon = "tray.and.arrow.down"
    let summary = "拖入文件或文件夹，稍后拖到其他应用"
    let isEnabledByDefault = true

    struct Options: Codable, Equatable {
        var showsFolder = true
        var removeAfterDrag = false
    }

    private let store: ModuleSettingsStore<Options>
    @Published var options: Options { didSet { store.save(options) } }
    @Published private(set) var files: [URL] = []
    @Published var message: String?

    init(defaults: UserDefaults = .standard) {
        let store = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
        self.store = store
        self.options = store.load()
    }

    func makeExpandedView() -> AnyView { AnyView(FileShelfView(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(FileShelfSettings(model: self)) }
    func restoreDefaults() { options = store.initial }

    func receiveFiles(_ urls: [URL]) -> Bool {
        let incoming = FileTransfer.localURLs(urls)
        guard !incoming.isEmpty else { return false }
        // 重复投放把已有条目移到前面，方便立即取用。
        files = FileTransfer.localURLs(incoming + files)
        message = nil
        return true
    }

    func remove(_ urls: [URL]) {
        let paths = Set(urls.map(\.path))
        files.removeAll { paths.contains($0.path) }
        message = nil
    }

    func finishDrag(_ urls: [URL], copied: Bool) {
        if copied && options.removeAfterDrag { remove(urls) }
    }

    private var chooser: NSOpenPanel?

    func chooseFiles() {
        if let chooser { chooser.makeKeyAndOrderFront(nil); return }
        let panel = NSOpenPanel()
        panel.title = "添加到文件中转"
        panel.prompt = "添加"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        self.chooser = panel
        NSApp.activate()
        panel.begin { [weak self] response in
            guard let self else { return }
            if response == .OK { _ = self.receiveFiles(panel.urls) }
            self.chooser = nil
        }
    }

    func activationDidChange(isActive: Bool) {
        if !isActive { chooser?.cancel(nil) }
    }

    func reportMissingFile() {
        message = "有文件已移动或不可用，请移除后重新拖入"
    }
}

struct FileShelfSettings: View {
    @ObservedObject var model: FileShelfModule

    var body: some View {
        PreferenceGroup("中转列表") {
            PreferenceRow {
                PreferenceToggle("在文件名下显示所在文件夹", isOn: $model.options.showsFolder)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("成功拖出后从列表移除", isOn: $model.options.removeAfterDrag)
            }
        }
        Text("只在本次运行期间保留文件引用。清空列表和退出应用均不影响原文件。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
