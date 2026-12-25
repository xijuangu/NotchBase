import Foundation
import os

/// 启动一次短命的官方 app-server，登录和授权由它处理。
struct AIQuotaCodex: Sendable {
    var executable: URL?
    var timeout: Duration = .seconds(12)

    private static func installed() -> URL? {
        let candidates = [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codex").path
        ]
        return candidates.first(where: FileManager.default.isExecutableFile(atPath:)).map { URL(fileURLWithPath: $0) }
    }

    func read() async throws -> AIQuotaResult {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    do {
                        continuation.resume(returning: try exchange(cancelled: cancelled))
                    } catch is CancellationError {
                        continuation.resume(throwing: CancellationError())
                    } catch let issue as AIQuotaIssue {
                        continuation.resume(throwing: issue)
                    } catch {
                        continuation.resume(throwing: AIQuotaIssue.codex)
                    }
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private typealias Object = [String: Any]

    private func exchange(cancelled: OSAllocatedUnfairLock<Bool>) throws -> AIQuotaResult {
        guard !cancelled.withLock({ $0 }) else { throw CancellationError() }
        guard let url = executable ?? Self.installed() else { throw AIQuotaIssue.missingCLI }
        let process = Process()
        let input = Pipe(), output = Pipe()
        process.executableURL = url
        process.arguments = ["app-server"]
        process.currentDirectoryURL = URL(fileURLWithPath: "/")
        let allowed = ["HOME", "USER", "TMPDIR", "LANG", "LC_ALL", "CODEX_HOME", "HTTPS_PROXY", "NO_PROXY"]
        var environment = ProcessInfo.processInfo.environment.filter { allowed.contains($0.key) }
        environment["PATH"] = "/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        defer {
            try? writer.close()
            try? reader.close()
            if process.isRunning {
                process.terminate()
                let limit = ContinuousClock.now + .milliseconds(250)
                while process.isRunning, ContinuousClock.now < limit { Thread.sleep(forTimeInterval: 0.01) }
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        func send(_ message: String) throws {
            try writer.write(contentsOf: Data((message + "\n").utf8))
        }
        try send(#"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"notchbase","title":"NotchBase","version":"1.0.0"}}}"#)
        let deadline = ContinuousClock.now + timeout
        var pending = Data(), received = 0, expected = 1
        var descriptor = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while ContinuousClock.now < deadline {
            if cancelled.withLock({ $0 }) { throw CancellationError() }
            let ready = poll(&descriptor, 1, 100)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw AIQuotaIssue.codex }
            let part = reader.availableData
            guard !part.isEmpty else { throw AIQuotaIssue.codex }
            received += part.count
            guard received <= 256 * 1024 else { throw AIQuotaIssue.oversized }
            pending.append(part)
            while let end = pending.firstIndex(of: 10) {
                let line = pending[..<end]
                pending.removeSubrange(...end)
                guard let message = try? JSONSerialization.jsonObject(with: line) as? Object,
                      message["method"] == nil, let id = message["id"] as? NSNumber,
                      CFGetTypeID(id) != CFBooleanGetTypeID(), id == NSNumber(value: expected) else { continue }
                guard message["error"] == nil, let result = message["result"] as? Object else { throw AIQuotaIssue.codex }
                if cancelled.withLock({ $0 }) { throw CancellationError() }
                if expected == 2 { return try Self.decode(result) }
                expected = 2
                try send(#"{"method":"initialized","params":{}}"#)
                try send(#"{"id":2,"method":"account/rateLimits/read"}"#)
            }
        }
        throw AIQuotaIssue.timeout
    }

    private static func decode(_ result: Object) throws -> AIQuotaResult {
        let buckets = result["rateLimitsByLimitId"] as? Object
        guard let bucket = (buckets?["codex"] as? Object) ?? (result["rateLimits"] as? Object) else {
            throw AIQuotaIssue.missingWindows
        }
        func positiveInteger(_ value: Any?) -> Int? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let integer = Int(exactly: number), integer > 0 else { return nil }
            return integer
        }
        let values = ["primary", "secondary"].compactMap { key -> AIQuotaValue? in
            guard let window = bucket[key] as? Object, let percent = window["usedPercent"] as? NSNumber,
                  let used = AIQuotaClient.number(percent), (0...100).contains(used) else { return nil }
            let reset = positiveInteger(window["resetsAt"]).flatMap {
                $0 <= 253402300799 ? Date(timeIntervalSince1970: Double($0)) : nil
            }
            return .init(amount: 100 - used, unit: .percent,
                         minutes: positiveInteger(window["windowDurationMins"]), reset: reset)
        }
        guard !values.isEmpty else { throw AIQuotaIssue.missingWindows }
        return .init(values: values)
    }
}
