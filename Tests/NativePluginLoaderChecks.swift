import AppKit
import Darwin
import NotchBaseSDK
import SwiftUI

/// 模拟已经同意加载的本地副本。测试宿主只链接 SDK 和生产加载器，示例由作者命令单独编译。
@main @MainActor
enum NativePluginLoaderChecks {
    private static func unpack(_ name: String, in folder: URL) throws -> URL {
        let package = folder.appendingPathComponent(name + ".notchplugin")
        let snapshot = try PluginPackage.read(package)
        let file = folder.appendingPathComponent(snapshot.info.sha256 + ".dylib")
        try snapshot.binary.write(to: file)
        return file
    }

    private static func alreadyLoaded(_ url: URL) -> Bool {
        guard let handle = dlopen(url.path, RTLD_NOLOAD | RTLD_NOW | RTLD_LOCAL) else { return false }
        dlclose(handle)
        return true
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let counter = try unpack("Counter", in: root)
        let sample = try unpack("字符统计", in: root)
        try NativePluginLoader.verify(at: counter)
        precondition(!alreadyLoaded(counter))
        let file = root.appendingPathComponent("tampered.dylib")
        var data = try Data(contentsOf: counter)
        data[4096] ^= 1
        try data.write(to: file)
        let link = root.appendingPathComponent("link.dylib")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: counter)
        for rejected in [file, link, root, root.appendingPathComponent("Counter.notchplugin")] {
            precondition((try? NativePluginLoader.verify(at: rejected)) == nil)
        }
        let unrelated = root.appendingPathComponent("unrelated.dylib")
        try NativePluginLoader.verify(at: unrelated)
        precondition((try? NativePluginLoader.load(at: unrelated)) == nil)

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        let first = try NativePluginLoader.load(at: counter)
        precondition(alreadyLoaded(counter))
        precondition(first.id == "org.example.counter" && first.title == "随手计数")
        guard let configurable = first as? any ConfigurableModule,
              let actions = first as? any ModuleActionProviding else { fatalError("缺少计数器设置或操作") }
        first.activationDidChange(isActive: true)
        first.panelVisibilityDidChange(isVisible: true)
        let view = NSHostingView(rootView: first.makeExpandedView())
        let settings = NSHostingView(rootView: configurable.makeSettingsView())
        precondition(view.fittingSize.width > 0 && settings.fittingSize.width > 0)
        configurable.restoreDefaults()
        precondition(actions.moduleActions.map(\.id) == ["increment"])
        actions.moduleActions[0].action()
        precondition(actions.moduleActions.last?.title == "清零（当前 1）")

        // 同名 C 入口必须来自各自的动态库，且新实例与上一次的状态隔离。
        let other = try NativePluginLoader.load(at: sample)
        precondition(other.id == "example.selection-count" && other is any HostedModule)
        let text = other as! any TextDropReceiving
        precondition(text.receiveText("🍃你好") && !text.receiveText(""))
        let restored = root.appendingPathComponent("restored.dylib")
        try FileManager.default.copyItem(at: counter, to: restored)
        try FileManager.default.removeItem(at: counter)
        let second = try NativePluginLoader.load(at: restored)
        precondition(first !== second && (second as! any ModuleActionProviding).moduleActions.count == 1)
        precondition(!alreadyLoaded(restored))
        try FileManager.default.removeItem(at: restored)
        actions.moduleActions[1].action()
        precondition(actions.moduleActions.count == 1)
        first.panelVisibilityDidChange(isVisible: false)
        first.activationDidChange(isActive: false)
        print("原生 SDK 检查通过 · 独立编译、签名与篡改、只验不加载、入口隔离、SwiftUI 卡片和设置、交互与类型能力")
    }
}
