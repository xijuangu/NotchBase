import NotchBaseSDK
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

private struct Mismatch: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

private func expect(_ condition: @autoclosure () -> Bool, _ reason: String) throws {
    if !condition() { throw Mismatch(reason) }
}

@main @MainActor
private enum Smoke {
    static func main() async {
        do { try await run() } catch {
            FileHandle.standardError.write(Data("FAIL · \(error)\n".utf8))
            exit(1)
        }
    }

    // Synthetic strips, no NSImage, desktop capture, user preferences or system pasteboard.
    static func strips(_ colors: [Swatch], to file: URL, alpha: UInt8 = 255) throws {
        let width = 20 * colors.count
        let height = 64
        var pixels = Data()
        for _ in 0..<height {
            for c in colors {
                for _ in 0..<20 { pixels.append(contentsOf: [c.r, c.g, c.b, alpha]) }
            }
        }
        let uti = file.pathExtension == "jpg" ? UTType.jpeg : UTType.png
        guard let provider = CGDataProvider(data: pixels as CFData),
              let profile = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8,
                    bitsPerPixel: 32, bytesPerRow: width*4, space: profile,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let output = CGImageDestinationCreateWithURL(file as CFURL, uti.identifier as CFString, 1, nil)
        else { throw Mismatch("fixture") }
        CGImageDestinationAddImage(output, image, nil)
        try expect(CGImageDestinationFinalize(output), "write fixture")
    }

    static func settle(_ module: PaletteModule) async throws {
        for _ in 0..<500 {
            if module.state != .loading { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw Mismatch("timeout")
    }

    static func run() async throws {
        // Exercise raw paths and the shortened URLs supplied by the file receiver.
        let root = ProcessInfo.processInfo.environment["TIDE_FIXTURE_DIR"].map {
            URL(fileURLWithPath: $0, isDirectory: true)
        } ?? FileManager.default.temporaryDirectory
        let temp = root
            .appendingPathComponent("Palette-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let image = temp.appendingPathComponent("Five.png")
        let flat = temp.appendingPathComponent("Flat.PNG")
        let clear = temp.appendingPathComponent("Clear.png")
        let jpeg = temp.appendingPathComponent("Photo.jpg")
        let corrupt = temp.appendingPathComponent("Damaged.png")
        let link = temp.appendingPathComponent("Link.png")
        let target = [
            Swatch(r: 8, g: 56, b: 74), Swatch(r: 16, g: 114, b: 121),
            Swatch(r: 87, g: 178, b: 167), Swatch(r: 243, g: 128, b: 80), Swatch(r: 234, g: 228, b: 208)
        ]
        try strips(target.reversed(), to: image)
        try strips([target[2]], to: flat)
        try strips(target, to: jpeg)
        try strips(target, to: clear, alpha: 0)
        try Data("invalid".utf8).write(to: corrupt)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: image)
        let colors: [Swatch]
        do { colors = try Palette.extract(from: image, count: 5) }
        catch { throw Mismatch("cannot read synthetic PNG (\(error))") }
        try expect(colors == target, "sRGB values and dark-to-light ordering")
        let photo = try Palette.extract(from: jpeg, count: 5)
        try expect(photo.count == 5, "JPEG colors")
        let single = try Palette.extract(from: flat, count: 5)
        try expect(single == [target[2]], "single color should not produce fake shades")
        for invalid in [clear, corrupt, link] {
            do {
                _ = try Palette.extract(from: invalid, count: 5)
                throw Mismatch("error expected for \(invalid.lastPathComponent)")
            } catch is Palette.Issue { }
        }
        print("PASS · PNG / JPEG · 五色、单色、透明图、无效文件、符号链接")

        var output: [String] = []
        let module = PaletteModule { text in
            output.append(text)
            return output.count == 1
        }
        try expect(ModuleCapability.provided(by: module) == [.fileDrop], "manifest capabilities")
        try expect(!module.receiveFiles([image]), "inactive")
        module.activationDidChange(isActive: true)
        module.panelVisibilityDidChange(isVisible: true)
        try expect(!module.receiveFiles([]), "empty")
        try expect(!module.receiveFiles([image, jpeg]), "one file only")
        try expect(!module.receiveFiles([URL(string: "https://example.invalid/x.png")!]), "non-file URL")
        try expect(!module.receiveFiles([temp.appendingPathComponent("Clip.mp4")]), "wrong file type")
        try expect(module.state == .empty, "rejected drops must cause no effects")
        try expect(module.receiveFiles([image]), "PNG accepted")
        try await settle(module)
        try expect(module.state == .ready(target), "received image")
        // The macOS file receiver standardizes URLs before passing them to modules.
        let dropped = image.standardizedFileURL
        try expect(module.receiveFiles([dropped]), "host-normalized URL accepted")
        try await settle(module)
        try expect(module.state == .ready(target), "host-normalized URL must still produce five colors")
        do {
            _ = try Palette.extract(from: link.standardizedFileURL, count: 5)
            throw Mismatch("unexpectedly followed a file link")
        } catch is Palette.Issue { }
        module.copy(3)
        try expect(output == ["#F38050"] && module.feedback == .init(index: 3, copied: true), "copy output")
        try await Task.sleep(for: .milliseconds(1300))
        try expect(module.feedback == nil, "feedback timeout")
        module.copy(2)
        try expect(output.last == "#57B2A7" && module.feedback == .init(index: 2, copied: false), "failure feedback")
        module.panelVisibilityDidChange(isVisible: false)
        try expect(module.feedback == nil && module.state == .ready(target), "hidden status")
        module.panelVisibilityDidChange(isVisible: true)
        try expect(module.receiveFiles([corrupt]), "decode asynchronously")
        try await settle(module)
        guard case .failure = module.state else { throw Mismatch("show error") }
        try expect(module.receiveFiles([image]) && module.receiveFiles([flat]), "two rapid drops")
        try await settle(module)
        try expect(module.state == .ready([target[2]]), "last drop wins")
        try expect(module.receiveFiles([image]), "pending")
        module.activationDidChange(isActive: false)
        module.activationDidChange(isActive: true)
        try await Task.sleep(for: .milliseconds(100))
        try expect(module.state == .empty, "no late results after deactivation")
        print("PASS · 接收、拒绝、重试、连续投放、停用、重启用、内存复制回调和反馈时长")

        if CommandLine.arguments.count == 2 {
            let sample = URL(fileURLWithPath: CommandLine.arguments[1])
            try expect(module.receiveFiles([sample]), "artwork type")
            try await settle(module)
            guard case .ready(let colors) = module.state else { throw Mismatch("artwork read failed (\(module.state))") }
            let repeatColors = try Palette.extract(from: sample, count: 5)
            try expect(colors == repeatColors, "deterministic sampling")
            print("PASS · \(sample.lastPathComponent) · " + colors.map(\.hex).joined(separator: " "))
        }
        module.activationDidChange(isActive: false)
    }
}
