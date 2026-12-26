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

private enum PresentationArea: String, CaseIterable {
    case continuous = "连续", split = "刘海", title = "标题"
    var size: CGSize {
        switch self {
        case .split: CGSize(width: 101, height: 21)
        case .continuous: CGSize(width: 276, height: 24)
        case .title: CGSize(width: 120, height: 21)
        }
    }
}

/// Each activation gets its own route, as in the app.
@MainActor
private class PreviewPort: ModuleSettingsHost {
    weak var host: PreviewHost?
    init(_ host: PreviewHost) { self.host = host }
    func requestSettings() -> Bool { host?.requestSettings() ?? false }
    func reveal(for duration: Duration) -> Bool { host?.reveal(for: duration) ?? false }
    func presentEditor(title: String, content: AnyView) -> Bool {
        host?.presentEditor(title: title, content: content) ?? false
    }
    func dismissEditor() { host?.dismissEditor() }
}

private final class NoticePort: PreviewPort, CompactNoticeDelivery {
    func post(_ notice: CompactNotice) -> (any CompactNoticeTicket)? {
        post(notice, kind: notice.inferredKind)
    }
    func post(_ notice: CompactNotice, kind: NoticeKind) -> (any CompactNoticeTicket)? {
        guard let host, host.active, host.port === self else { return nil }
        return host.display.queue.post(notice, source: host.module.id, kind: kind)
    }
}

/// 在真实分配时检查作者返回的原始字段，避免为诊断再次请求尺寸。
@MainActor
private final class PreviewLayout: ModuleLayoutProviding {
    let id: String
    private let provider: any ModuleLayoutProviding
    private let warn: (String) -> Void

    init(_ provider: any ModuleLayoutProviding, warn: @escaping (String) -> Void) {
        id = provider.id
        self.provider = provider
        self.warn = warn
    }

    var title: String { provider.title }
    var icon: String { provider.icon }
    func makeExpandedView() -> AnyView { provider.makeExpandedView() }
    func layoutDidChange(_ allocation: ModuleAllocation) { provider.layoutDidChange(allocation) }
    func idealSize(in space: ModuleSpace) -> ModuleSize {
        let size = provider.idealSize(in: space)
        let invalid = size.invalidFields.map { "\(space.surface).\($0)" }
        if !invalid.isEmpty {
            warn("\(invalid.joined(separator: "、")) 需要大于零的有限值，已采用默认尺寸。")
        }
        return size.validated
    }
}

@MainActor
private final class PreviewHost: NSObject, ObservableObject, NSApplicationDelegate, NSWindowDelegate {
    let module: any NotchModule
    let display = NoticeDisplay(queue: NoticeQueue())
    private(set) var port: PreviewPort?
    @Published var area = PresentationArea.continuous { didSet { layout(); renderNotice() } }
    @Published var reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { didSet { renderNotice() } }
    @Published var limit: CGFloat = 354 { didSet { layout(); renderNotice() } }
    @Published private(set) var card = CGSize(width: 354, height: 0)
    @Published private(set) var indicator: ModuleCompactLayout?
    @Published private(set) var diagnostic: String?

    private lazy var layoutProvider: PreviewLayout? = {
        guard let provider = module as? any ModuleLayoutProviding else { return nil }
        return PreviewLayout(provider) { [weak self] message in
            guard let self, diagnostic != message else { return }
            diagnostic = message
            print(message)
        }
    }()

    private func layout() {
        guard active else { return }
        let provider = layoutProvider
        if mode == .expanded, let provider {
            let capacity = ModuleSpace(surface: .card, available: CGSize(width: limit, height: 460),
                                       page: CGSize(width: limit + 26, height: 510))
            let ideal = provider.idealSize(in: capacity)
            let width = min(limit, ceil(max(354, ideal.width ?? 0)))
            let height = min(ideal.height ?? 0, capacity.available.height)
            let size = CGSize(width: width, height: height)
            card = size
            provider.layoutDidChange(.init(space: capacity, size: size))
            let view = NSHostingView(rootView: module.makeExpandedView().frame(width: width))
            let measured = max(height, view.fittingSize.height)
            if measured > height {
                card.height = measured
                provider.layoutDidChange(.init(space: capacity, size: card))
            }
        } else if mode == .compact {
            let split = area == .split
            let available = split ? area.size : PresentationArea.continuous.size
            let natural = CGSize(width: 16, height: 16)
            let sides = ModuleCompactLayout.resolve(provider: provider, surface: .indicator, noticeID: nil,
                available: available, split: split, left: compact.leading == nil ? nil : natural,
                right: compact.trailing == nil ? nil : natural, spacing: 8)
            indicator = sides
            sides.deliver(to: provider)
        }
    }

