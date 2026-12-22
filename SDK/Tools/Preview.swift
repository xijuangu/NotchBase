import Darwin
import NotchBaseSDK
import SwiftUI

// Load the same dynamic entry as the standard app, from a fresh trusted build.
@MainActor
private func load(path: String, id: String, title: String) -> any NotchModule {
    typealias Factory = @convention(c) () -> UnsafeMutableRawPointer?
    guard let image = dlopen(path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST | RTLD_NODELETE),
          let entry = dlsym(image, "NotchBasePluginCreateV1") else {
        fail("无法加载模块入口，请核对 SDK 和依赖。")
    }
    defer { dlclose(image) }
    guard let reference = unsafeBitCast(entry, to: Factory.self)(),
          let module = Unmanaged<AnyObject>.fromOpaque(reference).takeRetainedValue() as? any NotchModule else {
        fail("无法创建模块。")
    }
    guard module.id == id, module.title == title else {
        fail("请让 Module.swift 中的 id 和 title 与 module.json 保持一致。")
    }
    return module
}

private func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

private enum Mode: String, CaseIterable {
    case expanded = "展开", compact = "紧凑", settings = "设置", hidden = "隐藏"
}

@MainActor
private final class PreviewHost: NSObject, ObservableObject, ModuleHost, NSApplicationDelegate, NSWindowDelegate {
    let module: any NotchModule
    @Published private(set) var active = false
    @Published private(set) var mode = Mode.expanded
    private(set) var compact: (leading: AnyView?, trailing: AnyView?) = (nil, nil)
    private var visible = false
    private var editor: NSWindow?
    private var acting = false
    private(set) var activation = UUID()

    var boundAction: @MainActor @Sendable (String) -> Bool {
        { [weak self, activation] id in
            guard let self, self.activation == activation else { return false }
            return self.perform(id)
        }
    }

    private var testingEditor: NSHostingView<AnyView>?
    var actions: [ModuleAction] {
        guard active else { return [] }
        return (module as? any ModuleActionProviding)?.availableModuleActions ?? []
    }

    @discardableResult
    func perform(_ id: String) -> Bool {
        guard !acting, let entry = actions.first(where: { $0.id == id }) else { return false }
        acting = true
        defer { acting = false }
        entry.action()
        objectWillChange.send()
        return true
    }

    init(module: any NotchModule) {
        self.module = module
        super.init()
        (module as? any HostedModule)?.connect(to: self)
    }

    func enable(_ value: Bool) {
        guard active != value else { return }
        if value { activation = UUID() }
        active = value
        if !value {
            updateVisibility()
            dismissEditor()
        }
        module.activationDidChange(isActive: value)
        if value { updateVisibility() }
    }

    func show(_ next: Mode) {
        guard mode != next else { return }
        mode = next
        updateVisibility()
    }

    private func updateVisibility() {
        // Only module-provided views need updates. A fallback icon belongs to the host.
        compact = active && mode == .compact
            ? (module.makeCompactLeadingView(), module.makeCompactTrailingView())
            : (nil, nil)
        let next = active && (mode == .expanded || compact.leading != nil || compact.trailing != nil)
        guard next != visible else { return }
        visible = next
        module.panelVisibilityDidChange(isVisible: next)
    }

    func reveal(for duration: Duration) -> Bool {
        guard active, NSApp.isRunning else { return false }
        show(.expanded)
        return true
    }

    func presentEditor(title: String, content: AnyView) -> Bool {
        guard active, acting, testingEditor == nil else { return false }
        if let editor {
            NSApp.activate()
            editor.makeKeyAndOrderFront(nil)
            return false
        }
        if !NSApp.isRunning {
            let view = NSHostingView(rootView: content)
            testingEditor = view
            _ = view.fittingSize
            return true
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.delegate = self
        window.title = module.title + " · " + title
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        editor = window
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === editor else { return }
        window.delegate = nil
        window.contentViewController = nil
        editor = nil
    }

    func dismissEditor() { editor?.close(); editor = nil; testingEditor = nil }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { enable(false) }

    func check(_ requested: [String]) {
        for id in requested {
            guard perform(id) else {
                let available = actions.map(\.id).joined(separator: "、")
                fail("找不到操作 \(id)。当前可选操作为 \(available.isEmpty ? "空" : available)。")
            }
            print("已执行操作 · \(id)")
        }
        // Force SwiftUI to evaluate the views, not just their factories.
        // Return from hidden to compact before cycling activation.
        for next in [Mode.expanded, .compact, .settings, .hidden, .compact] {
            show(next)
            let size = NSHostingView(rootView: PreviewCard(host: self)).fittingSize
            guard size.height.isFinite && size.width.isFinite else { fail("请检查视图尺寸。") }
        }
        enable(false)
        enable(true)
        show(.hidden)
        show(.expanded)
        enable(false)
    }
}

private struct PreviewCard: View {
    @ObservedObject var host: PreviewHost

