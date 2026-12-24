---
status: accepted
---

# Windows 按实际内容分配紧凑指示的空间

Windows 上，两个独立模块可能分别显示「中」和「账户 ¥32.60」。固定分配同样的宽度会留下空白，按字符数估算也难以覆盖不同字体和显示器缩放。

沿用 [0005](0005-module-layout.md) 的尺寸协商。客户端和独立预览用同一套 WPF 视图测量图标、文字、数值、进度和间隔，先为每侧分配内容宽度，再加按钮边距。空间允许时保留双方的最小宽度，发生冲突时给两个入口都留出显示图标的空间。作者可以固定宽度、限定范围或指定整体对齐。内置计时与资源统计继续为变化中的数字预留空间。

沿用 [0001](0001-native-module-capabilities.md) 的可选接口和 [0002](0002-module-requirements.md) 的版本声明。原有 `SetCompactText` 和 `IModuleLayoutProvider` 签名保持兼容。结构化紧凑指示通过启用上下文的 `ICompactIndicatorHost` 提供，沿用现有的常驻入口。只使用这个上下文的模块可以保留空的 `capabilities`。实现尺寸回调的模块继续声明 `moduleLayout`。

旧版运行环境可能在进入条件分支前解析新类型。Windows 打包器在读取程序集元数据时检查新类型和 `ModuleSpace.NaturalSize` 的引用，要求这类模块通过格式 2 声明最低版本 2.7.0。仅探测新接口也会产生类型引用。需要兼容更早版本的作者可以继续使用原来的文字接口。macOS 沿用 SwiftUI 指示与物理刘海分侧布局。
