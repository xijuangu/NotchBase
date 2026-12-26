# 安装别人分享的模块

[首页](../README.md) · [Mac 使用指南](USAGE.md) · [Windows 使用指南](WINDOWS.md) · [Swift 模块](MODULES.md) · [C# 模块](WINDOWS-MODULES.md)

**在「设置 → 模块与页面」点「导入模块」。** 也可以双击文件，或把文件拖到模块列表。快捷键在 Mac 上是 ⌘O，在 Windows 上是 Ctrl+O。请先解压 ZIP，每次选择一个保存在本机的文件。

| 手边有什么 | 接下来怎么做 |
| --- | --- |
| `.notchmodule` 共享卡片 | [预览文字、时钟和网页](#先试一张世界时钟)。一份文件可以在 Mac 和 Windows 上使用。 |
| `.notchplugin` 原生模块 | [核对来源、版本和权限](#安装原生模块)。选用适合自己系统的那一份。 |
| `.swift` 或 `.cs` 源码 | 请作者发一份打包好的模块，或用[开发包](NATIVE-MODULES.md)单独编译。 |
| 随应用提供的模块 | 打开模块开关。曾经移除过的模块可从「已移除」中选回。 |

## 安装原生模块

NotchBase 2.2 起支持原生模块。2.5 起，新格式的安装预览会列出最低版本，以及模块提供的快捷操作、接收文件和接收文字等功能。旧格式请查看作者的版本说明。遇到应用版本过低的提示，先升级 NotchBase，再重新打开安装文件。[查看新旧格式的安装预览](VALIDATION-2.5.md#安装前看得到什么)。准备自己做模块时再下载[开发包](NATIVE-MODULES.md)。

1. 选好文件，查看预览。Mac 选择 Apple 芯片版，Windows 选择 x64 版。如果提示平台不匹配，请向作者索取对应版本。
2. 展开「来源与校验」，核对模块名称、版本和作者通过可信渠道提供的**文件 SHA-256**。这里的「程序 SHA-256」对应包内可执行程序。
3. 有多个页面时，在「安装到」选择目标页。核对无误后，勾选「我信任此模块的来源」，点击「安装并启用」。从设置导入后，点击「查看模块」试用。
4. 启动后，NotchBase 会从本机安装副本恢复启用的模块。原始文件可以另存。想看某个模块来自哪里，点旁边的「… → 来源与版本」。

<p align="center">
  <img src="macos-plugin.png" width="46%" align="top" alt="在 Mac 上核对随手计数的版本，并选择放在第 2 页">
  <img src="windows-plugin.png" width="46%" align="top" alt="Windows 上的模块预览，勾选信任来源后可以安装">
</p>
<p align="center"><sub>开发包中的「随手计数」示例。左图为 macOS，右图为 Windows。</sub></p>

**信任意味着什么**　预览时只读取文件内容。确认安装后，原生模块会在 NotchBase 进程内运行代码，能使用应用已有的权限。作者名称由分享者填写，校验值用于比对文件。来源不清楚时，点「取消」即可。

## 先试一张世界时钟

从 [GitHub 示例](../Examples/SharedCards/WorldClock.notchmodule) 选择 **Download raw file**。安装包中也有同一份文件。

- **Mac**　解压后，在 `NotchBase.app` 旁找到 `SharedCards` 文件夹。
- **Windows**　把 `%LOCALAPPDATA%\Programs\NotchBase\SharedCards` 粘贴到资源管理器地址栏，按回车。

1. 将 `WorldClock.notchmodule` 拖到**设置里的模块列表**。在 Mac 上拖到顶部面板可用「文件中转」暂存卡片文件。
2. 核对名称、署名、版本和三行内容。点「安装并启用」，在面板里查看上海、伦敦和纽约的时间。
3. 回到「模块与页面」，点卡片旁的页码换页，点「…」调整顺序。

也可以在 Mac 上双击卡片文件。Windows 上可右键选「打开方式 → NotchBase」。如果已选定 NotchBase 为默认应用，也能双击打开。

<p align="center">
  <img src="shared-import.png" width="444" alt="安装世界时钟前，预览显示上海、伦敦和纽约对应的时区">
</p>

共享卡片可以组合时钟、文字和网页。预览展示卡片内容，点按已安装卡片中的条目才会复制文字或打开链接。署名由分享者填写，请核对来源、全文和网址，尤其是准备粘贴到终端的内容。

| 其他示例 | 可以怎么用 |
| --- | --- |
| [Markdown 速记](../Examples/SharedCards/Markdown.notchmodule) | 点一行，复制任务清单、会议纪要或表格模板。 |
| [NotchBase 手册](../Examples/SharedCards/NotchBase.notchmodule) | 打开项目更新、模块安装指南或反馈页面。 |

<details>
<summary>三张示例在 Mac 和 Windows 上的样子</summary>

<p align="center">
  <img src="shared-cards.png" width="44%" align="top" alt="Mac 的世界时钟、Markdown 速记和 NotchBase 手册">
  <img src="windows-shared-cards.png" width="44%" align="top" alt="Windows 的世界时钟、Markdown 速记和 NotchBase 手册">
</p>

</details>

## 更新、分享和移除

**想改造随附模块？** 你可以从[随附模块源码](SDK-PARITY.md#随附模块源码)复制一份，为自己的版本换个标识和名称，两个版本就能并排使用。收到与随附版同标识的安装包时，先妥善保存卡片里的内容，移除随附版，再核对并安装独立包。想换回来，移除独立包，然后从「已移除」重新添加随附版。

Mac 上更新模块时，若提示有临时内容，请先保存或清空列表，处理完草稿再重新打开安装文件。暂存文件的原件保留在原地。

- **更新**　打开分享者发来的新版文件。预览会显示即将替换的版本。确认更新后，原来的开关、排序和页码都会保留。应用通过标识匹配卡片，更新需要相同的署名和更高的版本号。
- **导出共享卡片**　选「… → 查看与导出… → 导出副本…」。导出的文件包含这张卡片的名称、署名、版本和全部内容。卡片以明文保存，分享前请检查文字和完整网址，移除密码、令牌及私人链接。
- **分享原生模块**　请用作者发布的原始 `.notchplugin` 文件，附上平台、版本、校验值和使用说明。
- **移除**　在卡片的「…」菜单中选择移除。应用会清理已安装的副本。准备以后重新导入时，共享卡片可以先导出，原生模块请留好最初收到的 `.notchplugin` 文件。

如果双击后没有出现预览，请在「模块与页面」点「导入模块」。检查扩展名是否为 `.notchmodule` 或 `.notchplugin`。有些浏览器会在末尾加上 `.txt`。

## 在 Windows 找回模块

重开后少了原生模块时，先打开「设置 → 模块与页面」。如果本机还存着缺少安装记录的模块包，会看到「查看副本」。

1. 点「查看副本」。按名称、署名和版本找到目标，旁边的文件夹按钮可以定位这份文件。
2. 点「核对来源」，展开「来源与校验」，与作者提供的文件 SHA-256 对照。确认可信后再勾选并安装。取消可以保留当前布局。
3. 原来的页码、设置和启停状态还在时会继续沿用。原先停用的模块会显示「安装并保持停用」。只有安装包时，选择页面后重新配置。清单、计时等内容取决于仍在本机的记录或备份。

同一模块有随附版和独立包时，两份设置分开保留。独立包的安装记录丢失后，可以核对副本的来源，或在「已移除」里重新添加随附版。

副本损坏时，向作者获取原文件。已经有同一模块的安装记录时，可用作者提供的新版更新。处于安全模式时，先正常启动再核对。看到配置修复提示，可在 `%LOCALAPPDATA%\NotchBase\settings.recovered.json` 查看原始记录，分享诊断时请保留个人内容在本机。

## 出现问题时

- **第一次安装失败**　如果窗口显示「安装失败」，可以点「复制诊断」。这次报告只保留到关窗。核对作者要求的应用版本，再次安装时重新确认来源。
- **查看最近的问题**　在「模块与页面」点模块旁的「… → 来源与版本」，查看最近一次正常加载的版本。遇到问题时，这里会显示失败阶段和恢复结果。「复制诊断」只复制平台、应用版本、模块标识和版本、最近一次正常加载的版本、失败阶段与恢复结果。可以先粘贴到文本里核对，再发给作者。
- **原生模块更新后出错**　看到「已保留原版」或「已恢复原版」时，可以继续使用原来的版本。模块原本停用时，确认更新会保持停用，首次启用时再加载代码。若安装副本损坏，请再次导入同一份可信文件，核对来源后选择「重新安装」。
- **更新失败后提示重新导入原版**　找到上次可用的 `.notchplugin` 原文件，拖进设置。文件名可以不同，内容需与当时安装的文件完全一致。核对版本和来源，勾选信任，点「恢复原版」。页码、顺序和设置都会保留，准备好后再启用模块。
- **移除会清理什么**　开关、页面与顺序会随更新保留。移除会删除安装副本并撤销该文件的信任。Windows 也会清除通过模块接口保存的设置。Mac 上模块可自行保存偏好。涉及重要数据时，移除前请查看作者的备份说明。
- **启动后反复退出**　先退出 NotchBase。Mac 上按住 Shift 再打开应用，或在终端运行下方命令。Windows 在 PowerShell 运行对应命令。安全模式会暂停导入的原生模块。

```sh
open /Applications/NotchBase.app --args --safe-mode
```

```powershell
& "$env:LOCALAPPDATA\Programs\NotchBase\NotchBase.exe" --safe-mode
```

进入「模块与页面」，停用或移除可疑模块。Mac 的暂停项可从「…」选择「下次启动时保持停用」。再退出并正常打开应用。

---

## 自己写一张卡片

用纯文本编辑器复制下面的示例，存成 UTF-8 文件 `Time.notchmodule`，拖到设置列表即可预览。先试着把城市换成团队成员所在的时区。更新时将 `version` 加一，再次导入。

```json
{
  "format": 1,
  "id": "org.example.time",
  "title": "协作时间",
  "author": "Example",
  "version": 1,
  "items": [
    { "kind": "clock", "title": "上海", "value": "Asia/Shanghai" },
    { "kind": "clock", "title": "东京", "value": "Asia/Tokyo" },
    { "kind": "copy", "title": "例会提纲", "value": "进展\n待协调\n下一步" }
  ]
}
```

<details>
<summary>卡片作者参考 · 文件格式和字段限制</summary>

每个文件最多 16 KiB。使用示例中的必填字段，键名唯一，最后一项后面省略逗号。每张卡片支持 1 到 6 行，最多可以安装 24 张。

| 字段 | 填写规则 |
| --- | --- |
| `format` | 整数 `1`。 |
| `id` | 独有的反向域名，最多 80 个 ASCII 字节。至少两段，每段 1 至 63 字节，以小写英文字母开头，可用小写字母、数字和段内连字符。请避开 `xn--` 前缀，例如把 `org.xn--foo` 改成 `org.foo`。 |
| `version` | 取值为 1 到 `9223372036854775807` 之间的整数。更新时请使用更高的版本号。 |
| `title`、`author` | 卡片名称和作者各限 32 个 Unicode 标量，行标题限 24 个。请去掉首尾空格、隐藏字符和控制符。 |
| `clock` | `value` 填设备支持的时区，如 `Asia/Shanghai`、`UTC` 或 `GMT`。名称区分大小写，最多 64 个 ASCII 字节。 |
| `copy` | `value` 填有实际内容的纯文本，最多 512 个 UTF-8 字节。换行和制表符可写为 `\n` 和 `\t`。 |
| `link` | `value` 填完整的 `https://` 网址，最多 1024 字节。例如 `https://example.org/guide`。使用普通 ASCII 域名，省略账号和端口，中文路径先做 URL 编码。 |

跨平台分享时，时钟请使用 `Europe/London` 等通用的 IANA 名称。遇到时区错误，先检查大小写，例如把 `Asia/SHANGHAI` 改成 `Asia/Shanghai`。部分旧别名（如 `SystemV/EST5`）的支持范围因系统而异。

链接请使用至少两段的域名，总长最多 253 字节，每段 1 至 63 字节。最后一段由两个或更多英文字母组成。每段请避开 `xn--` 前缀，首段另需避开 `localhost` 和 `localhost6`。

卡片链接会排除 `.local`、`.localhost`、`.localdomain`、`.internal`、`.home`、`.lan`、`.corp`、`.arpa`、`.invalid` 和 `.test` 后缀。填写 `https://example.test/guide` 这类测试地址时，请换成实际的公开网址。

应用在本机校验网址格式。浏览器负责域名解析和后续跳转。可对照 [Swift 读取器](../Sources/NotchBase/Modules/SharedCard.swift)、[C# 读取器](../windows/Core/CardFile.cs) 和[两端共用的格式用例](../Tests/Contracts/cards.json)。

需要自定义交互和系统服务时，可按目标系统编写 [Swift 模块](MODULES.md) 或 [C# 模块](WINDOWS-MODULES.md)。用[开发包](NATIVE-MODULES.md)分别生成适用于各自平台的安装文件。

</details>

## 安装 Swift 源码

普通安装和更新请用上面的 [`.notchplugin` 方式](#安装原生模块)。以下步骤适合需要把源码随应用编译的个人版维护者。模块会共享应用权限，请先审阅代码，确认需要的权限、依赖和数据用途。

### 准备项目

在 macOS 14 或更新系统上准备 Swift 6、macOS SDK、Git 和 Python 3。向作者确认兼容的 NotchBase 版本和模块类型名。下面以当前源码和 `SelectionCard` 示例为例。

```bash
git clone https://github.com/xijuangu/NotchBase.git NotchBase-personal
cd NotchBase-personal
```

### 放入源码并构建

为每个模块建立一个与类型同名的目录。练习时可以使用仓库里的「字符统计」。

```bash
mkdir -p LocalModules/Cards/SelectionCard
cp -n Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift LocalModules/Cards/SelectionCard/
./scripts/build_app.sh --local
```

首次构建会下载依赖。保存手头的草稿，退出当前运行的 NotchBase，再打开个人版。

```bash
open build/local/NotchBase.app --args --settings
```

在「通用 → 关于」确认显示「个人版」。进入「模块与页面」启用「字符统计」，按 ⌘K，选「字符统计 → 输入文字…」。输入 `你好` 并点「统计」，卡片应显示 **2 个字符**。

### 更新或卸载源码

- 每个自动注册目录只放一层 `.swift` 文件。目录名以大写英文字母开头，后续可用英文字母、数字和下划线。模块需要支持无参数初始化，源文件名须唯一。
- 需要构造参数时，使用[手写入口](MODULES.md#使用手写入口)。已有的 `LocalModules/Sources/LocalModules.swift` 会先执行。每个模块选择一种注册方式即可。
- 更新时替换对应源文件。卸载时把模块目录移出 `LocalModules/Cards/`，手写模块还需移除相应注册行。完成后重新构建并打开个人版。数据清理方式请参阅模块作者的说明。
- 升级 NotchBase 时保留 `LocalModules/`。标准版和个人版共用本机设置，个人版会加载编入的 Swift 模块。
