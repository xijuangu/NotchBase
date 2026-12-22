import CryptoKit
import Darwin
import Foundation
import MachO
import Security
#if canImport(NotchBaseSDK)
import NotchBaseSDK
#endif

/// 宿主先取得针对具体内容的授权，再将不可变、按摘要存放的本机副本交给这里。
@MainActor
enum NativePluginLoader {
    private typealias Factory = @convention(c) () -> UnsafeMutableRawPointer?

    // 同一副本可以被反复启用。只缓存入口，每次启用都构造独立的模块实例。
    private static var factories: [SHA256.Digest: Factory] = [:]

    private enum Failure: LocalizedError {
        case format, signature, load, entry, module

        var errorDescription: String? {
            switch self {
            case .format: "请选择适用于 Apple 芯片 Mac 的原生模块。"
            case .signature: "模块签名验证失败，请向作者获取完整的安装文件。"
            case .load: "macOS 无法加载模块，请向作者核对系统版本、签名和 SDK 兼容性。"
            case .entry: "找不到模块入口，请向作者获取用当前 SDK 打包的版本。"
            case .module: "模块初始化失败，请联系作者。"
            }
        }
    }

    static func failedVerification(_ error: Error) -> Bool {
        guard let failure = error as? Failure else { return false }
        return failure == .format || failure == .signature
    }

    /// 只检查本机文件和代码签名。安装停用模块时不调用 dlopen 或模块构造器。
    static func verify(at url: URL) throws {
        guard url.isFileURL else { throw Failure.format }
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = MemoryLayout<mach_header_64>.size
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let bytes = attributes[.size] as? Int, (size...8 * 1024 * 1024).contains(bytes)
        else { throw Failure.format }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: size), data.count == size else { throw Failure.format }
        let header = data.withUnsafeBytes { $0.loadUnaligned(as: mach_header_64.self) }
        guard header.magic == MH_MAGIC_64, header.cputype == CPU_TYPE_ARM64,
              header.cpusubtype == CPU_SUBTYPE_ARM64_ALL, header.filetype == MH_DYLIB
        else { throw Failure.format }

        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code, SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
        else { throw Failure.signature }
    }

    static func load(at url: URL) throws -> any NotchModule {
        try verify(at: url)
        let digest = SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
        let create = try factories[digest] ?? factory(at: url)
        guard let pointer = create(),
              let module = Unmanaged<AnyObject>.fromOpaque(pointer).takeRetainedValue() as? any NotchModule
        else { throw Failure.module }
        factories[digest] = create
        return module
    }

    private static func factory(at url: URL) throws -> Factory {
        // SwiftUI 视图、闭包和类型元数据可以在模块移除后继续存活。
        // 每次配对释放 dlopen 的引用，NODELETE 将映像保留至进程退出。
        guard let image = dlopen(url.path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST | RTLD_NODELETE)
        else { throw Failure.load }
        defer { dlclose(image) }
        guard let entry = dlsym(image, "NotchBasePluginCreateV1") else { throw Failure.entry }
        return unsafeBitCast(entry, to: Factory.self)
    }
}
