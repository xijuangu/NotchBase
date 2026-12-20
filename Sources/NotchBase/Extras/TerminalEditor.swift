import AppKit
import Darwin

/// 只在用户选择编辑器操作后解析应用。任何文件都不交给不受限制的默认打开方式。
enum TerminalEditor: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic, vscode, cursor, xcode

    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "自动选择"
        case .vscode: "VS Code"
        case .cursor: "Cursor"
        case .xcode: "Xcode"
        }
    }

    private var bundleID: String? {
        switch self {
        case .automatic: nil
        case .vscode: "com.microsoft.VSCode"
        case .cursor: "com.todesktop.230313mzl4w4u92"
        case .xcode: "com.apple.dt.Xcode"
        }
    }

    enum Failure: LocalizedError {
        case invalidFile, unavailable(TerminalEditor), launch

        var errorDescription: String? {
            switch self {
            case .invalidFile: "文件已失效或不是可读的本地文件"
            case .unavailable(.automatic): "未找到 VS Code、Cursor 或 Xcode"
            case .unavailable(let editor): "未找到 \(editor.title)，请在终端设置中更换编辑器"
            case .launch: "无法启动编辑器或打开文件，请检查编辑器设置"
            }
        }
    }

    /// 工作区请求始终同时指定应用和目标，不依赖自定义 URL 协议的默认处理程序。
    enum Request: Equatable {
        case workspace(URL, URL)
        case xed(URL, [String])
    }

    static func isLocalFile(_ url: URL) -> Bool {
        let path = url.path
        guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              path.hasPrefix("/"), !path.hasPrefix("//"), path.utf8.count <= TerminalPaths.maxPathBytes,
              TerminalPaths.safe(path) else { return false }
        var info = stat()
        var volume = statfs()
        return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && statfs(path, &volume) == 0
            && TerminalPaths.accepts(mode: info.st_mode, volumeFlags: volume.f_flags) && access(path, R_OK) == 0
    }

    func request(_ location: TerminalLocation, preferred: String?, find: (String) -> URL?) throws -> Request {
        var choices = [self]
        if self == .automatic {
            choices = [.vscode, .cursor, .xcode]
            if let preferred, let index = choices.firstIndex(where: { $0.bundleID == preferred }) {
                choices.insert(choices.remove(at: index), at: 0)
            }
        }
        for editor in choices {
            guard let id = editor.bundleID, let app = find(id) else { continue }
            guard let line = location.line, line > 0 else { return .workspace(location.url, app) }
            if editor == .xcode {
                // xed 支持按行定位。绝对路径作为独立参数，不拼入 shell 命令。
                return .xed(app, ["xed", "--line", String(line), location.url.path])
            }
            var components = URLComponents()
            components.scheme = editor == .cursor ? "cursor" : "vscode"
            components.host = "file"
            components.path = location.url.path + ":\(line):\(max(location.column ?? 1, 1))"
            guard let target = components.url else { throw Failure.invalidFile }
            return .workspace(target, app)
        }
        throw Failure.unavailable(self)
    }

    @MainActor
    func open(_ location: TerminalLocation) async throws {
        let valid = await Task.detached(priority: .userInitiated) { Self.isLocalFile(location.url) }.value
        try Task.checkCancellation()
        guard valid else { throw Failure.invalidFile }
        let workspace = NSWorkspace.shared
        let preferred = self == .automatic
            ? workspace.urlForApplication(toOpen: location.url).flatMap { Bundle(url: $0)?.bundleIdentifier } : nil
        let target = try request(location, preferred: preferred, find: workspace.urlForApplication(withBundleIdentifier:))
        switch target {
        case let .workspace(url, application):
            do {
                _ = try await workspace.open([url], withApplicationAt: application, configuration: .init())
            } catch {
                throw Failure.launch
            }
        case let .xed(application, arguments):
            // DEVELOPER_DIR 只在子进程内生效，保留系统当前选择的开发工具路径。
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
                var environment = ProcessInfo.processInfo.environment
                environment["DEVELOPER_DIR"] = application.path
                process.environment = environment
                process.arguments = arguments
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                process.terminationHandler = { task in
                    if task.terminationStatus == 0 { continuation.resume() }
                    else { continuation.resume(throwing: Failure.launch) }
                }
                do { try process.run() } catch { continuation.resume(throwing: Failure.launch) }
            }
        }
    }
}
