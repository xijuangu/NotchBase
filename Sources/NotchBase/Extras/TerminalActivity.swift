import Darwin
import Foundation

/// 只接收本标签 zsh 的执行边界。事件仅供界面提示，不能作为执行命令的依据。
final class TerminalActivity {
    enum Event: Equatable { case started, finished(Int32) }
    static let oscCode = 6973

    private let channel = UUID().uuidString + ":"
    private var startup: URL?
    private(set) var available = false
    private var running = false
    private var closed = false

    /// -d 禁止全局启动脚本。唯一的临时 .zshenv 随即关闭 RCS，并移除 ZDOTDIR。
    /// 不能建立专属目录时，保留原来的精简终端，关闭命令提示功能。
    init(temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        guard temporaryDirectory.isFileURL else { return }
        let path = temporaryDirectory.appendingPathComponent("NotchBase-zsh.XXXXXX").path
        var template = Array(path.utf8CString)
        let created = template.withUnsafeMutableBufferPointer { buffer in
            mkdtemp(buffer.baseAddress!).map { String(cString: $0) }
        }
        guard let created else { return }
        let folder = URL(fileURLWithPath: created, isDirectory: true)
        startup = folder
        // zsh 只在完整命令进入执行阶段时触发 preexec。precmd 在空回车时也会触发。
        // 钩子不读取参数、命令正文或历史。仅写入连接终端的描述符，避免污染重定向后的标准输出。
        let hook = """
        unsetopt RCS
        unset ZDOTDIR
        _notchbase_emit() {
            if [[ -t 2 ]]; then
                builtin printf '\\033]\(Self.oscCode);\(channel)%s\\a' "$1" >&2
            elif [[ -t 1 ]]; then
                builtin printf '\\033]\(Self.oscCode);\(channel)%s\\a' "$1"
            fi
        }
        _notchbase_begin() {
            _notchbase_emit C
            if [[ -t 2 ]]; then
                builtin printf '\\033]133;C\\a' >&2
            elif [[ -t 1 ]]; then
                builtin printf '\\033]133;C\\a'
            fi
        }
        _notchbase_end() { _notchbase_emit "D:$?" }
        preexec_functions+=(_notchbase_begin)
        precmd_functions+=(_notchbase_end)

        """
        let file = folder.appendingPathComponent(".zshenv").path
        let fd = Darwin.open(file, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { close(); return }
        let data = Data(hook.utf8)
        let count = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, $0.count) }
        let complete = Darwin.close(fd) == 0
        if !complete || count != data.count { close() }
    }

    deinit { close() }

    var arguments: [String] { startup == nil ? ["-f", "-i"] : ["-d", "-i"] }

    func environment(_ base: [String]) -> [String] {
        let clean = base.filter { !$0.hasPrefix("ZDOTDIR=") }
        guard let startup else { return clean }
        return clean + ["ZDOTDIR=" + startup.path]
    }

    /// SwiftTerm 已经处理跨分块的 OSC，只校验本会话固定长度的短载荷。
    func receive(_ bytes: ArraySlice<UInt8>) -> Event? {
        guard !closed, bytes.count <= channel.utf8.count + 5,
              bytes.starts(with: channel.utf8) else { return nil }
        let payload = bytes.dropFirst(channel.utf8.count)
        if payload.elementsEqual("C".utf8) {
            guard !running else { return nil }
            running = true
            return .started
        }
        guard payload.starts(with: "D:".utf8) else { return nil }
        let digits = payload.dropFirst(2)
        guard !digits.isEmpty, digits.allSatisfy({ (48...57).contains($0) }),
              let code = UInt8(String(decoding: digits, as: UTF8.self)) else { return nil }
        available = true
        removeStartup()
        guard running else { return nil }
        running = false
        return .finished(Int32(code))
    }

    func close() {
        available = false
        closed = true
        running = false
        removeStartup()
    }

    private func removeStartup() {
        guard let startup else { return }
        // 仅删除本实例创建的文件和空目录，绝不递归删除。
        unlink(startup.appendingPathComponent(".zshenv").path)
        rmdir(startup.path)
        self.startup = nil
    }
}
