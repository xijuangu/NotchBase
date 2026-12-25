import SwiftUI

@main
struct AIQuotaChecks {
    static let sampleKey = "synthetic-fixture"

    @MainActor
    static func main() async throws {
        if CommandLine.arguments.dropFirst() == ["--render"] {
            try await render()
            return
        }
        if CommandLine.arguments.dropFirst() == ["--live-codex"] {
            let count = (try? await AIQuotaCodex().read().values.count) ?? 0
            print("Codex valid=\(count > 0)")
            if count == 0 { exit(1) }
            return
        }
        guard CommandLine.arguments.count == 1 else { exit(2) }
        try await deepSeek()
        try await missingBalance()
        try await customService()
        try await safeRequests()
        try await privateTransport()
        try await contracts()
        try await interruptedCodex()
        try await newModule()
        try await privateAccounts()
        try await manualQueries()
        try await visibleOnly()
        try await fastRefresh()
        try await thresholds()
        try await compactSelection()
        try await expiredWindow()
        try await accountEditor()
        try await invalidEditorInput()
        try await mixedResponses()
        try await stoppedQueries()
        try await manualWindowEnd()
        try await pausedQueue()
        try await distinctNames()
        try await codexWithoutLimits()
        print("AI quota checks passed")
    }

    actor DelayedService {
        var waiting: [CheckedContinuation<(Int, Data), Never>] = []
        var requests = 0
        func query() async -> (Int, Data) {
            requests += 1
            return await withCheckedContinuation { waiting.append($0) }
        }
        func finish() {
            for continuation in waiting { continuation.resume(returning: (200, Data(#"{"data":{"remaining":0}}"#.utf8))) }
            waiting.removeAll()
        }
        func waitForTwoRequests() async throws {
            try await waitForRequestCount(2)
            precondition(waiting.count == 2)
        }
        func waitForRequestCount(_ count: Int) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            while requests < count && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            precondition(requests == count)
        }
    }

    @MainActor
    static func pausedQueue() async throws {
        for manual in [false, true] {
            let name = "notchbase.ai-quota.checks." + UUID().uuidString
            let defaults = UserDefaults(suiteName: name)!
            defer { defaults.removePersistentDomain(forName: name) }
            let service = DelayedService()
            let client = AIQuotaClient { _ in await service.query() }
            let model = AIQuotaModule(defaults: defaults, vault: MemoryVault(), client: client, clock: Clock())
            for i in 1...3 {
                try await model.save(.init(provider: .custom, name: "账户 \(i)", address: "https://example.test/\(i)"),
                                     key: sampleKey)
            }
            model.activationDidChange(isActive: true)
            model.panelVisibilityDidChange(isVisible: true)
            try await service.waitForTwoRequests()
            if manual { model.setRefreshSeconds(0) } else { model.panelVisibilityDidChange(isVisible: false) }
            await service.finish()
            try await eventually("running queries completed") { model.accounts.prefix(2).allSatisfy { !model.status($0).loading } }
            let count = await service.requests
            let waiting = model.accounts[2]
            precondition(count == 2 && !model.status(waiting).loading && model.status(waiting).result == nil)
            if manual { model.refresh(waiting) } else { model.panelVisibilityDidChange(isVisible: true) }
            try await service.waitForRequestCount(3)
            await service.finish()
            try await eventually("resumed pending query") { model.status(waiting).result != nil }
            model.activationDidChange(isActive: false)
        }
    }

    @MainActor
    static func manualWindowEnd() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = Clock()
        let client = AIQuotaClient { _ in
            (200, Data(#"{"usages":{"limit_5h":{"used_ratio":0.4,"reset_time":"2026-12-31T23:05:00Z"}}}"#.utf8))
        }
        let model = AIQuotaModule(defaults: defaults, vault: MemoryVault(), client: client, clock: clock)
        model.setRefreshSeconds(0)
        model.activationDidChange(isActive: true)
        model.panelVisibilityDidChange(isVisible: true)
        let account = AIQuotaAccount(provider: .kimi)
        try await model.save(account, key: sampleKey)
        model.refreshAll()
        try await eventually("one manual read") { model.status(account).result != nil }
        let stamp = model.status(account).attempted
        precondition(clock.wake == clock.now.addingTimeInterval(300))
        clock.advance(300)
        precondition(model.isStale(account) && clock.wake == nil)
        precondition(model.status(account).attempted == stamp && !model.status(account).loading)
        model.activationDidChange(isActive: false)
    }

    @MainActor
    static func distinctNames() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AIQuotaModule(defaults: defaults, vault: MemoryVault())
        for _ in 1...3 { try await model.save(.init(provider: .deepseek), key: sampleKey) }
        precondition(model.accounts.map(\.title) == ["DeepSeek", "DeepSeek 2", "DeepSeek 3"])
        do {
            try await model.save(.init(provider: .kimi, name: "deepseek"), key: sampleKey)
            preconditionFailure("duplicate account label accepted")
        } catch { precondition(model.accounts.count == 3) }
        try await model.save(.init(provider: .kimi), key: sampleKey)
        do {
            try await model.save(.init(provider: .deepseek, name: "Kimi"), key: sampleKey)
            preconditionFailure("two accounts would show the same compact title")
        } catch { precondition(model.accounts.count == 4) }
    }

    static func codexWithoutLimits() async throws {
        let client = try fakeCodex(reply: Data(#"{"id":2,"result":{"rateLimits":{}}}"#.utf8))
        do { _ = try await client.read(); preconditionFailure("missing windows") }
        catch let error as AIQuotaIssue { precondition(error.rawValue.contains("/status")) }
    }

    @MainActor
    static func stoppedQueries() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let service = DelayedService(), host = Host(), clock = Clock(), vault = MemoryVault()
        let client = AIQuotaClient { _ in await service.query() }
        let model = AIQuotaModule(defaults: defaults, vault: vault, client: client, clock: clock)
        model.connect(to: host)
        for i in 1...6 {
            try await model.save(.init(provider: .custom, name: "账户 \(i)", address: "https://example.test/\(i)",
                                       threshold: 10), key: sampleKey)
        }
        model.activationDidChange(isActive: true)
        try await service.waitForTwoRequests()
        model.activationDidChange(isActive: false)
        await service.finish()
        try await Task.sleep(for: .milliseconds(30))
        precondition(model.accounts.allSatisfy { model.status($0).result == nil && !model.status($0).loading })
        precondition(clock.wake == nil && host.notices.isEmpty)
        let account = model.accounts[0]
        let wrong = await vault.get(model.accounts[1].id)!
        await vault.put(account.id, data: wrong)
        model.setRefreshSeconds(0)
        model.activationDidChange(isActive: true)
        model.refresh(account)
        try await eventually("wrong account credential rejected") { model.status(account).issue == .invalidKey }
        model.activationDidChange(isActive: false)
    }

    static func mixedResponses() async throws {
        let codex = try fakeCodex(reply: Data(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":"bad"},"secondary":{"usedPercent":15}}}}"#.utf8))
        let client = AIQuotaClient(http: { request in
            if request.url?.host == "api.kimi.com" {
                return (200, Data(#"{"limits":[{"window":{"duration":5,"timeUnit":"HOUR"},"detail":{"limit":20,"used":6}}]}"#.utf8))
            }
            return (200, Data(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"?"},{"currency":"USD","total_balance":"2.18"}]}"#.utf8))
        }, codex: codex)
        let deep = try await client.read(.init(provider: .deepseek), key: sampleKey)
        precondition(deep.summary?.unit == .USD && deep.summary?.amount == Decimal(string: "2.18"))
        let window = try await client.read(.init(provider: .codex), key: "")
        precondition(window.values == [.init(amount: 85, unit: .percent)])
        let usage = try await client.read(.init(provider: .kimi), key: sampleKey)
        precondition(usage.values == [.init(amount: 70, unit: .percent, minutes: 300)])
    }

    @MainActor
    static func invalidEditorInput() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let model = AIQuotaModule(defaults: defaults, vault: MemoryVault())
        let invalid: [(AIQuotaAccount, AIQuotaIssue)] = [
            (.init(provider: .kimi, threshold: 101), .invalidThreshold),
            (.init(provider: .deepseek, threshold: -1), .invalidThreshold),
            (.init(provider: .custom, address: "https://example.test", unit: .percent, threshold: 105), .invalidThreshold),
            (.init(provider: .kimi, name: "一行\n两行"), .invalidName),
            (.init(provider: .kimi, name: String(repeating: "a", count: 17)), .invalidName),
            (.init(provider: .custom, name: "工作", address: "https://example.test/" + sampleKey), .privateKey)
        ]
        for (account, expected) in invalid {
            do { try await model.save(account, key: sampleKey) }
            catch let issue as AIQuotaIssue where issue == expected { continue }
            print("FAIL invalid account settings accepted")
            exit(1)
        }
        precondition(model.accounts.isEmpty)
    }

    @MainActor
    static func render() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = Clock(), host = Host()
        let source = try Data(contentsOf: URL(fileURLWithPath: "Tests/Contracts/ai-quota.json"))
        let samples = try JSONSerialization.jsonObject(with: source) as! [String: [[String: Any]]]
        func sample(_ id: String) throws -> Data {
            let item = samples["cases"]!.first { $0["id"] as? String == id }!
            return try JSONSerialization.data(withJSONObject: item["body"]!)
        }
        let deep = try sample("deepseek-multi")
        let kimi = Data(#"{"usages":{"limit_5h":{"used_ratio":0.68,"reset_time":"2027-01-01T00:00:00Z"},"limit_month_total":{"used_ratio":0.1,"reset_time":"2027-01-31T15:59:00Z"}}}"#.utf8)
        let codex = Data(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1798761600},"secondary":{"usedPercent":84,"windowDurationMins":10080,"resetsAt":1799110800}}}}"#.utf8)
        let custom = try sample("custom-tokens")
        let client = AIQuotaClient(http: { request in
            switch request.url?.host {
            case "api.deepseek.com": (200, deep)
            case "api.kimi.com": (200, kimi)
            case "example.test": (200, custom)
            default: throw AIQuotaIssue.network
            }
        }, codex: try fakeCodex(reply: codex))
        let model = AIQuotaModule(defaults: defaults, vault: MemoryVault(), client: client, clock: clock)
        model.connect(to: host)
        model.activationDidChange(isActive: true)
        model.panelVisibilityDidChange(isVisible: true)
        func capture(_ body: AnyView, _ id: String, width: CGFloat, dark: Bool = false) throws {
            let root = body.frame(width: width)
                .padding(14)
                .background(dark ? Color(white: 0.083) : Color(NSColor.windowBackgroundColor))
                .environment(\.colorScheme, dark ? .dark : .light)
            let view = NSHostingView(rootView: root)
            let size = view.fittingSize
            precondition(size.width <= width + 29 && size.height > 28 && size.height < 800)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let directory = URL(fileURLWithPath: "build/qa", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appending(path: "ai-quota-\(id).png"))
            window.contentView = nil
        }
        try capture(model.makeExpandedView(), "empty", width: 354, dark: true)
        model.availableModuleActions.first?.action()
        try capture(host.editor!, "add", width: 396)
        let account = AIQuotaAccount(provider: .custom, name: "项目", address: "https://example.test/usage",
                                     path: "data.items.0.remaining", unit: .tokens, threshold: 2000)
        try await model.save(.init(provider: .kimi), key: sampleKey)
        try await model.save(.init(provider: .deepseek, name: "工作"), key: sampleKey)
        try await model.save(.init(provider: .codex, threshold: 20), key: "")
        try await model.save(account, key: sampleKey)
        try await eventually("all synthetic accounts") { model.accounts.allSatisfy { model.status($0).result != nil } }
        try capture(model.makeExpandedView(), "card", width: 354, dark: true)
        try capture(model.makeExpandedView(), "narrow", width: 296, dark: true)
        let wide = CGSize(width: 600, height: 360)
        model.layoutDidChange(.init(space: .init(surface: .card, available: wide), size: wide))
        try capture(model.makeExpandedView(), "wide", width: 600, dark: true)
        try capture(model.makeSettingsView(), "settings", width: 384)
        try capture(AnyView(AIQuotaAccountEditor(model: model, account: account) {}), "custom", width: 396)
        try capture(model.makeCompactTrailingView()!, "indicator", width: 96, dark: true)
        model.activationDidChange(isActive: false)
        print("Synthetic AI quota previews saved to build/qa")
    }

    @MainActor
    final class FixtureEditor: NSTextView {
        // The synthetic edit never reads or modifies the system clipboard.
        override func pasteAsPlainText(_ sender: Any?) {
            insertText(AIQuotaChecks.sampleKey, replacementRange: selectedRange())
        }
    }

    @MainActor
    static func editCommands(_ editor: AnyView) {
        let view = NSHostingView(rootView: editor.frame(width: 396))
        let window = NSWindow(contentRect: .init(origin: .zero, size: view.fittingSize),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = view
        defer { window.contentView = nil }
        view.layoutSubtreeIfNeeded()
        func inputs(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField { return [field] }
            return view.subviews.flatMap { inputs($0) }
        }
        func command(_ key: String) -> Bool {
            window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: key == "a" ? 0 : 9)!)
        }
        let field = inputs(view).first { $0.placeholderString == "Kimi Code 密钥" }!
        precondition(!(field is NSSecureTextField))
        field.selectText(nil)
        let current = window.firstResponder as! NSTextView
        current.string = "abc"
        current.setSelectedRange(.init(location: 3, length: 0))
        precondition(command("a") && current.selectedRange().length == 3)
        let stub = FixtureEditor(frame: NSRect(x: 0, y: 0, width: 160, height: 24))
        stub.isFieldEditor = true
        view.addSubview(stub)
        precondition(window.makeFirstResponder(stub) && window.firstResponder === stub)
        precondition(command("v") && stub.string == sampleKey)
    }

    @MainActor
    static func accountEditor() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let host = Host()
        let module = AIQuotaModule(defaults: defaults, vault: MemoryVault())
        module.connect(to: host)
        module.activationDidChange(isActive: true)
        module.availableModuleActions.first?.action()
        guard let editor = host.editor else { print("FAIL missing editor"); exit(1) }
        editCommands(editor)
        let editorSize = NSHostingView(rootView: editor).fittingSize
        precondition(editorSize.width >= 360 && editorSize.height >= 180 && editorSize.height <= 600)
        let account = AIQuotaAccount(provider: .custom, name: "工作", address: "https://example.test")
        try await module.save(account, key: sampleKey)
        let settings = NSHostingView(rootView: module.makeSettingsView().frame(width: 384)).fittingSize
        precondition(settings.width == 384 && settings.height > 100 && settings.height < 410)
        module.availableModuleActions.first?.action()
        precondition(host.title == "管理账户")
        module.activationDidChange(isActive: false)
    }

    @MainActor
    static func expiredWindow() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = Clock()
        let payload = Data(#"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1798758300},"secondary":{"usedPercent":84,"windowDurationMins":10080,"resetsAt":1798765200}}}}"#.utf8)
        let client = AIQuotaClient(http: { _ in throw AIQuotaIssue.network }, codex: try fakeCodex(reply: payload))
        let module = AIQuotaModule(defaults: defaults, vault: MemoryVault(), client: client, clock: clock)
        module.activationDidChange(isActive: true)
        module.panelVisibilityDidChange(isVisible: true)
        let account = AIQuotaAccount(provider: .codex)
        try await module.save(account, key: "")
        try await eventually("Codex windows") { module.status(account).result != nil }
        precondition(module.status(account).result?.summary?.amount == 16 && !module.isStale(account))
        clock.advance(300)
        precondition(module.status(account).loading)
        try await eventually("outdated Codex snapshot") { !module.status(account).loading }
        precondition(module.isStale(account))
        precondition(module.status(account).issue == .expired && module.status(account).updated != clock.now)
        precondition(clock.wake == clock.now.addingTimeInterval(900))
        module.activationDidChange(isActive: false)
    }

    @MainActor
    static func compactSelection() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let clock = Clock(), vault = MemoryVault()
        let offline = AIQuotaClient(http: { _ in throw AIQuotaIssue.network }, codex: try fakeCodex(reply: Data()))
        let module = AIQuotaModule(defaults: defaults, vault: vault, client: offline, clock: clock)
        module.setRefreshSeconds(0)
        let first = AIQuotaAccount(provider: .codex)
        try await module.save(first, key: "")
        do {
            try await module.save(.init(provider: .codex), key: "")
            print("FAIL duplicate Codex connection")
            exit(1)
        } catch AIQuotaIssue.duplicateCodex {}
        for i in 2...6 {
            try await module.save(.init(provider: .custom, name: "服务 \(i)",
                                        address: "https://example.test/\(i)", authentication: .none), key: "")
        }
        do {
            try await module.save(.init(provider: .kimi), key: sampleKey)
            print("FAIL a seventh account was saved")
            exit(1)
        } catch AIQuotaIssue.capacity {}
        module.activationDidChange(isActive: true)
        module.panelVisibilityDidChange(isVisible: true)
        let second = module.accounts[1]
        module.select(first)
        module.setRotation(true)
        clock.advance(9)
        precondition(module.selectedAccount == first)
        clock.advance(1)
        precondition(module.selectedAccount == second)
        module.panelVisibilityDidChange(isVisible: false)
        precondition(clock.wake == nil)
        module.panelVisibilityDidChange(isVisible: true)
        module.select(second)
        precondition(!module.rotates && clock.wake == nil)
        let reopened = AIQuotaModule(defaults: defaults, vault: vault, client: offline, clock: clock)
        precondition(reopened.selectedAccount == second)
        try await reopened.disconnect(second)
        precondition(reopened.selectedAccount == first)
    }

