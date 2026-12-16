import Foundation

/// 命令行参数。
struct LaunchArguments {
    enum ShowPanel {
        case compact
        case expanded
    }

    /// 启动后立即显示面板并保持，不因鼠标移开而收起。调试和截图用。
    /// `--show-panel` 等价于 `--show-panel=expanded`。
    let showPanel: ShowPanel?

    init(arguments: [String] = CommandLine.arguments) {
        if arguments.contains("--show-panel=compact") {
            showPanel = .compact
        } else if arguments.contains("--show-panel") || arguments.contains("--show-panel=expanded") {
            showPanel = .expanded
        } else {
            showPanel = nil
        }
    }
}
