import SwiftUI

private final class TestDefaults: UserDefaults {
    private(set) var values: [String: Data] = [:]
    override func data(forKey key: String) -> Data? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value as? Data }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

/// 只用内存中的假播放器。故意不响应任务取消，模拟授权框、读取或控制的迟到回复。
@MainActor
private final class TestPlayer: MusicSession {
    var authorizations = 0
    var reads: [Bool] = []
    var commands: [MusicCommand] = []
    var playback = MusicPlayback(status: .playing, title: "测试曲目", artist: "测试艺人")
    var failure: MusicFailure?
    var suspendNext = false
    var pending: CheckedContinuation<Void, Never>?

    private func reply() async throws {
        if suspendNext {
            suspendNext = false
            await withCheckedContinuation { pending = $0 }
        }
        if let failure { throw failure }
    }

    func finish() {
        guard let pending else { fatalError("没有等待中的请求") }
        self.pending = nil
        pending.resume()
    }

    func authorize() async throws {
        authorizations += 1
        try await reply()
    }

    func read(includingTrack: Bool) async throws -> MusicPlayback {
        reads.append(includingTrack)
        try await reply()
        // 故意不遵循隐藏偏好，验证界面层也不会缓存提供方错误返回的私人标题。
        return playback
    }

    func send(_ command: MusicCommand) async throws {
        commands.append(command)
        try await reply()
    }
}

@MainActor
private final class TestHost: ModuleHost {
    var reveals = 0
    func reveal(for duration: Duration) -> Bool { reveals += 1; return true }
    func presentEditor(title: String, content: AnyView) -> Bool { fatalError("不应打开编辑器") }
    func dismissEditor() { fatalError("不应使用编辑器") }
}

@main
@MainActor
struct MusicChecks {
    private static func wait(until ready: () -> Bool, line: UInt = #line) async {
        let limit = ContinuousClock.now + .seconds(3)
        while !ready() {
            precondition(ContinuousClock.now < limit, "等待超时，行号 \(line)")
            await Task.yield()
        }
    }

