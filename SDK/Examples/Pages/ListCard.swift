import NotchBaseSDK
import SwiftUI

struct ListCard: View {
    @ObservedObject var model: PagesModule
    @Environment(ModuleAction.perform) private var perform

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let warning = model.warning { ModuleUI.status(warning, warning: true) }
            if !model.ready {
                NotchButton(title: "重试读取") { _ = perform("retry") }
            } else {
                if model.items.isEmpty {
                    ModuleUI.status("每行一项，拖入文字或点「新增」")
                } else {
                    CardPageRows(slots: min(model.items.count, model.pageSize)) {
                        ForEach(model.visible) { item in
                            ChecklistRow(item: item) { model.setDone($0, for: item.id) }
                        }
                    }
                }
                HStack {
                    ModuleUI.actionButton("新增", primary: true) { _ = perform("add") }
                    if model.items.contains(where: \.done) {
                        NotchButton(title: "清理已完成") { _ = perform("clear") }
                    }
                    Spacer()
                    if model.pageCount > 1 {
                        CardPageControls(subject: "清单", page: model.page, count: model.pageCount,
                                         turn: model.turnPage)
                    }
                }
            }
        }
        .animateChange(.feedback, for: model.page)
    }
}

private struct ChecklistRow: View {
    let item: PagesModule.Item
    let setDone: (Bool) -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        Toggle(isOn: Binding(get: { item.done }, set: { setDone($0) })) {
            HStack(spacing: 7) {
                Image(systemName: item.done ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16))
                    .foregroundStyle(item.done ? Color.mint : Color.primary.opacity(0.8))
                Text(item.title).strikethrough(item.done).lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .contentShape(Rectangle())
        }
        .toggleStyle(.button)
        .buttonStyle(IslandPressStyle())
        .focused($focused)
        .background(.primary.opacity(hovering ? 0.17 : 0.07), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.mint.opacity(focused ? 1 : 0), lineWidth: 2))
        .onHover { hovering = $0 }
        .privacySensitive()
        .accessibilityLabel(item.title)
        .accessibilityValue(item.done ? "已完成" : "未完成")
    }
}

struct AddItems: View {
    @ObservedObject var model: PagesModule
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("每行一项，保存后以明文留在这台 Mac 上。").font(.callout)
            TextEditor(text: $model.draft)
                .focused($typing)
                .accessibilityLabel("待办内容，每行一项")
                .frame(height: 128)
            if let warning = model.warning { ModuleUI.status(warning, warning: true) }
            HStack {
                Spacer()
                Button("取消") { model.finishEditing(save: false) }
                Button("保存") { model.finishEditing(save: true) }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(model.draft.isEmpty)
            }
        }
        .padding(14).frame(width: 360)
        .onAppear { typing = true }
        .onDisappear { model.draft = "" }
    }
}

struct ListSettings: View {
    @ObservedObject var model: PagesModule
    @State var draft: PagesModule.Options

    var body: some View {
        PreferenceGroup("清单") {
            PreferenceRow {
                Picker("每页项数", selection: $draft.pageSize) {
                    ForEach(PagesModule.Options.sizes, id: \.self) { size in Text("\(size) 项") }
                }
                .pickerStyle(.segmented)
            }
            PreferenceRow { PreferenceToggle("显示未完成数量", isOn: $draft.showCount) }
            PreferenceRow {
                Spacer()
                Button("取消") { draft = model.options }
                Button("保存") { model.apply(draft) }
            }
            .disabled(draft == model.options)
        }
        .onReceive(model.$options) { draft = $0 }
    }
}
