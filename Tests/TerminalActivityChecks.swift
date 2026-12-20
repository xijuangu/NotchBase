import Darwin
import Foundation
import SwiftTerm

/// 独立 PTY 和无界面 SwiftTerm 解析器。不读用户配置或历史。
@main
enum TerminalActivityChecks {
    static func main() throws {
        let fm = FileManager.default
        let project = URL(fileURLWithPath: fm.currentDirectoryPath)
        let scratch = project.appendingPathComponent("build/activity/测试 目录-" + UUID().uuidString)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }

        let unavailable = TerminalActivity(temporaryDirectory: scratch.appendingPathComponent("不存在"))
        precondition(unavailable.arguments == ["-f", "-i"])
        precondition(unavailable.environment(["ZDOTDIR=other"]).isEmpty)
        let tracker = TerminalActivity(temporaryDirectory: scratch)
        let other = TerminalActivity(temporaryDirectory: scratch)
        let base = ["HOME=" + scratch.path, "TMPDIR=" + scratch.path, "TERM=xterm-256color",
                    "LANG=en_US.UTF-8", "PATH=/usr/bin:/bin", "ZDOTDIR=other",
                    "PROMPT=%{\u{1b}]6974;%?\u{7}%}> ", "PS2=%{\u{1b}]6974;more\u{7}%}> "]
        let env = tracker.environment(base)
        precondition(env.filter { $0.hasPrefix("ZDOTDIR=") }.count == 1)
        let startup = String(env.last!.dropFirst("ZDOTDIR=".count))
        let folderInfo = try fm.attributesOfItem(atPath: startup)
        let scriptInfo = try fm.attributesOfItem(atPath: startup + "/.zshenv")
        precondition(folderInfo[.posixPermissions] as? Int == 0o700)
        precondition(scriptInfo[.posixPermissions] as? Int == 0o600)

        let terminal = HeadlessTerminal { _ in }
        var events = [TerminalActivity.Event]()
        var prompts = [String]()
        terminal.terminal.registerOscHandler(code: TerminalActivity.oscCode) { bytes in
            precondition(other.receive(bytes) == nil)
            if let event = tracker.receive(bytes) { events.append(event) }
        }
        terminal.terminal.registerOscHandler(code: 6974) { bytes in
            prompts.append(String(decoding: bytes, as: UTF8.self))
        }
        var size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        guard let (pid, fd) = PseudoTerminalHelpers.fork(andExec: "/bin/zsh",
                args: ["/bin/zsh"] + tracker.arguments, env: env, currentDirectory: scratch.path,
                desiredWindowSize: &size), pid > 0 else { fatalError("创建独立 PTY 失败") }
        defer {
            close(fd)
            var status: Int32 = 0
            if waitpid(pid, &status, WNOHANG) == 0 {
                _ = kill(pid, SIGHUP)
                _ = waitpid(pid, &status, 0)
            }
        }

        func send(_ command: String) {
            guard !command.isEmpty else { return }
            let data = Array(command.utf8)
            let count = data.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
            precondition(count == data.count)
        }
        func expect(_ ready: () -> Bool) {
            let end = ContinuousClock.now + .seconds(4)
            while !ready() {
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                precondition(ContinuousClock.now < end && poll(&descriptor, 1, 4000) > 0, "等待 zsh 事件超时")
                var data = [UInt8](repeating: 0, count: 4096)
                let count = read(fd, &data, data.count)
                precondition(count > 0)
                // 刻意把 OSC 切成单字节交给 SwiftTerm。
                for byte in data.prefix(count) { terminal.terminal.feed(byteArray: [byte]) }
            }
        }
        func check(_ command: String, prompt: String, _ expected: [TerminalActivity.Event]) {
            send(command)
            expect { !prompts.isEmpty }
            precondition(prompts == [prompt] && events == expected, "事件异常 \(events)，提示 \(prompts)")
            events.removeAll()
            prompts.removeAll()
        }

        check("", prompt: "0", [])
        precondition(!fm.fileExists(atPath: startup))
        check("    \r", prompt: "0", [])
        check("\u{3}", prompt: "130", [])
        check("printf '中文\r", prompt: "more", [])
        check("内容'\r", prompt: "0", [.started, .finished(0)])
        check("false\r", prompt: "1", [.started, .finished(1)])
        check("[[ $? == 1 && ! -o rcs && -o zle && -z $ZDOTDIR ]]\r", prompt: "0", [.started, .finished(0)])
        check("printf '\\033]6973;foreign:D:0\\a'; false\r", prompt: "1", [.started, .finished(1)])
        send("read -r answer && [[ $answer == test ]]\r")
        expect { events == [.started] }
        check("test\r", prompt: "0", [.started, .finished(0)])
        check("sleep 0.05; (exit 7)\r", prompt: "7", [.started, .finished(7)])
        check("\r", prompt: "7", [])
        check("exec 3>&1 1>/dev/null\r", prompt: "0", [.started, .finished(0)])
        check("exec 1>&3 3>&-\r", prompt: "0", [.started, .finished(0)])
        other.close()
        tracker.close()
        check("true\r", prompt: "0", [])
        send("exit\r")
        print("终端活动通过 · 真实 zsh、空白行、取消、多行、等待输入、退出码、跨块标记、忽略外部标记和清理")
    }
}
