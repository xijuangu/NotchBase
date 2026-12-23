import NotchBaseSDK
import SwiftUI
import Darwin
import ImageIO
import UniformTypeIdentifiers

// 试着替换这两行。色数用 5 或 3，复制格式用 .hex、.rgb 或 .css。
private let colorCount = 5
private let copyFormat: CopyFormat = .hex

private enum CopyFormat: String {
    case hex = "HEX"
    case rgb = "RGB"
    case css = "CSS"
}

@MainActor
final class PaletteModule: FileDropReceiving, ObservableObject {
    let id = "org.example.tidepalette"
    let title = "我的取色板"
    let icon = "eyedropper"
    let summary = "从一张本机图片提取主色，点色块复制"

    enum State: Equatable {
        case empty
        case loading
        case ready([Swatch])
        case failure(String)
    }

    struct Feedback: Equatable {
        let index: Int
        let copied: Bool
    }

    @Published private(set) var state = State.empty
    @Published private(set) var feedback: Feedback?
    private var active = false
    private var chooser: NSOpenPanel?
    private var worker: Task<Void, Never>?
    private var reset: Task<Void, Never>?
    private let write: @MainActor (String) -> Bool

    // Tests inject an in-memory sink. The real clipboard is touched only by a click.
    init(write: @escaping @MainActor (String) -> Bool = { value in
        let clipboard = NSPasteboard.general
        clipboard.clearContents()
        return clipboard.setString(value, forType: .string)
    }) {
        self.write = write
    }

    deinit {
        worker?.cancel()
        reset?.cancel()
    }

    func makeExpandedView() -> AnyView {
        AnyView(PaletteView(module: self))
    }

    func activationDidChange(isActive: Bool) {
        active = isActive
        if !active {
            let dialog = chooser
            chooser = nil
            dialog?.cancel(nil)
            worker?.cancel()
            worker = nil
            clearFeedback()
            state = .empty
        }
    }

    func panelVisibilityDidChange(isVisible: Bool) {
        if !isVisible { clearFeedback() }
    }

    // 预览中也能选图。让对话框在面板收起后保持可用，取消时保留上一次的颜色。
    func chooseImage() {
        guard active else { return }
        if let chooser { chooser.makeKeyAndOrderFront(nil); return }
        let dialog = NSOpenPanel()
        dialog.title = "选择图片"
        dialog.allowedContentTypes = [.png, .jpeg, .heic, .heif]
        dialog.canChooseDirectories = false
        dialog.allowsMultipleSelection = false
        dialog.resolvesAliases = false
        chooser = dialog
        NSApp.activate()
        dialog.begin { [weak self, weak dialog] result in
            guard let self, let dialog, chooser === dialog else { return }
            chooser = nil
            guard result == .OK, let url = dialog.url else { return }
            _ = receiveFiles([url])
        }
    }

    func receiveFiles(_ urls: [URL]) -> Bool {
        guard active, urls.count == 1, let url = urls.first, Palette.accepts(url) else { return false }
        worker?.cancel()
        clearFeedback()
        state = .loading
        worker = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                try Task.checkCancellation()
                let colors = try Palette.extract(from: url, count: colorCount)
                await self?.finish(.ready(colors))
            } catch let issue as Palette.Issue {
                await self?.finish(.failure(issue.rawValue))
            } catch {
                await self?.finish(.failure("请重新拖入一张本机图片"))
            }
        }
        return true
    }

    private func finish(_ result: State) {
        guard active, !Task.isCancelled else { return }
        worker = nil
        state = result
    }

    func copy(_ index: Int) {
        guard active, case .ready(let colors) = state, colors.indices.contains(index) else { return }
        reset?.cancel()
        feedback = Feedback(index: index, copied: write(colors[index].copyText(at: index)))
        reset = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1200)) } catch { return }
            self?.feedback = nil
        }
    }

    private func clearFeedback() {
        reset?.cancel()
        reset = nil
        feedback = nil
    }
}