    private func checkSizes() {
        guard let provider = layoutProvider else { return }
        show(.expanded)
        let widths = [354, 480, 600, 420].map { value -> String in
            limit = CGFloat(value)
            guard card.width.isFinite, card.width > 0, card.width <= limit,
                  card.height.isFinite && card.height >= 0 else { fail("请核对卡片尺寸。") }
            return String(Int(card.width))
        }
        limit = 354
        for surface in [ModuleSurface.indicator, .notice, .title] {
            for side in [ModuleSide.left, .right] {
                let split = surface != .title
                _ = provider.idealSize(in: ModuleSpace(surface: surface, available: split ? PresentationArea.split.size : PresentationArea.title.size,
                    side: side, isSplit: split, noticeID: surface == .indicator ? nil : UUID()))
            }
        }
        print("PASS moduleLayout · \(widths.joined(separator: " / "))")
    }

    private func renderNotice() {
        let result = display.queue.current?.kind == .result
        display.bannerWidth = card.width + 26
        display.titleSize = PresentationArea.title.size
        display.update(module: active ? layoutProvider ?? module : nil, title: area == .title,
                       compact: result ? NoticeDisplay.bannerContent(width: 300) : area.size,
                       split: area == .split && !result, ready: true, reduced: reduced)
    }

    // Validate the actual payloads emitted by the module. No timer or window per waiting item.
    private func checkNotices() {
        var count = 0
        while let item = display.queue.current {
            for place in PresentationArea.allCases {
                for reduced in [false, true] {
                    // 与交互预览共用一次真实排版，检查标题切换和刘海分侧。
                    area = place
                    self.reduced = reduced
                    guard let presentation = display.visible, presentation.item.id == item.id,
                          presentation.title == (place == .title),
                          presentation.split == (place == .split && item.kind == .progress)
                    else { fail("无法在\(place.rawValue)位置显示\(item.notice.accessibilityLabel)。") }
                    let layout = presentation.layout
                    guard presentation.duration.isFinite, presentation.duration >= item.minimumDuration,
                          layout.size.width <= presentation.available.width * (presentation.split ? 2 : 1),
                          layout.size.height <= presentation.available.height,
                          (layout.left != nil) == (item.notice.left != nil),
                          (layout.right != nil) == (item.notice.right != nil)
                    else { fail("请检查紧凑通知的可用空间。") }
                    _ = presentation.frame(at: presentation.duration)
                }
            }
            display.queue.consume(item.id)
            count += 1
        }
        if count > 0 { print("PASS compactNotices · \(count) · 连续、刘海、标题与减弱动态效果") }
    }
    @Published private(set) var active = false
    @Published private(set) var mode = Mode.expanded
    private(set) var compact: (leading: AnyView?, trailing: AnyView?) = (nil, nil)
    private var visible = false
    private var editor: NSWindow?
    private var acting = false
    private var pendingDrop: (sequence: Int, kind: DropKind)?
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
        display.onChange = { [weak self] in self?.renderNotice() }
        display.open = { [weak self] id in
            guard let self, display.queue.consume(id) else { return }
            show(.expanded)
        }
    }

    func enable(_ value: Bool) {
        guard active != value else { return }
        if value { activation = UUID() }
        active = value
        if value, let source = module as? any HostedModule {
            let port = source is any CompactNoticeProviding ? NoticePort(self) : PreviewPort(self)
            self.port = port
            source.connect(to: port)
        }
        if !value {
            port?.host = nil
            port = nil
            display.queue.clear()
            renderNotice()
            updateVisibility()
            dismissEditor()
        }
        module.activationDidChange(isActive: value)
        if value { updateVisibility() }
    }

    func show(_ next: Mode) {
        guard mode != next else { return }
        let leavesPage = active && mode == .expanded
        mode = next
        updateVisibility()
        if leavesPage { (module as? any PageExitObserving)?.pageDidClose() }
    }

    private func updateVisibility() {
        pendingDrop = nil
        // Only module-provided views need updates. A fallback icon belongs to the host.
        compact = active && mode == .compact
            ? (module.makeCompactLeadingView(), module.makeCompactTrailingView())
            : (nil, nil)
        layout()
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

    func requestSettings() -> Bool {
        guard active, visible, mode == .expanded, module is any ConfigurableModule,
              editor == nil, testingEditor == nil else { return false }
        show(.settings)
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

    private func confirm(_ warning: String?, action: String) -> Bool {
        guard let warning else { return true }
        let alert = NSAlert()
        alert.messageText = action + "？"
        alert.informativeText = warning
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: action).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    func setEnabled(_ enabled: Bool) {
        if enabled || confirm((module as? any ModuleWithTemporaryWork)?.disableWarning, action: "停用模块") {
            enable(enabled)
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === editor else { return true }
        return confirm((module as? any ModuleWithTemporaryWork)?.editorCloseWarning, action: "放弃未保存的更改")
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let warning = active ? (module as? any ModuleWithTemporaryWork)?.quitWarning : nil
        return confirm(warning, action: "退出预览") ? .terminateNow : .terminateCancel
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === editor else { return }
        window.delegate = nil
        window.contentViewController = nil
        editor = nil
    }

    func dismissEditor() {
        editor?.close()
        editor = nil
        testingEditor = nil
        if mode == .settings { show(.expanded) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { enable(false); display.stop() }

    func check(_ requested: [String]) {
        for id in requested {
            guard perform(id) else {
                let available = actions.map(\.id).joined(separator: "、")
                fail("找不到操作 \(id)。当前可选操作为 \(available.isEmpty ? "空" : available)。")
            }
            print("已执行操作 · \(id)")
        }
        checkNotices()
        checkSizes()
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

// One preview window represents one expanded destination. Use the same file-first
// decoder as the app, including its local URL, text size and single-item checks.
extension PreviewHost: NSDraggingDestination {
    private func target(_ board: NSPasteboard) -> DropKind? {
        guard active, mode == .expanded, let kind = DropKind(types: board.types) else { return nil }
        switch kind {
        case .files: return module is any FileDropReceiving ? kind : nil
        case .text: return module is any TextDropReceiving ? kind : nil
        }
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        pendingDrop = nil
        guard sender.draggingSourceOperationMask.contains(.copy), let kind = target(sender.draggingPasteboard)
        else { return [] }
        pendingDrop = (sender.draggingSequenceNumber, kind)
        return .copy
    }

    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let pendingDrop, pendingDrop.sequence == sender.draggingSequenceNumber,
              sender.draggingSourceOperationMask.contains(.copy),
              target(sender.draggingPasteboard) == pendingDrop.kind else { return [] }
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        if sender == nil || sender?.draggingSequenceNumber == pendingDrop?.sequence { pendingDrop = nil }
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard draggingUpdated(sender) == .copy, let kind = pendingDrop?.kind else { return false }
        pendingDrop = nil
        guard kind.deliver(from: sender.draggingPasteboard, to: module) else { return false }
        objectWillChange.send()
        return true
    }

    func checkDrop(_ sample: String, in folder: URL) {
        // Test receiver callbacks even in sessions without the AppKit pasteboard service.
        let accepted: Bool
        switch sample {
        case "files":
            guard let receiver = module as? any FileDropReceiving else { fail("此模块未实现 fileDrop。") }
            let files = ["示例 1.txt", "示例 2.txt"].map { folder.appendingPathComponent($0) }
            do {
                for file in files {
                    try Data(file.lastPathComponent.utf8).write(to: file, options: .withoutOverwriting)
                }
            } catch { fail("创建投放样例失败 · \(error.localizedDescription)") }
            accepted = receiver.receiveFiles(FileTransfer.localURLs(files))
        case "text":
            guard let receiver = module as? any TextDropReceiving else { fail("此模块未实现 textDrop。") }
            accepted = receiver.receiveText("整理资料\n发送报告")
        default: fail("请选择 files 或 text。")
        }
        guard accepted else { fail("模块拒绝了 \(sample) 投放样例。请检查接收回调和支持的格式。") }
        print("PASS drop \(sample)")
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
                            .frame(width: host.card.width)
                            .frame(minHeight: host.card.height)
                    }
                    .padding(13)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                case .compact:
                    let (leading, trailing) = host.compact
                    let left = host.indicator?.left
                    let right = host.indicator?.right
                    HStack(spacing: host.indicator?.spacing ?? 8) {
                        if let leading { leading.frame(width: left?.width ?? 16, height: left?.height ?? 16) }
                        if host.area == .split { Capsule().fill(.white.opacity(0.09)).frame(width: 102, height: 22) }
                        if let trailing { trailing.frame(width: right?.width ?? 16, height: right?.height ?? 16) }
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
        .frame(width: host.mode == .expanded ? host.card.width + 26 : 380)
        .padding(.vertical, 18)
        .environment(\.colorScheme, .dark)
    }
}

private struct PreviewNotice: View {
    @ObservedObject var display: NoticeDisplay
    var body: some View {
        if let p = display.visible {
            HStack(spacing: 0) {
                if p.split {
                    CompactNoticeView(display: display, presentation: p, side: .left)
                    Capsule().fill(.white.opacity(0.09)).frame(width: 102, height: 22)
                    CompactNoticeView(display: display, presentation: p, side: .right)
                } else {
                    CompactNoticeView(display: display, presentation: p, prominent: p.item.kind == .result)
                }
            }
            .padding(.vertical, 8).padding(.horizontal, 12)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.bottom, 8)
        }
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
                Toggle("启用", isOn: Binding(get: { host.active }, set: { host.setEnabled($0) })).toggleStyle(.switch)
            }
            .padding()
            if host.module is any ModuleLayoutProviding {
                HStack {
                    Picker("宽度上限", selection: $host.limit) {
                        Text("标准").tag(CGFloat(354))
                        Text("适中").tag(CGFloat(480))
                        Text("宽敞").tag(CGFloat(600))
                    }.pickerStyle(.segmented)
                    Text("\(Int(host.card.width)) pt").monospacedDigit().foregroundStyle(.secondary)
                }.padding([.horizontal, .bottom])
                if let issue = host.diagnostic { Text(issue).font(.caption).padding(.horizontal) }
            }
            if host.module is any CompactNoticeProviding {
                HStack(spacing: 18) {
                    Picker("提醒位置", selection: $host.area) {
                        ForEach(PresentationArea.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented)
                    Toggle("减弱动态效果", isOn: $host.reduced)
                }.padding([.horizontal, .bottom])
                PreviewNotice(display: host.display)
            }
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
        .frame(minWidth: max(424, host.card.width + 66), minHeight: 260)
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
        guard args.count >= 5, ["dev", "test"].contains(args[1]),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: Data(args[3].utf8))
        else { fail("请通过 module.py 启动预览。") }
        let app = NSApplication.shared
        let module = load(path: args[2], id: manifest.id, title: manifest.title)
        let provided = ModuleCapability.provided(by: module)
        let modern = provided.contains(.compactNotices) || provided.contains(.moduleLayout)
        let actual = provided.map(\.rawValue)
        if (manifest.capabilities != nil || modern) && manifest.capabilities != Set(actual) {
            let list = actual.map { "\"\($0)\"" }.joined(separator: ", ")
            let version = modern ? "2.6.0" : "2.5.0"
            fail("请在 module.json 填写 minimumHostVersion \(version) 或更高版本，并把 capabilities 改为 [\(list)]。")
        }
        let host = PreviewHost(module: module)
        host.enable(true)
        if args[1] == "test" {
            let binary = URL(fileURLWithPath: args[2])
            if !args[4].isEmpty { host.checkDrop(args[4], in: binary.deletingLastPathComponent()) }
            host.check(Array(args.dropFirst(5)))
            let receipt = binary.deletingPathExtension().appendingPathExtension("tested")
            guard FileManager.default.createFile(atPath: receipt.path, contents: nil) else {
                fail("无法保存临时测试结果。")
            }
            print("PASS · \(module.title) · 标识、视图和启停检查通过")
            return
        }
        app.delegate = host
        app.setActivationPolicy(.regular)
        let width = module is any ModuleLayoutProviding ? 676 : 460
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 410),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "\(module.title) · 模块预览"
        window.contentView = NSHostingView(rootView: PreviewWindow(host: host))
        if module is any FileDropReceiving || module is any TextDropReceiving {
            window.delegate = host
            window.registerForDraggedTypes([.fileURL, .string])
        }
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.displayIfNeeded()
        let shown = URL(fileURLWithPath: args[2]).deletingPathExtension().appendingPathExtension("shown")
        guard window.isVisible, FileManager.default.createFile(atPath: shown.path, contents: nil) else {
            fail("无法确认预览窗口已显示。")
        }
        app.activate(ignoringOtherApps: true)
        app.run()
    }
}
