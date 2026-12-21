// swift scripts/generate_icon.swift build/NotchBase.iconset
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func paint(_ size: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    func color(_ n: Int, _ a: CGFloat = 1) -> CGColor {
        CGColor(red: CGFloat(n >> 16)/255, green: CGFloat((n >> 8) & 255)/255, blue: CGFloat(n & 255)/255, alpha: a)
    }
    func rect(_ x: CGFloat, _ y: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: 1024-2*x, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
    }
    func fill(_ path: CGPath, _ colors: [Int], _ shadow: Bool = false) {
        c.saveGState()
        if shadow {
            c.saveGState()
            c.setShadow(offset: CGSize(width: 0, height: -12), blur: 24, color: color(0x060811, 0.38))
            c.addPath(path)
            c.fillPath()
            c.restoreGState()
        }
        c.addPath(path)
        c.clip()
        let box = path.boundingBoxOfPath
        let stops = colors.map { color($0) } as CFArray
        c.drawLinearGradient(CGGradient(colorsSpace: space, colors: stops, locations: nil)!,
                             start: CGPoint(x: box.minX+70, y: box.maxY), end: CGPoint(x: box.maxX-70, y: box.minY),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    fill(rect(100,100,824,186), [0x647881,0x272D38,0x3E4854], true)
    fill(rect(106,106,812,180), [0x283644,0x101923,0x070D17])
    fill(rect(275,265,235,95), [0x237D92,0x2463C4])
    fill(rect(246,306,235,108), [0x1FBCB3,0x297ADA])
    let face = CGMutablePath()
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    face.move(to: pt(304,722))
    face.addLine(to: pt(379,722))
    face.addCurve(to: pt(455,640), control1: pt(414,722), control2: pt(380,640))
    face.addLine(to: pt(569,640))
    face.addCurve(to: pt(645,722), control1: pt(644,640), control2: pt(610,722))
    face.addLine(to: pt(720,722))
    face.addCurve(to: pt(802,640), control1: pt(777,722), control2: pt(802,697))
    face.addLine(to: pt(802,478))
    face.addCurve(to: pt(674,350), control1: pt(802,393), control2: pt(759,350))
    face.addLine(to: pt(350,350))
    face.addCurve(to: pt(222,478), control1: pt(265,350), control2: pt(222,393))
    face.addLine(to: pt(222,640))
    face.addCurve(to: pt(304,722), control1: pt(222,697), control2: pt(247,722))
    face.closeSubpath()
    fill(face, [0xB4FFE1,0x54E8CF,0x35BBE6], true)
    c.addPath(face)
    c.setStrokeColor(color(0xFFFFFF,0.32))
    c.setLineWidth(4)
    c.strokePath()
    if size > 32 {
        c.setFillColor(color(0x71EACC))
        c.fillEllipse(in: CGRect(x: 494, y: 684, width: 36, height: 36))
    }
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

for size in [16,32,128,256,512] {
    for scale in 1...2 {
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try paint(size*scale).write(to: folder.appendingPathComponent(name))
    }
}

// Windows uses the same artwork. ICO stores the original PNG representations.
if CommandLine.arguments.count == 3 {
    let sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    var result = Data()
    func append<T: FixedWidthInteger>(_ value: T) {
        var number = value.littleEndian
        withUnsafeBytes(of: &number) { result.append(contentsOf: $0) }
    }
    append(UInt16(0))
    append(UInt16(1))
    append(UInt16(sizes.count))
    var images = Data()
    for size in sizes {
        let data = paint(size)
        append(UInt8(truncatingIfNeeded: size))
        append(UInt8(truncatingIfNeeded: size))
        append(UInt16(0))
        append(UInt16(1))
        append(UInt16(32))
        append(UInt32(data.count))
        append(UInt32(6 + sizes.count * 16 + images.count))
        images.append(data)
    }
    result.append(images)
    try result.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}