    static func main() async throws {
        let defaults = TestDefaults()
        let music = TestPlayer()
        let spotify = TestPlayer()
        let host = TestHost()
        var requests = [MusicPlayer]()
        let model = MusicModule(defaults: defaults) { player in
            requests.append(player)
            return player == .music ? music : spotify
        }
        model.connect(to: host)
        precondition(model.id == "music" && !model.isEnabledByDefault)
        _ = model.makeSettingsView()
        _ = model.makeExpandedView()
        model.requestConnection()
        model.perform(.next)
        precondition(model.moduleActions.isEmpty && requests.isEmpty && defaults.values.isEmpty)

        model.activationDidChange(isActive: true)
        model.panelVisibilityDidChange(isVisible: true)
        precondition(model.moduleActions.map(\.id) == ["connect-music"])
        let oldLink = model.moduleActions[0]
        model.options.player = .spotify
        oldLink.action()
        precondition(requests.isEmpty && model.state == .disconnected && host.reveals == 0)
        model.restoreDefaults()
        precondition(defaults.values.isEmpty)

        for failure in [MusicFailure.notRunning, .denied, .unavailable] {
            music.failure = failure
            model.requestConnection()
            await wait { model.state == .failed(failure) }
            precondition(music.reads.isEmpty && !model.connected)
        }
        music.failure = nil
        model.moduleActions[0].action()
        model.requestConnection()
        await wait { model.state == .connected(music.playback) }
        precondition(host.reveals == 1 && music.authorizations == 4 && requests == Array(repeating: .music, count: 4))
        precondition(model.moduleActions.map(\.id) == ["previous-music", "toggle-music", "next-music", "disconnect-music"])
        precondition(music.reads == [true] && defaults.values.isEmpty)
        model.panelVisibilityDidChange(isVisible: true)
        await Task.yield()
        precondition(music.reads == [true])
        let oldSkip = model.moduleActions[2]
        music.playback = .init(status: .paused, title: "第二首")
        model.moduleActions[1].action()
        model.perform(.toggle)
        await wait { model.state == .connected(music.playback) }
        precondition(music.commands == [.toggle] && music.reads == [true, true])

        model.options.showsTrack = false
        await wait { model.state == .connected(.init(status: .paused)) }
        precondition(music.reads.last == false)
        precondition(defaults.values.count == 1 && defaults.values["modules.options.music"] != nil)
        let data = defaults.values["modules.options.music"]!
        let settings = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(Set(settings.keys) == ["player", "showsTrack"])
        music.playback = .init(status: .stopped)
        model.perform(.previous)
        await wait { model.state == .connected(.init(status: .stopped)) }
        precondition(music.commands == [.toggle, .previous])

        // 隐藏时取消读取并释放曲目信息。快捷操作只发送命令，不能顺带读取或重新申请权限。
        music.suspendNext = true
        model.options.showsTrack = true
        await wait { music.pending != nil }
        model.panelVisibilityDidChange(isVisible: false)
        music.finish()
        let prior = music.reads
        oldSkip.action()
        await wait { !model.sending }
        precondition(music.commands == [.toggle, .previous, .next] && music.reads == prior)
        precondition(model.state == .connected(nil) && music.authorizations == 4)
        model.panelVisibilityDidChange(isVisible: true)
        await wait { model.state == .connected(music.playback) }
        precondition(music.reads.count == prior.count + 1)
        music.failure = .needsConsent
        model.perform(.next)
        await wait { model.state == .failed(.needsConsent) }
        precondition(!model.connected && music.authorizations == 4 && defaults.values.isEmpty)

        // 迟到的授权结果不能覆盖新播放器。选择播放器、加载偏好都不能触发自动化。
        music.failure = nil
        music.suspendNext = true
        model.requestConnection()
        await wait { music.pending != nil }
        model.options.player = .spotify
        precondition(!model.connected && model.state == .disconnected && spotify.authorizations == 0)
        let restored = MusicModule(defaults: defaults) { _ in fatalError("不应自动重连") }
        restored.activationDidChange(isActive: true)
        restored.panelVisibilityDidChange(isVisible: true)
        precondition(restored.options == model.options && restored.state == .disconnected)
        model.requestConnection()
        await wait { model.state == .connected(spotify.playback) }
        music.finish()
        oldSkip.action()
        precondition(spotify.commands.isEmpty && !model.sending)
        spotify.failure = .timeout
        model.perform(.next)
        await wait { model.state == .failed(.timeout) }
        precondition(spotify.commands == [.next] && spotify.authorizations == 1 && !model.connected)

        spotify.failure = nil
        model.panelVisibilityDidChange(isVisible: false)
        model.requestConnection()
        await wait { model.connected }
        precondition(spotify.reads == [true])
        model.moduleActions.last!.action()
        precondition(!model.connected && model.state == .disconnected)
        model.requestConnection()
        await wait { model.connected }
        spotify.suspendNext = true
        model.perform(.previous)
        await wait { spotify.pending != nil }
        model.activationDidChange(isActive: false)
        spotify.finish()
        await Task.yield()
        precondition(!model.connected && !model.sending && model.moduleActions.isEmpty)
        precondition(model.state == .disconnected && spotify.reads == [true])
        model.activationDidChange(isActive: true)
        model.panelVisibilityDidChange(isVisible: true)
        model.requestConnection()
        await wait { model.state == .connected(spotify.playback) }
        model.restoreDefaults()
        precondition(defaults.values.isEmpty && !model.connected && model.options == .init())

        // 只检查无目标、无事件的属性记录。验证嵌套编码，无需查询本机播放器或权限。
        let state = try MusicField.state.descriptor()
        let title = try MusicField.title.descriptor()
        let artist = try MusicField.artist.descriptor()
        for record in [state, title, artist] {
            precondition(record.descriptorType == typeObjectSpecifier)
            precondition(record.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == typeProperty)
            precondition(record.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == OSType(formPropertyID))
        }
        precondition(state.forKeyword(AEKeyword(keyAEContainer))?.descriptorType == typeNull)
        let codesOfFields = [state, title, artist].compactMap { $0.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue }
        precondition(codesOfFields == [0x70506c53, 0x706e616d, 0x70417274]) // pPlS / pnam / pArt
        for record in [title, artist] {
            let track = record.forKeyword(AEKeyword(keyAEContainer))
            precondition(track?.descriptorType == typeObjectSpecifier)
            precondition(track?.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == 0x7054726b) // pTrk
        }
        precondition(MusicFailure(code: -600) == .notRunning && MusicFailure(code: -609) == .notRunning)
        precondition(MusicFailure(code: -1743) == .denied && MusicFailure(code: -1744) == .needsConsent)
        precondition(MusicFailure(code: -1712) == .timeout && MusicFailure(code: -1) == .unavailable)
        let codes: [UInt32] = [0x6b505350, 0x6b505370, 0x6b505353] // kPSP / kPSp / kPSS
        let states = try codes.map { try MusicPlayback.Status(code: $0) }
        precondition(states == [.playing, .paused, .stopped])
        precondition((try? MusicPlayback.Status(code: 0)) == nil)
        print("音乐控制检查通过 · 显式授权、双播放器、播放与切歌、隐藏停读、断开、拒绝和超时、迟到回复与独立偏好")
    }
}
