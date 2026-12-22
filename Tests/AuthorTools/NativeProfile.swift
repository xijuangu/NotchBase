import Foundation

// Keep installation writes local to this process. The parent seeds only the
// temporary application's preference domain with the resulting property list.
private final class SampleDefaults: UserDefaults {
    var values: [String: Any] = [:]
    override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    override func stringArray(forKey key: String) -> [String]? { values[key] as? [String] }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
}

@main @MainActor
enum NativeProfile {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 4, let token = UUID(uuidString: args[1]),
              let count = Int(args[2]), (0...12).contains(count),
              let pages = Int(args[3]), pages == 1 || (pages == 5 && count == 10) else { exit(2) }
        let fm = FileManager.default
        let domain = "dev.notchbase.probe." + token.uuidString
        let home = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(domain)
        let support = home.appendingPathComponent("Library/Application Support")
        let env = ProcessInfo.processInfo.environment
        // Check Foundation in a new process with the exact environment of the app.
        // No plugin path is passed to the installer until both lookups agree.
        guard env["HOME"] == home.path, env["CFFIXED_USER_HOME"] == home.path,
              fm.homeDirectoryForCurrentUser.path == home.path,
              URL.applicationSupportDirectory.path == support.path,
              home.resolvingSymlinksInPath().path == home.path,
              support.resolvingSymlinksInPath().path == support.path else {
            print("临时主目录或应用支持目录校验失败，已取消安装和采样。")
            exit(1)
        }
        let directory = support.appendingPathComponent("NotchBase/Plugins")
        let defaults = SampleDefaults()
        let registry = ModuleRegistry(defaults: defaults)
        defer { registry.shutdown() }
        let layout = PageLayout(defaults: defaults)
        layout.setPageCount(pages)
        layout.rememberPage = true
        layout.setCurrentPage(pages - 1)
        let store = PluginStore(registry: registry, defaults: defaults, directory: directory,
                                safeMode: false, backend: .system)
        let kits = URL(fileURLWithPath: args[0]).deletingLastPathComponent()
        for index in 0..<count {
            let file = kits.appendingPathComponent("\(index).notchplugin")
            let package = try PluginPackage.read(file)
            let review = try store.inspect(package, filename: file.lastPathComponent)
            let id = "org.example.panel-probe-\(index)"
            guard review.receipt.info.id == id, !review.trusted, !review.installed else { exit(1) }
            review.trusted = true
            try store.install(review)
            layout.setPageIndex(index * pages / count, forModuleID: id)
            guard store.installed(id) == review.receipt, registry.enabledIDs.contains(id) else { exit(1) }
        }
        registry.saveOrder()
        guard registry.enabledModules.count == count,
              layout.modulesByPage(in: registry).allSatisfy({ $0.count == count / pages }) else { exit(1) }
        let data = try PropertyListSerialization.data(fromPropertyList: defaults.values, format: .binary, options: 0)
        try data.write(to: home.appendingPathComponent("native.plist"), options: .withoutOverwriting)
    }
}