    @MainActor
    final class Host: ModuleHost, CompactNoticeHost {
        var notices: [CompactNotice] = []
        var title = ""
        var editor: AnyView?
        func post(_ notice: CompactNotice) -> (any CompactNoticeTicket)? {
            precondition(notice.isValid)
            notices.append(notice)
            return nil
        }
        func reveal(for duration: Duration) -> Bool { false }
        func presentEditor(title: String, content: AnyView) -> Bool {
            self.title = title
            editor = content
            return true
        }
        func dismissEditor() { editor = nil }
    }

    @MainActor
    static func thresholds() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let service = Service([15, 12, -1, 16, 25, 5])
        let client = AIQuotaClient { try await service.read($0) }
        let clock = Clock(), host = Host(), vault = MemoryVault()
        let account = AIQuotaAccount(provider: .custom, name: "工作", address: "https://example.test",
                                     unit: .percent, threshold: 15)
        var module = AIQuotaModule(defaults: defaults, vault: vault, client: client, clock: clock)
        module.connect(to: host)
        module.activationDidChange(isActive: true)
        try await module.save(account, key: sampleKey)
        try await eventually("low while hidden") { host.notices.count == 1 }
        precondition(host.notices[0].left?.icon == .warning)
        precondition(host.notices[0].accessibilityLabel.contains("工作"))
        module.activationDidChange(isActive: false)
        module = AIQuotaModule(defaults: defaults, vault: vault, client: client, clock: clock)
        module.connect(to: host)
        module.activationDidChange(isActive: true)
        try await eventually("low across restart") { module.status(account).result != nil }
        precondition(host.notices.count == 1)
        for expectedNoticeCount in [1, 2, 2, 3] {
            clock.advance(900)
            try await eventually("alert lifecycle") { !module.status(account).loading }
            precondition(host.notices.count == expectedNoticeCount)
        }
        precondition(host.notices[1].left?.icon == .check && host.notices[2].left?.icon == .warning)
        module.setRefreshSeconds(0)
        precondition(clock.wake == nil)
        try await module.disconnect(account)
    }

    @MainActor
    final class Clock: AIQuotaClock {
        var now = Date(timeIntervalSince1970: 1_798_758_000)
        var wake: Date?
        var callback: (() -> Void)?
        func schedule(at date: Date, _ action: @escaping @MainActor () -> Void) {
            wake = date
            callback = action
        }
        func cancel() { wake = nil; callback = nil }
        func advance(_ seconds: TimeInterval) {
            now.addTimeInterval(seconds)
            if let wake, wake <= now {
                let tick = callback
                cancel()
                tick?()
            }
        }
    }

    @MainActor
    static func visibleOnly() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let service = Service([42, 39, 31])
        let client = AIQuotaClient { try await service.read($0) }
        let clock = Clock()
        let module = AIQuotaModule(defaults: defaults, vault: MemoryVault(), client: client, clock: clock)
        module.activationDidChange(isActive: true)
        module.panelVisibilityDidChange(isVisible: true)
        precondition(clock.wake == nil)
        let account = AIQuotaAccount(provider: .custom, address: "https://example.test")
        try await module.save(account, key: sampleKey)
        try await eventually("initial visible query") { module.status(account).result != nil }
        precondition(module.status(account).updated == clock.now)
        clock.advance(899)
        precondition(!module.status(account).loading && clock.wake != nil)
        clock.advance(1)
        try await eventually("refresh after 15 minutes") { module.status(account).result?.values.first?.amount == 39 }
        module.panelVisibilityDidChange(isVisible: false)
        precondition(clock.wake == nil)
        clock.advance(900)
        precondition(!module.status(account).loading)
        module.panelVisibilityDidChange(isVisible: true)
        try await eventually("resume from sleep") { module.status(account).result?.values.first?.amount == 31 }
        module.activationDidChange(isActive: false)
        precondition(clock.wake == nil)
    }

    @MainActor
    static func fastRefresh() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let key = "modules.options.dev.notchbase.ai-quota"
        let legacy = Data(#"{"accounts":[],"refreshMinutes":5,"rotates":false,"levels":[]}"#.utf8)
        defaults.set(legacy, forKey: key)
        let clock = Clock()
        let client = AIQuotaClient { _ in (429, Data()) }
        let model = AIQuotaModule(defaults: defaults, vault: MemoryVault(), client: client, clock: clock)
        precondition(model.refreshSeconds == 300)
        precondition(model.indicatorWidth == .automatic)
        model.indicatorWidth = .compact
        for interval in [0, 30, 60, 120, 180, 300, 600, 900, 1800, 3600, 15] {
            model.setRefreshSeconds(interval)
            let restored = AIQuotaModule(defaults: defaults)
            precondition(restored.refreshSeconds == interval && restored.indicatorWidth == .compact)
        }
        model.setRefreshSeconds(-1)
        precondition(model.refreshSeconds == 15)
        let account = AIQuotaAccount(provider: .custom, address: "https://example.test", authentication: .none)
        try await model.save(account, key: "")
        model.activationDidChange(isActive: true)
        model.panelVisibilityDidChange(isVisible: true)
        try await eventually("rate limit") { model.status(account).issue == .rateLimited }
        precondition(clock.wake == clock.now.addingTimeInterval(300))
        model.activationDidChange(isActive: false)
        let success = AIQuotaClient { _ in (200, Data(#"{"data":{"remaining":22}}"#.utf8)) }
        let restored = AIQuotaModule(defaults: defaults, vault: MemoryVault(), client: success, clock: clock)
        restored.activationDidChange(isActive: true)
        restored.panelVisibilityDidChange(isVisible: true)
        try await eventually("quick initial") { restored.status(account).updated == clock.now }
        precondition(clock.wake == clock.now.addingTimeInterval(15))
        clock.advance(14)
        precondition(!restored.status(account).loading)
        clock.advance(1)
        try await eventually("15 second refresh") { restored.status(account).updated == clock.now }
        restored.setRefreshSeconds(30)
        precondition(clock.wake == clock.now.addingTimeInterval(30))
        restored.panelVisibilityDidChange(isVisible: false)
        precondition(clock.wake == nil)
        restored.activationDidChange(isActive: false)
    }

    @MainActor
    static func eventually(_ expectation: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            if ContinuousClock.now >= deadline {
                print("FAIL", expectation)
                exit(1)
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    actor Service {
        var responses: [Int]
        init(_ responses: [Int]) { self.responses = responses }
        func read(_ request: URLRequest) throws -> (Int, Data) {
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + sampleKey)
            guard !responses.isEmpty else {
                print("FAIL unexpected query")
                exit(1)
            }
            let value = responses.removeFirst()
            if value < 0 { throw URLError(.notConnectedToInternet) }
            return (200, Data("{\"data\":{\"remaining\":\(value)}}".utf8))
        }
    }

    @MainActor
    static func manualQueries() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let vault = MemoryVault(), service = Service([40, -1, 0])
        let client = AIQuotaClient { try await service.read($0) }
        let module = AIQuotaModule(defaults: defaults, vault: vault, client: client)
        module.setRefreshSeconds(0)
        module.activationDidChange(isActive: true)
        module.panelVisibilityDidChange(isVisible: true)
        let account = AIQuotaAccount(provider: .custom, name: "个人", address: "https://example.test")
        try await module.save(account, key: sampleKey)
        precondition(!module.status(account).loading && module.status(account).result == nil)
        module.refresh(account)
        module.refresh(account)
        try await eventually("manual refresh") { module.status(account).result != nil }
        let success = module.status(account)
        precondition(success.result?.values.first?.amount == 40 && success.updated != nil)
        module.refresh(account)
        try await eventually("offline result") { module.status(account).issue == .network }
        let offline = module.status(account)
        precondition(offline.updated == success.updated && offline.result == success.result)
        module.refresh(account)
        try await eventually("zero after recovery") { module.status(account).result?.values.first?.amount == 0 }
        precondition(module.status(account).issue == nil)
        module.activationDidChange(isActive: false)
        precondition(module.status(account).result == nil)
        let fresh = AIQuotaModule(defaults: defaults, vault: vault, client: client)
        precondition(fresh.refreshSeconds == 0 && fresh.status(account).result == nil)
    }

    actor MemoryVault: AIQuotaVault {
        var entries: [UUID: Data] = [:]
        func get(_ id: UUID) -> Data? { entries[id] }
        func put(_ id: UUID, data: Data) { entries[id] = data }
        func remove(_ id: UUID) { entries[id] = nil }
    }

    @MainActor
    static func privateAccounts() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let vault = MemoryVault()
        let module = AIQuotaModule(defaults: defaults, vault: vault)
        var account = AIQuotaAccount(provider: .custom, name: "工作", address: "https://example.test/usage")
        try await module.save(account, key: sampleKey)
        let persistent = defaults.persistentDomain(forName: name)!
        let stored = try PropertyListSerialization.data(fromPropertyList: persistent, format: .binary, options: 0)
        precondition(stored.range(of: Data(sampleKey.utf8)) == nil)
        let other = AIQuotaModule(defaults: defaults, vault: vault)
        precondition(other.accounts == [account] && other.selectedAccount == account)
        var pasted = account
        pasted.path = sampleKey
        do {
            try await other.save(pasted, key: "")
            preconditionFailure("the existing key would be copied to a public field")
        } catch AIQuotaIssue.privateKey {}
        precondition(other.accounts == [account])
        precondition(other.availableModuleActions.map(\.title) == ["管理账户", "刷新额度"])
        let narrow = NSHostingView(rootView: other.makeExpandedView().frame(width: 300)).fittingSize
        precondition(narrow.width == 300 && narrow.height >= 70)
        account.address = "https://new.example.test/usage"
        do {
            try await other.save(account, key: "")
            print("FAIL credential reused after a destination change")
            exit(1)
        } catch AIQuotaIssue.invalidKey {}
        try await other.save(account, key: "synthetic-replacement")
        let changed = await vault.get(account.id)
        precondition(changed != nil)
        try await other.disconnect(account)
        let cleared = await vault.get(account.id)
        precondition(cleared == nil && other.accounts.isEmpty)
        precondition(AIQuotaModule(defaults: defaults, vault: vault).accounts.isEmpty)
    }

    @MainActor
    static func newModule() async throws {
        let name = "notchbase.ai-quota.checks." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let module = AIQuotaModule(defaults: defaults, enabledByDefault: false)
        precondition(module.id == "dev.notchbase.ai-quota" && module.title == "AI 额度")
        precondition(!module.isEnabledByDefault && module.accounts.isEmpty)
        precondition(ModuleCapability.provided(by: module) == [.actions, .compactNotices, .moduleLayout])
        module.activationDidChange(isActive: true)
        module.panelVisibilityDidChange(isVisible: true)
        _ = module.makeExpandedView()
        _ = module.makeSettingsView()
        precondition(module.makeCompactTrailingView() != nil)
        precondition(module.availableModuleActions.first?.title == "添加账户")
        precondition(module.refreshSeconds == 900 && module.selectedAccount == nil)
        module.activationDidChange(isActive: false)
        precondition(defaults.persistentDomain(forName: name)?.isEmpty ?? true)
        let stored = Data(#"{"accounts":[],"refreshMinutes":-1,"rotates":false,"levels":[]}"#.utf8)
        defaults.set(stored, forKey: "modules.options.dev.notchbase.ai-quota")
        let restored = AIQuotaModule(defaults: defaults)
        precondition(restored.refreshSeconds == 900)
    }

    final class OfflineGateway: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let url = request.url!
            precondition(url.host == "example.test" && request.httpMethod == "GET")
            precondition(request.value(forHTTPHeaderField: "Cookie") == nil)
            let code = Int(url.lastPathComponent)!
            if code == 408 {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
            if code == 302 {
                var outbound = request
                outbound.url = URL(string: "https://rejected.test")
                client?.urlProtocol(self, wasRedirectedTo: outbound, redirectResponse: response)
                // 接收方拒绝跳转后，URL 加载系统将原响应交还调用者。
            }
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let body = code == 200 ? Data(repeating: 32, count: 262_145) : Data(sampleKey.utf8)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    static func privateTransport() async throws {
        let client = AIQuotaClient { try await AIQuotaHTTP.send($0, protocols: [OfflineGateway.self]) }
        let errors: [Int: AIQuotaIssue] = [
            401: .authentication, 403: .authentication, 402: .insufficient, 429: .rateLimited,
            302: .redirect, 408: .timeout, 500: .network, 200: .oversized
        ]
        for (code, expected) in errors {
            let account = AIQuotaAccount(provider: .custom, address: "https://example.test/\(code)")
            do { _ = try await client.read(account, key: sampleKey) }
            catch let issue as AIQuotaIssue where issue == expected { continue }
            print("FAIL unsafe or ambiguous service response", code)
            exit(1)
        }
    }

    static func safeRequests() async throws {
        let neverSend = AIQuotaClient { _ in
            print("FAIL unsafe query reached the transport")
            exit(1)
        }
        for address in ["http://example.test", "https://u:p@example.test", "https://example.test/?secret",
                        "https://example.test/#token", "https:///balance", "https://bad host", "https://host:65537"] {
            let account = AIQuotaAccount(provider: .custom, address: address)
            do { _ = try await neverSend.read(account, key: sampleKey) }
            catch AIQuotaIssue.invalidAddress { continue }
            print("FAIL invalid URL accepted")
            exit(1)
        }
        for path in ["", "0..field", "data[1].value", "function()"] {
            let account = AIQuotaAccount(provider: .custom, address: "https://example.test", path: path)
            do { _ = try await neverSend.read(account, key: sampleKey) }
            catch AIQuotaIssue.invalidPath { continue }
            print("FAIL invalid path accepted")
            exit(1)
        }
        for key in ["", "fake\nheader", "secret key"] {
            do { _ = try await neverSend.read(.init(provider: .kimi), key: key) }
            catch AIQuotaIssue.invalidKey { continue }
            print("FAIL invalid credential accepted")
            exit(1)
        }
    }

    static func contracts() async throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: "Tests/Contracts/ai-quota.json"))
        let raw = try JSONSerialization.jsonObject(with: data) as! [String: [[String: Any]]]
        for item in raw["cases"]! {
            let providerName = item["provider"] as! String
            let provider = AIQuotaProvider(rawValue: providerName)!
            let body = try JSONSerialization.data(withJSONObject: item["body"]!)
            var client = AIQuotaClient { request in
                precondition(provider != .codex)
                if provider == .kimi {
                    precondition(request.url?.absoluteString == "https://api.kimi.com/coding/v1/usages")
                    precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + sampleKey)
                    precondition(request.value(forHTTPHeaderField: "Accept") == "application/json")
                }
                return (200, body)
            }
            var account = AIQuotaAccount(provider: provider)
            if provider == .codex { client.codex = try fakeCodex(reply: body) }
            if provider == .custom {
                account.address = "https://example.test/balance"
                account.unit = AIQuotaUnit(rawValue: item["unit"] as! String)!
                account.path = item["path"] as! String
            }
            let result = try? await client.read(account, key: provider == .codex ? "" : sampleKey)
            let actual = result?.values ?? []
            let expected = item["expected"] as! [[String: Any]]
            let matched = actual.count == expected.count && zip(actual, expected).allSatisfy { value, spec in
                value.unit.rawValue == spec["unit"] as? String &&
                value.amount == Decimal(string: spec["value"] as! String) &&
                value.minutes == spec["minutes"] as? Int &&
                value.reset.map { Int($0.timeIntervalSince1970) } == spec["resetUnix"] as? Int
            }
            if !matched {
                print("FAIL AI quota contract", item["id"]!)
                exit(1)
            }
        }
    }

    static func interruptedCodex() async throws {
        var codex = try fakeCodex(reply: Data())
        codex.timeout = .milliseconds(200)
        do {
            _ = try await codex.read()
            print("FAIL Codex kept waiting for a reply")
            exit(1)
        } catch AIQuotaIssue.timeout {}
        let request = Task { try await codex.read() }
        request.cancel()
        do {
            _ = try await request.value
            print("FAIL Codex still published a cancelled reply")
            exit(1)
        } catch is CancellationError {}
    }

    static func fakeCodex(reply: Data) throws -> AIQuotaCodex {
        let url = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
            .appendingPathComponent("fake-" + UUID().uuidString)
        let script = #"""
        #!/bin/bash
        set -eu
        test "$#" == 1 && test "$1" == app-server || exit 1
        read -r line && [[ "$line" == *'"initialize"'* ]] || exit 2
        echo '{"method":"event","params":{}}'
        echo '{"id":1,"result":{}}'
        read -r line && [[ "$line" == *'"initialized"'* ]] || exit 3
        read -r line && [[ "$line" == *'"account/rateLimits/read"'* ]] || exit 4
        echo '{"id":9,"error":{"message":"synthetic-ignored"}}'
        \#(reply.isEmpty ? "read -r wait" : "echo '" + String(decoding: reply, as: UTF8.self).replacingOccurrences(of: "'", with: "'\\''") + "'")
        """#
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return AIQuotaCodex(executable: url)
    }

    static func customService() async throws {
        let gateway = "https://example.test/balance"
        var account = AIQuotaAccount(provider: .custom, address: gateway, authentication: .apiKey,
                                     path: "data.items.0.remaining", unit: .tokens)
        let client = AIQuotaClient { request in
            precondition(request.httpMethod == "GET" && request.url?.absoluteString == gateway)
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            precondition(request.value(forHTTPHeaderField: "X-API-Key") == sampleKey)
            return (200, Data(#"{"data":{"items":[{"remaining":"18400"}]}}"#.utf8))
        }
        let result = try await client.read(account, key: sampleKey)
        precondition(result.values == [.init(amount: 18400, unit: .tokens)])
        precondition(result.values[0].text == "18,400 Token")
        account.authentication = .none
        account.unit = .percent
        let publicClient = AIQuotaClient { request in
            precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            precondition(request.value(forHTTPHeaderField: "X-API-Key") == nil)
            return (200, Data(#"{"data":{"items":[{"remaining":61.4}]}}"#.utf8))
        }
        let percent = try await publicClient.read(account, key: "")
        precondition(percent.values == [.init(amount: Decimal(string: "61.4")!, unit: .percent)])
        account.path = "data.missing"
        do {
            _ = try await publicClient.read(account, key: "")
            print("FAIL missing custom field")
            exit(1)
        } catch AIQuotaIssue.invalidResult {}
    }

    static func missingBalance() async throws {
        func read(_ body: String) async throws -> AIQuotaResult {
            let client = AIQuotaClient { _ in (200, Data(body.utf8)) }
            return try await client.read(.init(provider: .deepseek), key: sampleKey)
        }
        let zero = try await read(#"{"is_available":false,"balance_infos":[{"currency":"CNY","total_balance":"0.00"}]}"#)
        precondition(zero.isAvailable == false && zero.values == [.init(amount: 0, unit: .CNY)])
        for invalid in [
            #"{"is_available":false,"balance_infos":[]}"#,
            #"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"32 or 34"}]}"#,
            #"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":true}]}"#,
            #"{"is_available":true,"balance_infos":[{"currency":"EUR","total_balance":"1"}]}"#
        ] {
            do {
                _ = try await read(invalid)
                print("FAIL missing balance was presented as an amount")
                exit(1)
            } catch AIQuotaIssue.unavailable {}
        }
    }

    static func deepSeek() async throws {
        let client = AIQuotaClient { request in
            precondition(request.httpMethod == "GET")
            precondition(request.url?.absoluteString == "https://api.deepseek.com/user/balance")
            precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + sampleKey)
            return (200, Data(#"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"110.00"},{"currency":"USD","total_balance":"0.0004"}]}"#.utf8))
        }
        let result = try await client.read(.init(provider: .deepseek), key: sampleKey)
        precondition(result.isAvailable == true)
        precondition(result.values == [.init(amount: 110, unit: .CNY), .init(amount: Decimal(string: "0.0004")!, unit: .USD)])
    }
}
