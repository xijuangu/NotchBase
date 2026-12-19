import SwiftUI
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 显式拖入或手动输入一段文字后显示字符数。模块只持有计数，不保存原文。
@MainActor
public final class SelectionCard: TextDropReceiving, ModuleActionProviding, HostedModule, ObservableObject {
    public let id = "example.selection-count"
    public let title = "字符统计"
    public let icon = "textformat.123"
    public let summary = "统计拖入或手动输入的文字，仅保留字符数"
    public let isEnabledByDefault = false

    @Published public private(set) var characterCount: Int?
    private weak var host: (any ModuleHost)?

    public init() {}

    public func connect(to host: any ModuleHost) {
        self.host = host
    }

    public func makeExpandedView() -> AnyView {
        AnyView(CounterView(model: self))
    }

    public func receiveText(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        characterCount = text.count
        return true
    }

    public func activationDidChange(isActive: Bool) {
        if !isActive { characterCount = nil }
    }

    public var moduleActions: [ModuleAction] {
        [
            ModuleAction(id: "count", title: "输入文字…", icon: "pencil") { [weak self] in
                guard let self, let host else { return }
                let editor = CountEditor { [weak self] text in
                    guard let self, receiveText(text) else { return }
                    self.host?.dismissEditor()
                    self.host?.reveal(for: .seconds(3))
                }
                host.presentEditor(title: "字符统计", content: AnyView(editor))
            },
            ModuleAction(id: "show", title: "显示统计", icon: "eye") { [weak self] in
                self?.host?.reveal(for: .seconds(3))
            }
        ]
    }
}

private struct CounterView: View {
    @ObservedObject var model: SelectionCard

    var body: some View {
        HStack {
            if let count = model.characterCount {
                Text("\(count) 个字符").monospacedDigit()
            } else {
                Text("把选中的文字拖到面板")
            }
            Spacer()
        }
    }
}

private struct CountEditor: View {
    @State private var text = ""
    let submit: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("输入要统计的文字", text: $text)
                .onSubmit { submit(text) }
            HStack {
                Text("只保留字符数").foregroundStyle(.secondary)
                Spacer()
                Button("统计") { submit(text) }.disabled(text.isEmpty)
            }
        }
        .padding()
        .frame(width: 360)
    }
}
