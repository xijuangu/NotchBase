# 安装别人分享的模块

[首页](../README.md) · [Mac 使用指南](USAGE.md) · [Windows 使用指南](WINDOWS.md) · [Swift 模块](MODULES.md) · [C# 模块](WINDOWS-MODULES.md)

**收到 `.notchmodule` 文件，在「设置 → 模块与页面」点「导入…」即可预览。** 同一份文件适用于 macOS 和 Windows 的标准版和个人版。收到 ZIP 时请先解压。

| 你想添加的内容 | 安装方式 |
| --- | --- |
| 随应用提供的模块 | 在「设置 → 模块与页面」打开开关。移除过的模块可从「已移除」中选回。 |
| `.notchmodule` 共享卡片 | 拖到设置里的模块列表，或在「模块与页面」点「导入…」。 |
| `.swift` 源码 | 核对来源后[编入个人版](#安装-swift-源码)。 |
| `.cs` 源码 | 在 Windows 审阅后[编入个人版](WINDOWS-MODULES.md)。 |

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

- **更新**　打开分享者发来的新版文件。预览会显示即将替换的版本。确认更新后，原来的开关、排序和页码都会保留。应用通过标识匹配卡片，更新需要相同的署名和更高的版本号。
- **分享**　选「… → 查看与导出… → 导出副本…」。导出的文件包含这张卡片的名称、署名、版本和全部内容。卡片以明文保存，分享前请检查文字和完整网址，移除密码、令牌及私人链接。
- **移除**　在卡片的「…」菜单中选择移除。应用会清理已安装的副本，原文件保留。想在以后重新导入，请留好原文件或先导出一份。

如果双击后没有出现预览，请打开 NotchBase 的「模块与页面」选择「导入…」。每次选择一个保存在本机的原文件，并确认扩展名为 `.notchmodule`。有些浏览器下载时会在末尾附加 `.txt`。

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

需要自定义交互和系统服务时，可按目标系统编写 [Swift 模块](MODULES.md) 或 [C# 模块](WINDOWS-MODULES.md)。两套原生模块各自随个人版编译。

</details>

## 安装 Swift 源码

Swift 模块会与 NotchBase 一起编译，共享进程和应用权限，启动时就可能运行。请先审阅代码，确认需要的权限、依赖和数据用途。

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
