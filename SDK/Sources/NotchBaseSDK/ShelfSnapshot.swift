import Foundation

/// 用二进制 plist 在这台 Mac 上保存一组明文字符串。空列表会删除副本，文件大小上限为 8 MiB。
/// 请使用模块自己的稳定标识作为文件名，避免与其他模块冲突。请勿保存凭据。
public struct ShelfSnapshot {
    private let directory: URL
    private let url: URL?
    private let byteLimit = 8 * 1024 * 1024

    public init(_ name: String, directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory
            .appending(path: "NotchBase/Shelves", directoryHint: .isDirectory)
        let valid = !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\0")
        url = valid ? self.directory.appendingPathComponent(name + ".plist", isDirectory: false) : nil
    }

    private func existingSize(at url: URL) throws -> Int? {
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: url.path) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int else { throw CocoaError(.fileReadCorruptFile) }
        return size
    }

    public func load() throws -> [String] {
        guard let url else { throw CocoaError(.fileReadInvalidFileName) }
        guard let size = try existingSize(at: url) else { return [] }
        guard size <= byteLimit else { throw CocoaError(.fileReadTooLarge) }
        return try PropertyListDecoder().decode([String].self, from: Data(contentsOf: url))
    }

    public func save(_ values: [String]) throws {
        guard let url else { throw CocoaError(.fileWriteInvalidFileName) }
        let exists = try existingSize(at: url) != nil
        if values.isEmpty {
            if exists { try FileManager.default.removeItem(at: url) }
            return
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let bytes = try encoder.encode(values)
        guard bytes.count <= byteLimit else { throw CocoaError(.fileWriteOutOfSpace) }
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        try bytes.write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
