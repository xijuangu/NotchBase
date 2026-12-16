import Foundation
import os

/// 诊断日志。默认不输出；带 `--verbose` 启动或设置环境变量 `NOTCHBASE_LOG=1` 时输出到系统日志。
///
/// 查看：`log show --last 2m --predicate 'subsystem == "dev.notchbase.app"'`
enum Log {
    private static let logger = Logger(subsystem: "dev.notchbase.app", category: "app")

    static let isEnabled = ProcessInfo.processInfo.arguments.contains("--verbose")
        || ProcessInfo.processInfo.environment["NOTCHBASE_LOG"] == "1"

    static func debug(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        let text = message()
        logger.notice("\(text, privacy: .public)")
    }
}