private struct PaletteView: View {
    @ObservedObject var module: PaletteModule
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Group {
            switch module.state {
            case .empty:
                HStack(spacing: 8) {
                    ModuleUI.actionButton("选择图片", primary: true, action: module.chooseImage)
                    Text("最多 \(colorCount) 色 · \(copyFormat.rawValue)").font(.system(size: 12, weight: .medium))
                }
                .frame(maxWidth: .infinity, minHeight: 80)
                .background(.mint.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(
                    .mint.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                .help("一次一张本机图片，支持 PNG、JPEG、HEIC 和 HEIF")
            case .loading:
                ModuleUI.status("正在取色…")
            case .failure(let message):
                HStack {
                    ModuleUI.status(message, warning: true)
                    ModuleUI.actionButton("重新选择", action: module.chooseImage)
                }
            case .ready(let colors):
                HStack(spacing: 6) {
                    ForEach(colors.indices, id: \.self) { index in
                        cell(colors[index], index: index)
                    }
                }
                .contextMenu { Button("选择其他图片", action: module.chooseImage) }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 80)
    }

    private func cell(_ swatch: Swatch, index: Int) -> some View {
        let feedback = module.feedback.flatMap { $0.index == index ? $0 : nil }
        let value = swatch.copyText(at: index)
        let label = feedback.map { $0.copied ? "已复制" : "复制失败" } ?? swatch.hex
        let ink = feedback.map { $0.copied ? Color.mint : .orange } ?? .white.opacity(0.82)
        return Button { module.copy(index) } label: {
            VStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 9)
                    .fill(swatch.color)
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.12)))
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
                Text(verbatim: label)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .frame(maxWidth: .infinity)
                    .frame(height: 13)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ChipStyle(reduced: reduced))
        .accessibilityLabel("复制 \(value)")
        .accessibilityValue(Text(verbatim: label))
        .help("复制 \(value)")
        .modifier(Entrance(index: index, reduced: reduced))
    }

    private struct ChipStyle: ButtonStyle {
        let reduced: Bool
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduced ? 0.965 : 1)
                .opacity(configuration.isPressed ? 0.76 : 1)
                .animation(reduced ? nil : .easeOut(duration: 0.105), value: configuration.isPressed)
        }
    }

    private struct Entrance: ViewModifier {
        let index: Int
        let reduced: Bool
        @State private var entered = false
        func body(content: Content) -> some View {
            content
                .opacity(entered || reduced ? 1 : 0)
                .offset(y: entered || reduced ? 0 : 5)
                .animation(reduced ? nil : .timingCurve(0.24, 0.70, 0.24, 1, duration: 0.22)
                    .delay(Double(index) * 0.04), value: entered)
                .onAppear { entered = true }
        }
    }
}

struct Swatch: Sendable, Equatable {
    let r, g, b: UInt8
    var hex: String { String(format: "#%02X%02X%02X", r, g, b) }
    var color: Color { Color(.sRGB, red: Double(r)/255, green: Double(g)/255, blue: Double(b)/255) }

    func copyText(at index: Int) -> String {
        switch copyFormat {
        case .hex: return hex
        case .rgb: return "rgb(\(r), \(g), \(b))"
        case .css: return "--tide-\(index + 1): \(hex);"
        }
    }

    // Perceptual distance in OKLab. The final hex is always a sampled sRGB color.
    var lab: SIMD3<Double> {
        func linear(_ component: UInt8) -> Double {
            let value = Double(component) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let (r, g, b) = (linear(r), linear(g), linear(b))
        let l = cbrt(0.4122214708*r + 0.5363325363*g + 0.0514459929*b)
        let m = cbrt(0.2119034982*r + 0.6806995451*g + 0.1073969566*b)
        let s = cbrt(0.0883024619*r + 0.2817188376*g + 0.6299787005*b)
        return SIMD3(0.2104542553*l + 0.7936177850*m - 0.0040720468*s,
                     1.9779984951*l - 2.4285922050*m + 0.4505937099*s,
                     0.0259040371*l + 0.7827717662*m - 0.8086757660*s)
    }
}

enum Palette {
    enum Issue: String, Error {
        case file = "请拖入一张本机 PNG、JPEG、HEIC 或 HEIF 图片"
        case large = "请选择 32 MiB、6400 万像素以内的图片"
        case decode = "无法读取图片，请换一张试试"
        case empty = "没有可提取的颜色"
    }

    private static let byteLimit = 32 * 1024 * 1024
    private static let extensions = ["jpg", "jpeg", "png", "heic", "heif"]

    static func accepts(_ url: URL) -> Bool {
        url.isFileURL && (url.host ?? "").isEmpty && url.user == nil && url.password == nil &&
        url.port == nil && url.query == nil && url.fragment == nil && url.path.hasPrefix("/") &&
        !url.path.hasPrefix("//") && !url.path.utf8.contains(0) && !url.pathComponents.contains("..") &&
        extensions.contains(url.pathExtension.lowercased())
    }

