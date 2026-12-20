import AppKit
import CoreServices
import SwiftUI

enum MusicPlayer: String, Codable, CaseIterable, Sendable {
    case music, spotify

    var title: String { self == .music ? "音乐" : "Spotify" }
    var bundleID: String { self == .music ? "com.apple.Music" : "com.spotify.client" }
    var suite: AEEventClass { fourCC(self == .music ? "hook" : "SPOT") }
}

enum MusicCommand: String, CaseIterable, Sendable {
    case previous, toggle, next

    var title: String {
        switch self {
        case .previous: "上一首"
        case .toggle: "播放或暂停"
        case .next: "下一首"
        }
    }

    var symbol: String {
        switch self {
        case .previous: "backward.fill"
        case .toggle: "playpause.fill"
        case .next: "forward.fill"
        }
    }

    var eventID: AEEventID {
        switch self {
        case .previous: fourCC("Prev")
        case .toggle: fourCC("PlPs")
        case .next: fourCC("Next")
        }
    }
}

struct MusicPlayback: Equatable, Sendable {
    enum Status: String, Sendable {
        case playing = "正在播放", paused = "已暂停", stopped = "尚无曲目"

        init(code: OSType) throws {
            switch code {
            case fourCC("kPSP"), fourCC("kPSF"), fourCC("kPSR"): self = .playing
            case fourCC("kPSp"): self = .paused
            case fourCC("kPSS"): self = .stopped
            default: throw MusicFailure.unavailable
            }
        }
    }

    let status: Status
    var title: String?
    var artist: String?
}

enum MusicFailure: Error, Equatable {
    case notRunning, denied, needsConsent, timeout, unavailable

    init(code: Int) {
        switch code {
        case Int(procNotFound), Int(connectionInvalid): self = .notRunning
        case Int(errAEEventNotPermitted): self = .denied
        case Int(errAEEventWouldRequireUserConsent): self = .needsConsent
        case Int(errAETimeout): self = .timeout
        default: self = .unavailable
        }
    }

    var message: (String, String) {
        switch self {
        case .notRunning: ("播放器未运行", "请先打开所选播放器，再连接")
        case .denied: ("未获自动化权限", "系统设置 → 隐私与安全性 → 自动化")
        case .needsConsent: ("需要重新授权", "连接时请允许控制所选播放器")
        case .timeout: ("播放器响应超时", "请先确认播放状态，再重新连接")
        case .unavailable: ("播放器暂时不可用", "请检查所选播放器后重试")
        }
    }
}

protocol MusicSession: Sendable {
    func authorize() async throws
    func read(includingTrack: Bool) async throws -> MusicPlayback
    func send(_ command: MusicCommand) async throws
}

/// 两个播放器的本地脚本字典使用四字节事件标识。只接受代码中固定的标识。
private func fourCC(_ value: String) -> OSType {
    precondition(value.utf8.count == 4)
    return value.utf8.reduce(0) { ($0 << 8) | OSType($1) }
}

/// 纯内存属性描述，不包含进程地址。曲名与艺人均限定在当前曲目。
enum MusicField: String {
    case state = "pPlS", title = "pnam", artist = "pArt"

    func descriptor() throws -> NSAppleEventDescriptor {
        let root = NSAppleEventDescriptor.null()
        let container = self == .state ? root : try property("pTrk", of: root)
        return try property(rawValue, of: container)
    }

