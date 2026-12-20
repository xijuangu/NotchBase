import SwiftUI
@preconcurrency import SwiftTerm

/// 窗口、选区和 PTY 共用同一套颜色。保留 16–255 的标准 xterm 索引。
enum TerminalTheme: String, Codable, CaseIterable {
    case midnight, graphite, paper

    var title: String {
        switch self {
        case .midnight: "深海"
        case .graphite: "石墨"
        case .paper: "白昼"
        }
    }

    var palette: TerminalPalette {
        switch self {
        case .midnight:
            TerminalPalette(surface: 0x141923, chrome: 0x0f131c, foreground: 0xdce3ee,
                            secondary: 0x9faec5, accent: 0x65dfc6, selection: 0x334e68, ansi: [
                0x263042, 0xff818b, 0x83dbac, 0xf4c982, 0x84b8ff, 0xc8a5ff, 0x62d8dd, 0xd6deec,
                0x8291ab, 0xff9ea7, 0x9ceabb, 0xffdb9e, 0xa2caff, 0xddbcff, 0x8ce6ed, 0xf1f5fc
            ])
        case .graphite:
            TerminalPalette(surface: 0x1b1c1e, chrome: 0x121315, foreground: 0xe6e6e5,
                            secondary: 0xb0b0b3, accent: 0xf3be7b, selection: 0x57442e, ansi: [
                0x303236, 0xf78983, 0xa3d7a0, 0xeec17a, 0x92b5e2, 0xc7a1de, 0x8dd1cf, 0xddddd9,
                0x98999e, 0xffa599, 0xb8e6b5, 0xffd6a0, 0xa6cfff, 0xe0bbf3, 0xa3e5e3, 0xffffff
            ])
        case .paper:
            TerminalPalette(surface: 0xfbfcfe, chrome: 0xeceff4, foreground: 0x223047,
                            secondary: 0x53637a, accent: 0x007771, selection: 0xc2dff7, ansi: [
                0x182232, 0xb32b42, 0x137254, 0x925514, 0x185cb4, 0x8742ae, 0x006f85, 0x545f70,
                0x637087, 0xc53e52, 0x14785b, 0x986218, 0x275eb9, 0x914ca7, 0x087980, 0x343e51
            ])
        }
    }
}

struct TerminalPalette {
    let surface, chrome, foreground, secondary, accent, selection: Int
    let ansi: [Int]

    func native(_ code: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(code >> 16) / 255, green: CGFloat(code >> 8 & 255) / 255,
                blue: CGFloat(code & 255) / 255, alpha: 1)
    }

    var background: SwiftUI.Color { .init(nsColor: native(surface)) }
    var bar: SwiftUI.Color { .init(nsColor: native(chrome)) }
    var text: SwiftUI.Color { .init(nsColor: native(foreground)) }
    var muted: SwiftUI.Color { .init(nsColor: native(secondary)) }
    var failure: SwiftUI.Color { .init(nsColor: native(ansi[1])) }
    var tint: SwiftUI.Color { .init(nsColor: native(accent)) }

    @MainActor func apply(to view: TerminalSurface) {
        view.appearance = NSAppearance(named: native(surface).brightnessComponent > 0.5 ? .aqua : .darkAqua)
        view.window?.appearance = view.appearance
        view.nativeForegroundColor = native(foreground)
        view.nativeBackgroundColor = native(surface)
        view.selectedTextForegroundColor = native(foreground)
        view.selectedTextBackgroundColor = native(selection)
        view.caretColor = native(accent)
        view.installColors(ansi.map {
            SwiftTerm.Color(red8: UInt16($0 >> 16), green8: UInt16($0 >> 8 & 255), blue8: UInt16($0 & 255))
        })
        view.needsDisplay = true
    }
}