    // Adapted from the NotchBase 2.5.0 LocalStatus example. Check the cached mount
    // list first, then verify the opened file, rejecting links and cloud placeholders.
    private static func local(_ url: URL) -> Bool {
        var list: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&list, MNT_NOWAIT)
        guard count > 0, let list else { return false }
        defer { free(list) }
        let path = url.path.lowercased()
        for i in 0..<Int(count) where list[i].f_flags & UInt32(MNT_LOCAL) == 0 {
            let mount = withUnsafeBytes(of: list[i].f_mntonname) {
                String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self).lowercased()
            }
            if path == mount || path.hasPrefix(mount + "/") { return false }
        }
        return true
    }

    private static func read(_ input: URL) throws -> Data {
        guard accepts(input) else { throw Issue.file }
        // macOS shortens /private/tmp and /private/var in standardized file URLs.
        // Expand only those two system aliases. Keep O_NOFOLLOW_ANY for the whole path.
        var url = input
        for root in ["/tmp", "/var"] where input.path.hasPrefix(root + "/") {
            let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: root)
            if dest == "private" + root || dest == "/private" + root {
                url = URL(fileURLWithPath: "/private" + input.path, isDirectory: false)
            }
        }
        guard local(url) else { throw Issue.file }
        let fd = url.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_NOCTTY | O_CLOEXEC) } ?? -1
        }
        guard fd >= 0 else { throw Issue.file }
        defer { Darwin.close(fd) }
        var info = stat(), volume = statfs()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
              info.st_flags & UInt32(SF_DATALESS) == 0,
              fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0 else { throw Issue.file }
        guard info.st_size <= byteLimit else { throw Issue.large }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size
        else { throw Issue.file }
        return data
    }

    static func extract(from url: URL, count: Int) throws -> [Swatch] {
        let data = try read(url)
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let uti = CGImageSourceGetType(source) as String?,
              [UTType.png.identifier, UTType.jpeg.identifier, UTType.heic.identifier, UTType.heif.identifier].contains(uti),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              width > 0, height > 0 else { throw Issue.decode }
        guard width <= 64_000_000 / height else { throw Issue.large }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 192,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              image.width <= 192, image.height <= 192, image.width > 0, image.height > 0,
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { throw Issue.decode }

        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress,
                    width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw Issue.decode }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        try Task.checkCancellation()
        var samples = [Swatch]()
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let alpha = Int(bytes[i + 3])
            guard alpha >= 96 else { continue }
            func channel(_ n: Int) -> UInt8 {
                UInt8(clamping: (Int(bytes[i + n]) * 255 + alpha / 2) / alpha)
            }
            samples.append(Swatch(r: channel(0), g: channel(1), b: channel(2)))
        }
        return try dominant(samples, count: count)
    }

    // Deterministic k-means. Seed from the most common RGB bin, then prioritize
    // populous, well-separated bins. Do not fabricate extra colors for flat artwork.
    static func dominant(_ samples: [Swatch], count: Int) throws -> [Swatch] {
        guard !samples.isEmpty, (1...5).contains(count) else { throw Issue.empty }
        func distance(_ x: SIMD3<Double>, _ y: SIMD3<Double>) -> Double {
            let diff = x - y
            return (diff * diff).sum()
        }
        let points = samples.map(\.lab)
        var bins = [Int](repeating: 0, count: 4096)
        let keys = samples.map { color in
            let key = (Int(color.r >> 4) << 8) | (Int(color.g >> 4) << 4) | Int(color.b >> 4)
            bins[key] += 1
            return key
        }
        let seed = keys.indices.max { bins[keys[$0]] < bins[keys[$1]] } ?? 0
        var centers = [points[seed]]
        var nearest = [Double](repeating: .infinity, count: points.count)
        while centers.count < count, let last = centers.last {
            var best = -1, score = 0.0
            for i in points.indices {
                nearest[i] = min(nearest[i], distance(points[i], last))
                guard nearest[i] >= 0.000625 else { continue }
                let weight = nearest[i] * sqrt(Double(bins[keys[i]]))
                if weight > score { best = i; score = weight }
            }
            guard best >= 0 else { break }
            centers.append(points[best])
        }

        var labels = [Int](repeating: -1, count: points.count)
        for _ in 0..<14 {
            try Task.checkCancellation()
            var totals = [SIMD3<Double>](repeating: .zero, count: centers.count)
            var sizes = [Int](repeating: 0, count: centers.count)
            var changed = false
            for i in points.indices {
                var best = 0, cost = Double.infinity
                for j in centers.indices {
                    let d = distance(points[i], centers[j])
                    if d < cost { best = j; cost = d }
                }
                if labels[i] != best { changed = true; labels[i] = best }
                sizes[best] += 1
                totals[best] += points[i]
            }
            if !changed { break }
            for j in centers.indices where sizes[j] > 0 {
                centers[j] = totals[j] / Double(sizes[j])
            }
        }

        let indices = centers.indices.compactMap { j in
            points.indices.lazy.filter { labels[$0] == j }.min {
                distance(points[$0], centers[j]) < distance(points[$1], centers[j])
            }
        }
        return indices.sorted { points[$0].x < points[$1].x }.map { samples[$0] }
    }
}
