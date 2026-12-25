import SwiftUI

struct AIQuotaSettings: View {
    @ObservedObject var model: AIQuotaModule
    @State private var editing: AIQuotaAccount?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("账户").fontWeight(.medium)
                Spacer()
                Button {
                    editing = AIQuotaAccount(provider: .kimi)
                } label: {
                    Label("添加账户", systemImage: "plus")
                }
                .disabled(model.accounts.count >= 6)
            }
            if model.accounts.isEmpty {
                Text("连接 Kimi Coding Plan、DeepSeek、Codex 或自定义 API。")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(model.accounts) { account in
                        if account.id != model.accounts.first?.id { Divider().padding(.leading, 12) }
                        Button {
                            editing = account
                        } label: {
                            HStack(spacing: 7) {
                                Text(account.title).fontWeight(.medium).lineLimit(1)
                                if !account.name.isEmpty {
                                    Text(account.provider.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                if account.threshold != nil {
                                    Image(systemName: "bell.badge").help("已开启低额度提醒")
                                }
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 12).frame(height: 36).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("编辑「\(account.title)」")
                    }
                }
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
            }
            Divider()
            Picker("刷新频率", selection: Binding(get: { model.refreshSeconds }, set: { model.setRefreshSeconds($0) })) {
                ForEach(QuotaInterval.seconds, id: \.self) { Text(QuotaInterval.label($0)).tag($0) }
            }
            Text(model.refreshSeconds == 0 ? "仅在手动刷新时查询和检查提醒。"
                 : "模块可见时自动查询。开启提醒的账户在后台也会刷新，遇到限流会降低频率。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("紧凑宽度", selection: $model.indicatorWidth) {
                ForEach(QuotaWidth.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            if model.accounts.count > 1 {
                Picker("紧凑指示", selection: Binding<UUID?>(
                    get: { model.rotates ? nil : model.selectedAccount?.id },
                    set: { id in
                        if let account = model.accounts.first(where: { $0.id == id }) { model.select(account) }
                        else { model.setRotation(true) }
                    }
                )) {
                    Text("每 10 秒轮播").tag(nil as UUID?)
                    ForEach(model.accounts) { Text($0.title).tag(Optional($0.id)) }
                }
            }
        }
        .sheet(item: $editing) { item in
            VStack(alignment: .leading, spacing: 16) {
                Text(model.accounts.contains(item) ? "编辑账户" : "添加账户").font(.headline)
                AIQuotaAccountEditor(model: model, account: item) { editing = nil }
            }
            .frame(width: 392).padding(22)
        }
    }
}

struct AIQuotaAccountEditor: View {
    @ObservedObject var model: AIQuotaModule
    @State private var account: AIQuotaAccount
    @State private var key = ""
    @State private var threshold: String
    @State private var feedback = ""
    @State private var confirming = false
    @State private var saving = false
    private let original: AIQuotaAccount?
    private let finish: () -> Void

    init(model: AIQuotaModule, account: AIQuotaAccount, finish: @escaping () -> Void) {
        self.model = model
        self.original = model.accounts.first { $0.id == account.id }
        self.finish = finish
        _account = State(initialValue: account)
        _threshold = State(initialValue: account.threshold?.description ?? "")
    }

    private var placeholder: String {
        if let original, AIQuotaCredential(original, key: "").matches(account) { return "留空保留原密钥" }
        return account.provider == .kimi ? "Kimi Code 密钥" : "API Key"
    }

    private var limitUnit: String {
        switch account.provider {
        case .kimi, .codex: "%"
        case .deepseek: "账户币种"
        case .custom: account.unit.label
        }
    }

    private func row<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            Text(label).frame(width: 76, alignment: .leading)
            content().labelsHidden().accessibilityLabel(label).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            row("服务") {
                Picker("服务", selection: $account.provider) {
                    ForEach(AIQuotaProvider.allCases, id: \.self) { service in
                        Text(service.title).tag(service)
                            .disabled(service == .codex && model.accounts.contains { $0.provider == .codex && $0.id != account.id })
                    }
                }
                .onChange(of: account.provider) {
                    key = ""
                    threshold = ""
                    feedback = ""
                    account.address = ""
                    account.authentication = .bearer
                    account.path = "data.remaining"
                    account.unit = .CNY
                }
            }
            row("账户名称") { TextField("选填，默认使用服务名称", text: $account.name) }
            if account.provider == .custom {
                row("查询地址") {
                    TextField("https://example.com/usage", text: $account.address)
                        .onChange(of: account.address) { key = "" }
                }
                row("认证方式") {
                    Picker("认证方式", selection: $account.authentication) {
                        Text("无需认证").tag(AIQuotaAuth.none)
                        Text("Bearer").tag(AIQuotaAuth.bearer)
                        Text("X-API-Key").tag(AIQuotaAuth.apiKey)
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: account.authentication) { key = "" }
                }
                row("结果字段") { TextField("data.items.0.remaining", text: $account.path) }
                row("单位") {
                    Picker("单位", selection: $account.unit) {
                        ForEach(AIQuotaUnit.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .onChange(of: account.unit) { threshold = "" }
                }
            }
            if account.auth != .none {
                row("API 密钥") {
                    TextField(placeholder, text: $key)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .help("可直接粘贴，输入时可见。已保存的密钥不会回填。")
                }
            }
            HStack {
                description.foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if account.provider == .kimi {
                    Link("获取密钥", destination: URL(string: "https://www.kimi.com/code/console")!)
                } else if account.provider == .deepseek {
                    Link("获取密钥", destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                }
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            Divider()
            row("提醒阈值") {
                HStack {
                    TextField("留空关闭提醒", text: $threshold)
                    Text(limitUnit).foregroundStyle(.secondary)
                }
            }
            Text(model.refreshSeconds == 0
                 ? "手动刷新时检查额度，降至阈值和恢复时各提醒一次。"
                 : "设置后，面板收起时也会定期检查，降至阈值和恢复时各提醒一次。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !feedback.isEmpty { Text(feedback).font(.callout).foregroundStyle(.red) }
        }
        .textFieldStyle(.roundedBorder)
        .background(AccountEditCommands())
    }

    private var description: Text {
        switch account.provider {
        case .kimi: Text("使用国内站会员密钥，保存在本机钥匙串。")
        case .deepseek: Text("密钥保存在本机钥匙串。多币种时按第一项提醒。")
        case .codex: Text("使用本机 Codex 已登录的 ChatGPT 账户，查询各周期的用量。")
        case .custom: Text("通过 HTTPS GET 读取剩余额度。密钥保存在本机钥匙串。")
        }
    }

    var body: some View {
        VStack(spacing: 16) {
            ViewThatFits(in: .vertical) {
                form.fixedSize(horizontal: false, vertical: true)
                ScrollView { form.padding(.horizontal, 3) }
            }
            .frame(minHeight: 182, maxHeight: 480)
            Divider()
            HStack {
                if original != nil {
                    Button("断开连接…", role: .destructive) { confirming = true }
                        .confirmationDialog("断开此账户？", isPresented: $confirming, titleVisibility: .visible) {
                            Button("断开连接", role: .destructive) { submit(remove: true) }
                        } message: {
                            Text("将移除此账户和保存在本机的密钥。")
                        }
                }
                Spacer()
                Button("取消", action: finish).keyboardShortcut(.cancelAction)
                Button("保存") { submit(remove: false) }.keyboardShortcut(.defaultAction)
            }
        }
        .frame(minWidth: 376, idealWidth: 396)
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .onDisappear { key = "" }
    }

    private func submit(remove: Bool) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                if remove {
                    try await model.disconnect(account)
                } else {
                    let text = threshold.trimmingCharacters(in: .whitespacesAndNewlines)
                    if text.isEmpty { account.threshold = nil }
                    else if text.utf8.count <= 24, text.wholeMatch(of: /[0-9]+(?:\.[0-9]+)?/) != nil {
                        account.threshold = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
                    } else { throw AIQuotaIssue.invalidThreshold }
                    account.name = account.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    account.address = account.address.trimmingCharacters(in: .whitespacesAndNewlines)
                    account.path = account.path.trimmingCharacters(in: .whitespacesAndNewlines)
                    try await model.save(account, key: key.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                key = ""
                finish()
            } catch { feedback = (error as? AIQuotaIssue ?? .keychain).rawValue }
        }
    }
}

/// 设置中的 sheet 没有编辑菜单。只把本表单所在窗口的编辑命令转给正在输入的文本框。
private struct AccountEditCommands: NSViewRepresentable {
    func makeNSView(context: Context) -> Commands { Commands() }
    func updateNSView(_ view: Commands, context: Context) {}

    final class Commands: NSView {
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard let window, window.attachedSheet == nil,
                  let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
                  event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command
            else { return false }
            switch event.charactersIgnoringModifiers {
            case "a": editor.selectAll(nil)
            case "c": editor.copy(nil)
            case "x": editor.cut(nil)
            case "v": editor.pasteAsPlainText(nil)
            case "z": editor.undoManager?.undo()
            default: return false
            }
            return true
        }
    }
}

private extension AIQuotaUnit {
    var label: String {
        switch self {
        case .CNY: "人民币"
        case .USD: "美元"
        case .percent: "剩余百分比"
        case .requests: "次数"
        case .tokens: "Token"
        }
    }
}
