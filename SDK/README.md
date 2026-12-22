# NotchBase Module Kit

从「随手计数」开始，独立编译一个可直接安装的 `.notchplugin` 模块。Mac 使用 SwiftUI，Windows 使用 C# 和 WPF。接收者只需安装适用平台的 NotchBase 2.2 或兼容版本。

## 在 Apple 芯片 Mac 上试用

准备 macOS 14 或更新版本、带 Swift 6 的 Xcode 或命令行工具，以及 Python 3。在解压目录打开终端，运行以下命令。

```sh
cd macOS
bash build_plugin.sh --example
```

双击当前目录生成的 `Counter.notchplugin`。在预览里选好页码，核对「来源与校验」，勾选「我信任此模块的来源」，点击「安装并启用」。在面板点一次「+1」，再到模块设置里把步长改为 5。

## 在 Windows 上试用

准备 Windows 11 x64、.NET 10 SDK 和 PowerShell。用 PowerShell 在解压目录运行以下命令。

```powershell
cd Windows
.\Build-Plugin.ps1 -Source .\Examples\Counter\Counter.cs -Author NotchBase -Version 1.0.0 -Output .\Counter.notchplugin
```

双击生成的 `Counter.notchplugin`，在预览里选好页码，核对「来源与校验」，勾选「我信任此模块的来源」，点击「安装并启用」。安装后试试加减计数，再到模块设置里修改目标次数。

## 做自己的模块

1. 复制 `macOS/Examples/Counter.swift` 或 `Windows/Examples/Counter/Counter.cs`，把 `org.example.counter` 改成自己独有的小写标识，例如 `org.example.habit`。同时改好标题、简介与界面。
2. 使用自己的作者名和三段版本号打包。macOS 上用 `bash build_plugin.sh --help` 查看参数。Windows 上把上面的 `-Source` 换成自己的文件。
3. 在「设置 → 模块与页面」导入试用。再次发布时用相同标识、相同署名和更高版本号。每次更新都会展示预览。
4. 分享时写清平台和适用的 NotchBase 版本，附上安装文件的 SHA-256。原生模块会使用 NotchBase 的进程权限，请只安装来源可信的模块。

[完整开发指南](https://github.com/xijuangu/NotchBase/blob/main/docs/NATIVE-MODULES.md) · [安装与移除](https://github.com/xijuangu/NotchBase/blob/main/docs/INSTALL-MODULES.md) · [MIT 许可](https://github.com/xijuangu/NotchBase/blob/main/LICENSE)
