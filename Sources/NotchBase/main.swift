import AppKit

// NotchBase 是菜单栏应用（LSUIElement）：没有 Dock 图标，入口只负责挂上 AppDelegate。
let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.accessory)
application.run()
