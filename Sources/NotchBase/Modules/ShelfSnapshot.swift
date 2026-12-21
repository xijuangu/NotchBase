import Foundation

/// 两张暂存卡片共用本机存储，列表与模块偏好分开。未开启恢复时不创建目录。
struct ShelfSnapshot {
    enum Kind: String { case files, text }
    private let directory: URL
    private let url: URL
    private let byteLimit = 8 * 1024 * 1024

    init(_ kind: Kind, directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory
            .appending(path: "NotchBase/Shelves", directoryHint: .isDirectory)
        url = self.directory.appendingPathComponent(kind.rawValue + ".plist", isDirectory: false)
    }

    private func existingSize() throws -> Int? {
        let attributes: [FileAttributeKey: Any]
        do { attributes = try FileManager.default.attributesOfItem(atPath: url.path) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? Int else { throw CocoaError(.fileReadCorruptFile) }
        return size
    }

    func load() throws -> [String] {
        guard let size = try existingSize() else { return [] }
        guard size <= byteLimit else { throw CocoaError(.fileReadTooLarge) }
        return try PropertyListDecoder().decode([String].self, from: Data(contentsOf: url))
    }

    func save(_ values: [String]) throws {
        let exists = try existingSize() != nil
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
