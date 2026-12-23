# 亲手做出影片里的取色板

[试试三色与五色](https://xijuangu.github.io/NotchBase/#palette) · [下载完整示例源码](https://github.com/xijuangu/NotchBase/releases/download/media-tide/NotchBase-Tide-Palette.zip) · [下载原图](https://github.com/xijuangu/NotchBase/releases/download/media-tide/Tide.png) · [文件校验值](https://github.com/xijuangu/NotchBase/releases/download/media-tide/Palette-SHA256SUMS.txt)

影片中，邀请函标题旁的橙色来自《潮汐》的落日。打开这张图，点第四个色块试试。接下来只改两行，就能做一块自己的取色板。

## 先试一次

解压完整示例，在能看到 `Kit`、`Tide.png`、`macOS` 和 `Windows` 的目录打开终端。示例附带 NotchBase 2.5.0 开发工具。阅读对应平台的源码，确认来源可信后再运行带信任参数的预览和测试。

### Mac

准备 Apple 芯片 Mac、macOS 14 或更高版本、Python 3，以及带 Swift 6 的 Xcode 或命令行工具。[查看 Swift 源码](macOS/Module.swift) · [功能声明](macOS/module.json)

```sh
python3 Kit/macOS/module.py doctor
python3 Kit/macOS/module.py check macOS
python3 Kit/macOS/module.py dev macOS --trust
```

在预览里点「选择图片」，打开 `Tide.png`。点橙色复制 `#F38050`。想换图时，右键点色块，选择「选择其他图片」。

### Windows

准备 Windows 11 x64、.NET 10 SDK 和 PowerShell。[查看 C# 源码](Windows/Module.cs) · [功能声明](Windows/module.json)

```powershell
.\Kit\Windows\Module.ps1 doctor
.\Kit\Windows\Module.ps1 check .\Windows
.\Kit\Windows\Module.ps1 dev .\Windows -Trust
```

将 `Tide.png` 拖进预览里的「我的取色板」，点色块复制。两个平台都按明度从暗到亮排列。两端缩放图片的方式不同，取色结果可能略有差异。

## 改两行

关闭预览。在平台目录的 `Module.swift` 或 `Module.cs` 里找到开头的色数和复制格式。下面这组设置会提取最多三个颜色，点色块时复制 CSS 变量声明。

**Swift**

```swift
private let colorCount = 3
private let copyFormat: CopyFormat = .css
```

**C#**

```csharp
private const int ColorCount = 3;
private const CopyFormat Format = CopyFormat.Css;
```

保存后，在同一个终端重新执行刚才的 `dev` 命令，打开同一张图。三色会重新计算主色。想试其他效果，回到[网页取色板](https://xijuangu.github.io/NotchBase/#palette)切换色数和格式，再点「改两行，打包安装」复制对应代码。

| 想复制的内容 | Swift | C# | 影片中第四个色块的示例 |
| --- | --- | --- | --- |
| HEX | `.hex` | `Hex` | `#F38050` |
| RGB | `.rgb` | `Rgb` | `rgb(243, 128, 80)` |
| CSS 变量声明 | `.css` | `Css` | `--tide-4: #F38050;` |

把 CSS 声明放进样式表的 `:root { }` 里，就能用 `color: var(--tide-4)` 引用这个颜色。

## 打包安装

关闭预览后，运行对应的一组命令。

**Mac**

```sh
python3 Kit/macOS/module.py test macOS --trust
python3 Kit/macOS/module.py pack macOS
```

**Windows**

```powershell
.\Kit\Windows\Module.ps1 test .\Windows -Trust
.\Kit\Windows\Module.ps1 pack .\Windows
```

1. 在 `macOS` 或 `Windows` 里找到生成的 `.notchplugin`。将它拖入 NotchBase 2.5.0 或更新版本的「设置 → 模块与页面」。
2. 查看「来源与校验」，确认模块声明了接收文件。选好页码，确认信任，点击「安装并启用」和「查看模块」。
3. 在 Mac 上可以给取色板单独放一页，把图片拖到顶部，确认目标是「我的取色板」再松手。Windows 上直接拖到展开的取色板卡片。

想分享给同平台的朋友，先在 `module.json` 和源码中同步修改模块标识、标题，并在清单里写上你的署名，再打包。一起发送 `.notchplugin` 和同名的 `.sha256`。更新自己的版本时保留标识和署名，调高 `version`，例如把 `1.0.0` 改为 `1.0.1`。

## 从影片原版出发

源码包的 `Film` 目录保留了[影片使用的 Mac 原始项目](https://github.com/xijuangu/NotchBase/tree/503fc95a55cf31ee20dfdff3c220f9ffb9073c23/Examples/Palette/macOS)，署名 Tide Studio。运行 `python3 Kit/macOS/module.py pack Film` 即可单独打包。安装后，从「下载」等本机普通文件夹把原图拖到「取色板」所在页。练习版叫「我的取色板」，两份模块可以同时保留。

想让 AI 从头做一遍？用你常用的编程助手打开单独的 `Kit` 文件夹，把 `Tide.png` 复制进去。到[官网](https://xijuangu.github.io/NotchBase/#ai)选择平台、色数和格式，复制提示词。让助手先给你看代码，再验证生成的模块。

## 验证默认示例

在修改练习版前，可从同一目录运行下列检查。Mac 的 `bash Checks/check-mac.sh` 用合成图片检查拖入、复制反馈、连续换图和停用，复制结果写入内存。附带原图时还会打印五个实际色值。`dotnet run --project Checks/Colors.csproj` 用已知像素验证 Windows 的色数、顺序和三种复制格式。在 Mac 预览里点「选择图片」，在 Windows 预览里拖入图片，点色块检查复制结果。

## 图片和数据

每次处理一张本机 PNG 或 JPEG，Mac 还支持 HEIC 和 HEIF。限 32 MiB、6400 万像素。取色时读取缩略图，忽略透明度很低的像素。单色图只有一个色块。换图时显示最新一张的结果，停用时清空。图片在本机处理，点色块时才把对应文字写入系统剪贴板。

取色板是独立的原生模块。源代码与随附开发工具使用 [MIT 许可](LICENSE)。演示图为 NotchBase 宣传片《潮汐》原创插画。

直接使用仓库源码时，下载[对应版本的独立开发包](https://github.com/xijuangu/NotchBase/releases/tag/v2.5.0)，把解压后含 `VERSION` 的目录命名为 `Kit`，与 `macOS` 和 `Windows` 并排放置。再把演示原图保存为 `Tide.png` 即可跟做。