    private func property(_ name: String, of container: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(.init(typeCode: typeProperty), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(.init(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(.init(typeCode: fourCC(name)), forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        guard let object = record.coerce(toDescriptorType: typeObjectSpecifier) else { throw MusicFailure.unavailable }
        return object
    }
}

/// 每次连接绑定一个运行中的应用实例。授权可能等待用户很久，单独使用串行队列，
/// 不阻塞主线程或 Swift 协作线程池。切换播放器后，旧请求不能向新实例发送命令。
private actor LocalMusicSession: MusicSession {
    private typealias Descriptor = NSAppleEventDescriptor
    private let queue = DispatchSerialQueue(label: "NotchBase.music")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let player: MusicPlayer
    private var application: NSRunningApplication?
    private var pid: pid_t = -1

    init(player: MusicPlayer) { self.player = player }

    func authorize() throws {
        try Task.checkCancellation()
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID)
            .first(where: { !$0.isTerminated && $0.processIdentifier > 0 }) else { throw MusicFailure.notRunning }
        application = app
        pid = app.processIdentifier
        let target = try address()
        guard let descriptor = target.aeDesc else { throw MusicFailure.unavailable }
        let result = withExtendedLifetime(target) {
            AEDeterminePermissionToAutomateTarget(descriptor, typeWildCard, typeWildCard, true)
        }
        guard result == noErr else { throw MusicFailure(code: Int(result)) }
        _ = try address()
    }

    private func address() throws -> Descriptor {
        try Task.checkCancellation()
        guard pid > 0, let application, !application.isTerminated,
              let current = NSRunningApplication(processIdentifier: pid),
              current.isEqual(application), current.bundleIdentifier == player.bundleID
        else { throw MusicFailure.notRunning }
        return Descriptor(processIdentifier: pid)
    }

    /// 只用 PID 寻址，避免隐式启动应用。连接之后的每次访问都禁止系统再次弹出授权框。
    private func request(_ suite: AEEventClass, _ id: AEEventID, property: MusicField? = nil) throws -> Descriptor? {
        let event = Descriptor(eventClass: suite, eventID: id, targetDescriptor: try address(),
                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        if let property { event.setParam(try property.descriptor(), forKeyword: keyDirectObject) }
        let reply: Descriptor
        do {
            reply = try event.sendEvent(options: [.waitForReply, .neverInteract,
                                                   .init(rawValue: UInt(kAEDoNotPromptForUserConsent))],
                                        timeout: 1.5)
        } catch {
            let code = (error as NSError).code
            if property != nil && code == errAENoSuchObject { return nil }
            throw MusicFailure(code: code)
        }
        if let status = reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value, status != noErr {
            if property != nil && status == errAENoSuchObject { return nil }
            throw MusicFailure(code: Int(status))
        }
        return reply.paramDescriptor(forKeyword: keyDirectObject)
    }

    func send(_ command: MusicCommand) throws {
        _ = try request(player.suite, command.eventID)
    }

    private func text(_ field: MusicField) throws -> String? {
        guard let result = try request(kAECoreSuite, kAEGetData, property: field),
              result.descriptorType != typeNull,
              !(result.descriptorType == typeType && result.typeCodeValue == fourCC("msng")),
              let value = result.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return String(value.prefix(240))
    }

    func read(includingTrack: Bool) throws -> MusicPlayback {
        guard let state = try request(kAECoreSuite, kAEGetData, property: .state) else {
            throw MusicFailure.unavailable
        }
        let code = state.descriptorType == typeType ? state.typeCodeValue : state.enumCodeValue
        let status = try MusicPlayback.Status(code: code)
        var result = MusicPlayback(status: status)
        if includingTrack && status != .stopped {
            result.title = try text(.title)
            if result.title != nil { result.artist = try text(.artist) }
        }
        return result
    }
}

/// 偏好只包含播放器选择和显示选项。连接、授权结果和曲目信息都不持久化。
@MainActor
final class MusicModule: ConfigurableModule, HostedModule, ModuleActionProviding, ObservableObject {
    let id = "music"
    let title = "音乐控制"
    let icon = "music.note"
    let summary = "按需连接正在运行的音乐或 Spotify，查看曲目和切歌"
    let isEnabledByDefault = false

    struct Options: Codable, Equatable {
        var player = MusicPlayer.music
        var showsTrack = true
    }

    enum State: Equatable {
        case disconnected, connecting, connected(MusicPlayback?), failed(MusicFailure)
    }

    private let store: ModuleSettingsStore<Options>
    private let makeSession: (MusicPlayer) -> any MusicSession
    private weak var host: (any ModuleHost)?
    private var active = false
    private var visible = false
    private var session: (any MusicSession)?
    private var operation: Task<Void, Never>?
    private var polling: Task<Void, Never>?

    @Published private(set) var state = State.disconnected
    @Published private(set) var sending = false
    @Published var options: Options {
        didSet {
            guard options != oldValue else { return }
            store.save(options)
            if options.player != oldValue.player {
                disconnect()
            } else if connected {
                state = .connected(nil)
                updatePolling()
            }
        }
    }

    init(defaults: UserDefaults = .standard,
         makeSession: @escaping (MusicPlayer) -> any MusicSession = { LocalMusicSession(player: $0) }) {
        let store = ModuleSettingsStore(id, initial: Options(), defaults: defaults)
        self.store = store
        self.makeSession = makeSession
        options = store.load()
    }

    deinit {
        polling?.cancel()
        operation?.cancel()
    }

    func connect(to host: any ModuleHost) { self.host = host }
    func makeExpandedView() -> AnyView { AnyView(MusicCard(model: self)) }
    func makeSettingsView() -> AnyView { AnyView(MusicSettings(model: self)) }
    func restoreDefaults() { disconnect(); options = store.initial }

    func activationDidChange(isActive: Bool) {
        active = isActive
        if !active {
            visible = false
            disconnect()
        }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        guard visible != (isVisible && active) else { return }
        visible = isVisible && active
        if !visible && connected { state = .connected(nil) }
        updatePolling()
    }

    var connected: Bool { session != nil }

    func requestConnection() {
        guard active, !connected, state != .connecting else { return }
        let target = makeSession(options.player)
        state = .connecting
        operation = Task { [weak self] in
            do {
                try Task.checkCancellation()
                try await target.authorize()
                guard !Task.isCancelled, let self else { return }
                session = target
                state = .connected(nil)
                updatePolling()
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    func disconnect() {
        operation?.cancel()
        operation = nil
        polling?.cancel()
        polling = nil
        session = nil
        sending = false
        state = .disconnected
    }

    private func fail(_ error: Error) {
        disconnect()
        state = .failed(error as? MusicFailure ?? .unavailable)
        if !visible { host?.reveal(for: .seconds(4)) }
    }

    /// 发送前取消旧的状态读取。超时后无法判断操作是否已生效，不自动重发。
    func perform(_ command: MusicCommand) {
        guard active, let session, !sending else { return }
        polling?.cancel()
        sending = true
        operation = Task { [weak self] in
            do {
                try Task.checkCancellation()
                try await session.send(command)
                guard !Task.isCancelled, let self else { return }
                sending = false
                updatePolling()
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    private func updatePolling() {
        polling?.cancel()
        polling = nil
        guard visible, let session, !sending else { return }
        polling = Task { [weak self, includingTrack = options.showsTrack] in
            while !Task.isCancelled {
                do {
                    let result = try await session.read(includingTrack: includingTrack)
                    guard !Task.isCancelled, let self else { return }
                    let snapshot = includingTrack ? result : MusicPlayback(status: result.status)
                    if state != .connected(snapshot) { state = .connected(snapshot) }
                } catch {
                    if !Task.isCancelled { self?.fail(error) }
                    return
                }
                try? await Task.sleep(for: .seconds(3), tolerance: .milliseconds(250))
            }
        }
    }

    var moduleActions: [ModuleAction] {
        guard active else { return [] }
        let player = options.player
        let key = "-" + player.rawValue
        if !connected && state != .connecting {
            return [ModuleAction(id: "connect" + key, title: "连接" + player.title, icon: "link") { [weak self] in
                guard let self, active, options.player == player else { return }
                requestConnection()
                host?.reveal(for: .seconds(4))
            }]
        }
        var actions: [ModuleAction] = []
        if connected && !sending {
            actions = MusicCommand.allCases.map { command in
                ModuleAction(id: command.rawValue + key, title: command.title, icon: command.symbol) { [weak self] in
                    guard let self, options.player == player else { return }
                    perform(command)
                }
            }
        }
        let title = connected ? "断开" + player.title : "取消连接"
        actions.append(ModuleAction(id: "disconnect" + key, title: title, icon: "xmark.circle") { [weak self] in
            guard let self, options.player == player else { return }
            disconnect()
        })
        return actions
    }
}

private struct MusicCard: View {
    @ObservedObject var model: MusicModule

    private var color: Color { model.options.player == .music ? .pink : .mint }
    private var playback: MusicPlayback? {
        if case let .connected(value) = model.state { return value }
        return nil
    }

    private var connectionHint: String {
        switch model.state {
        case .connecting: "等待连接，如有提示请允许自动化"
        case .failed(let failure): failure.message.0 + " · " + failure.message.1
        default: "请先打开播放器，首次连接可能需要允许自动化"
        }
    }

    var body: some View {
        Group {
            if model.connected {
                HStack(spacing: 9) {
                    Image(systemName: playback?.status == .playing ? "waveform" : "music.note")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(color)
                        .frame(width: 32, height: 32)
                        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: playback?.title ?? playback?.status.rawValue ?? "读取播放状态…")
                            .font(.system(size: 13, weight: .semibold))
                        Text(verbatim: [model.options.player.title, playback?.artist].compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).privacySensitive()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(playback?.title != nil ? playback?.status.rawValue ?? "" : "")
                    controls
                    IconButton(systemName: "xmark", accessibilityLabel: "断开" + model.options.player.title, action: model.disconnect)
                }
                .frame(minHeight: 38)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        HStack(spacing: 1) {
                            ForEach(MusicPlayer.allCases, id: \.self) { player in
                                let selected = model.options.player == player
                                Button { model.options.player = player } label: {
                                    Text(player.title).font(.system(size: 12, weight: .medium))
                                        .frame(width: 66, height: 25)
                                        .foregroundStyle(selected ? .white : .white.opacity(0.7))
                                        .background(.white.opacity(selected ? 0.15 : 0), in: Capsule())
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(IslandPressStyle())
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .padding(2).background(.white.opacity(0.055), in: Capsule())
                        .disabled(model.state == .connecting)
                        Spacer()
                        if model.state == .connecting {
                            NotchButton(title: "取消", action: model.disconnect)
                        } else if case .failed = model.state {
                            NotchButton(title: "重试", action: model.requestConnection)
                        } else {
                            NotchButton(title: "连接", action: model.requestConnection)
                        }
                    }
                    Text(connectionHint).font(.system(size: 11)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .animateChange(.feedback, for: model.options.player)
        .animateChange(.feedback, for: model.state)
    }

    private var controls: some View {
        HStack(spacing: 6) {
            ForEach(MusicCommand.allCases, id: \.self) { command in
                let playing = playback?.status == .playing
                let toggle = command == .toggle
                let symbol = toggle ? (playing ? "pause.fill" : "play.fill") : command.symbol
                let label = toggle ? (playing ? "暂停" : "播放") : command.title
                IconButton(systemName: symbol, accessibilityLabel: label, active: toggle) {
                    model.perform(command)
                }
            }
        }
        .disabled(model.sending || playback == nil)
    }
}

private struct MusicSettings: View {
    @ObservedObject var model: MusicModule

    var body: some View {
        PreferenceGroup("播放器") {
            PreferenceRow {
                Text("使用")
                Spacer()
                Picker("播放器", selection: $model.options.player) {
                    ForEach(MusicPlayer.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 162)
            }
            Divider()
            PreferenceRow {
                PreferenceToggle("读取并显示曲名与艺人", isOn: $model.options.showsTrack)
            }
            if model.connected || model.state == .connecting {
                Divider()
                PreferenceRow {
                    Text(model.connected ? "已连接" : "正在连接…")
                    Spacer()
                    Button(model.connected ? "断开连接" : "取消连接", action: model.disconnect)
                }
            }
        }
        Text("连接后仅在卡片可见时读取播放信息。切换播放器、停用或退出后需重新连接。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