    var body: some View {
        let module = host.module
        Group {
            if !host.active {
                Text("模块已停用").foregroundStyle(.secondary)
            } else {
                switch host.mode {
                case .expanded:
                    VStack(alignment: .leading, spacing: 12) {
                        Label(module.title, systemImage: module.icon).font(.headline).foregroundStyle(.secondary)
                        module.makeExpandedView()
                            .environment(ModuleAction.perform, host.boundAction)
                            .id(host.activation)
                    }
                    .padding(14)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                case .compact:
                    let (leading, trailing) = host.compact
                    HStack(spacing: 40) {
                        if let leading { leading.frame(width: 16, height: 16) }
                        if let trailing { trailing.frame(width: 16, height: 16) }
                        if leading == nil && trailing == nil { Image(systemName: module.icon) }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .padding(12).background(.white.opacity(0.08), in: Capsule())
                case .settings:
                    if let configurable = module as? any ConfigurableModule {
                        configurable.makeSettingsView()
                    } else {
                        Text("此模块没有独立设置").foregroundStyle(.secondary)
                    }
                case .hidden:
                    Text("面板已隐藏").foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 380)
        .padding(.vertical, 18)
        .environment(\.colorScheme, .dark)
    }
}

private struct PreviewWindow: View {
    @ObservedObject var host: PreviewHost

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Picker("预览", selection: Binding(get: { host.mode }, set: { host.show($0) })) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden().pickerStyle(.segmented)
                Toggle("启用", isOn: Binding(get: { host.active }, set: { host.enable($0) })).toggleStyle(.switch)
            }
            .padding()
            ScrollView { PreviewCard(host: host) }
                .frame(maxWidth: .infinity)
                .background(Color.black)
            HStack {
                Text("本次预览使用临时配置").font(.caption).foregroundStyle(.secondary)
                if !host.actions.isEmpty {
                    Spacer()
                    let perform = host.boundAction
                    Menu("快捷操作") {
                        ForEach(host.actions) { entry in
                            Button(entry.title) { _ = perform(entry.id) }
                        }
                    }.fixedSize()
                }
            }.padding(10)
        }
        .frame(minWidth: 424, minHeight: 260)
        .tint(.teal)
    }
}

@main @MainActor
private enum Preview {
    private struct Manifest: Decodable {
        let id: String
        let title: String
        let capabilities: Set<String>?
    }

    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 4, ["dev", "test"].contains(args[1]),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: Data(args[3].utf8))
        else { fail("请通过 module.py 启动预览。") }
        let app = NSApplication.shared
        let module = load(path: args[2], id: manifest.id, title: manifest.title)
        if let declared = manifest.capabilities {
            let actual = ModuleCapability.provided(by: module).map(\.rawValue)
            if declared != Set(actual) {
                let list = actual.map { "\"\($0)\"" }.joined(separator: ", ")
                fail("请把 module.json 中的 capabilities 改为 [\(list)]，与 Module.swift 的可选协议保持一致。")
            }
        }
        let host = PreviewHost(module: module)
        host.enable(true)
        if args[1] == "test" {
            host.check(Array(args.dropFirst(4)))
            let receipt = URL(fileURLWithPath: args[2]).deletingPathExtension().appendingPathExtension("tested")
            guard FileManager.default.createFile(atPath: receipt.path, contents: nil) else {
                fail("无法保存临时测试结果。")
            }
            print("PASS · \(module.title) · 标识、视图和启停检查通过")
            return
        }
        app.delegate = host
        app.setActivationPolicy(.regular)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 432, height: 350),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "\(module.title) · 模块预览"
        window.contentView = NSHostingView(rootView: PreviewWindow(host: host))
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        app.run()
    }
}
