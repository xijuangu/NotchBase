import NotchBaseSDK
import SwiftUI

@MainActor
final class DropCountModule: FileDropReceiving, TextDropReceiving, ModuleActionProviding, ObservableObject {
    let id = "org.example.drop-count"
    let title = "投放计数"
    let icon = "tray.and.arrow.down"
    let summary = "拖入文件或文字查看数量"
    private static let empty = "拖入文件或文字"
    @Published private(set) var result = DropCountModule.empty

    func makeExpandedView() -> AnyView { AnyView(ResultView(module: self)) }

    // 仅保留计数，文件路径和原文用完即释放。
    func receiveFiles(_ urls: [URL]) -> Bool {
        result = "\(urls.count) 个文件或文件夹"
        return true
    }

    func receiveText(_ text: String) -> Bool {
        result = "\(text.count) 个字符"
        return true
    }

    var moduleActions: [ModuleAction] {
        [ModuleAction(id: "clear", title: "清除结果", icon: "arrow.counterclockwise") { [weak self] in
            self?.result = Self.empty
        }]
    }
}

private struct ResultView: View {
    @ObservedObject var module: DropCountModule

    var body: some View { Text(module.result).frame(maxWidth: .infinity, alignment: .leading) }
}
