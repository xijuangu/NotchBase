# 安装别人分享的模块

[首页](../README.md) · [使用指南](USAGE.md) · [开发 Swift 模块](MODULES.md)

先看文件后缀。**用 v1.7 或更新的标准版打开 `.notchmodule`，无需编译。** 如果拿到的是 ZIP，先解压。

| 手上的内容 | 从哪里开始 |
| --- | --- |
| 随附的九个模块 | 在「设置 → 模块与页面」打开开关。移除过的从「已移除」中选回。 |
| `.notchmodule` 文件 | 按下面的步骤预览并安装，标准版、个人版都支持。 |
| 一个或多个 `.swift` 文件 | 需确认来源并编入个人版，见[安装 Swift 源码](#安装-swift-源码)。 |
| 只有二进制插件或另一个应用 | 当前没有二进制插件加载接口。请向作者索取共享卡片文件或兼容的 Swift 源码。 |

## 先试一张世界时钟

1. 解压[标准版 ZIP](https://github.com/xijuangu/NotchBase/releases/tag/v1.7.0)。在 `NotchBase.app` 旁边找到 **SharedCards** 文件夹。已经升级过应用也可以在[示例目录](../Examples/SharedCards)点开文件，选择 GitHub 的 **Download raw file**。
2. 在 NotchBase 里打开「设置 → 模块与页面 → 导入…」，选择 `WorldClock.notchmodule`。也可以将文件拖到**设置里的模块列表**，或在访达双击它。拖到刘海的文件中转区只会暂存文件。
3. 核对署名、版本、名称和每一行内容。长内容可滚动查看。点「安装并启用」后点「查看卡片」，就能对照上海、伦敦、纽约的日期和时间。取消预览不会安装。
4. 和其他卡片一样，通过开关启停，在行末「…」中调整顺序。点页数菜单可把它分配到其他页面。

<p align="center">
  <img src="shared-import.png" width="444" alt="世界时钟导入预览，确认三行内容后再安装">
</p>

| 示例文件 | 安装后可以做什么 |
| --- | --- |
| [WorldClock.notchmodule](../Examples/SharedCards/WorldClock.notchmodule) | 只用本机时钟，按时区显示日期关系和 24 小时制时间。 |
| [Markdown.notchmodule](../Examples/SharedCards/Markdown.notchmodule) | 点按一行复制完整的任务清单、会议纪要或表格，保留换行。 |
| [NotchBase.notchmodule](../Examples/SharedCards/NotchBase.notchmodule) | 点按一行打开指定的 HTTPS 网页，包括项目更新、安装指南和反馈入口。 |

### 如何更新、移除或发给朋友

- **更新**　打开作者发来的新文件。相同 ID、相同署名、版本号更高时，应用显示将替换的版本。确认后保留开关、排序和所在页。重复安装完全相同的文件只会显示当前版本。同版本改内容、低版本或变更署名都会被拒绝。
- **导出**　在行末选「… → 查看与导出… → 导出副本…」。只导出这张卡片的定义，不包含用户的开关、排序、浏览记录或其他模块。文件中会包含卡片里的所有文字和完整网址，分享前请检查内容。
- **移除**　选择「… → 移除共享模块…」。只删除应用保存的卡片副本，原文件保留。共享卡片没有随附模块的恢复入口，建议先导出一份。下次需要时重新导入。
- **没有反应**　先在「通用」确认当前版本。存在多份 NotchBase 时，请直接在正在使用的实例里点「导入…」。请逐个导入保存在本机的普通文件，确认文件末尾没有被浏览器附加 `.txt`。
- **内容安全**　署名是作者自己填写的文本，应用没有验证作者身份。请像阅读别人发来的文字和链接一样检查内容。预览不会打开网页、读取剪贴板或执行命令。点按后网站可能重定向，粘贴到终端前务必核对文字。卡片以明文保存在本机应用偏好里，请勿包含密码、令牌或私人链接。

## 自己写一张卡片

用纯文本编辑器将下面内容保存为 UTF-8 文件 `Time.notchmodule`。打开后先预览。之后可以直接修改原文件，将 `version` 加一，再次导入更新。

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

- 格式版本 `format` 为整数 1。只接受上例中的必需字段，拒绝重复键、多余字段和尾逗号。文件最多 16 KiB，一张卡片含 1 到 6 行，最多安装 24 张共享卡片。
- `id` 用反向域名形式，最多 80 个 ASCII 字节。至少两段，每段以小写英文字母开头，可含小写字母、数字和中间连字符。请改成自己的唯一标识。`version` 为递增的正整数。
- `title` 和 `author` 各限 32 个 Unicode 标量，行标题限 24 个。请去掉首尾空格、隐藏字符和控制符。
- `clock` 填本机支持的 IANA 时区标识或 UTC。`copy` 填非空白纯文本，可用 `\n` 和 `\t`，最多 512 个 UTF-8 字节。`link` 填以 `https://` 开头的完整网址，限 1024 字节，使用普通 ASCII 域名和默认端口，不写账号、IP、显式端口或本机地址。中文路径请先做 URL 编码。仅做静态格式检查，不查询 DNS 或验证跳转终点。
- 这三种内容可以混排。格式不包含脚本、文件读取、自动网络请求、自定义 URL 协议或可执行代码。更复杂的能力可以通过 Swift SDK 实现。

## 安装 Swift 源码

**仅编入你信任的 Swift 源码。** 它与应用共享进程和权限，代码可能在启动时运行。模块开关不能隔离代码。

### 准备源码

在 macOS 14 或更高版本上准备 Swift 6、macOS SDK、Git 和 Python 3。若已在对应版本的 NotchBase 根目录，请跳过此步。

```bash
git clone --depth 1 --branch v1.7.0 https://github.com/xijuangu/NotchBase.git NotchBase-personal
cd NotchBase-personal
```

### 放入并构建

向作者确认模块类型名，例如 `SelectionCard`。将源码放进 `LocalModules/Cards/SelectionCard/`，文件夹名要和类型名完全相同。用仓库的「字符统计」练习时可以直接运行下面三行。

```bash
mkdir -p LocalModules/Cards/SelectionCard
cp -n Examples/SelectionCard/Sources/SelectionCard/SelectionCard.swift LocalModules/Cards/SelectionCard/
./scripts/build_app.sh --local
```

首次构建会获取固定版本的依赖。构建成功后保存临时内容和终端工作，退出当前实例，再打开个人版。构建本身不会替换已安装的应用。

```bash
open build/local/NotchBase.app --args --settings
```

在「通用 → 关于」确认显示「个人版」，在「模块与页面」找到并启用「字符统计」。设置窗口按 ⌘K，选择「字符统计 → 输入文字…」，输入 `你好` 并统计，应得到 **2 个字符**。

### 源码布局与兼容

- 每个模块一个目录，目录名以大写英文字母开头，后续只用英文字母、数字和下划线。类型必须能在另一个文件中调用无参初始化。目录内只放一层 `.swift` 文件，避开同名文件、包清单、测试、符号链接和脚本。
- 需要构造参数时，可继续使用[手写入口](MODULES.md#先运行示例)。已有 `LocalModules/Sources/LocalModules.swift` 会先执行，构建只在临时目录生成自动入口。请勿在两个目录里重复放置同一模块。
- 新版替换旧文件，卸载时把对应目录移出 `LocalModules/Cards/`。手写模块还要移除对应注册行。重新构建并打开个人版即可。若已移除全部个人源码，直接使用标准版。移除源码不会自动删除模块保存的数据。
- 更新应用时保留 `LocalModules/`。两种版本共用偏好，标准版不会加载个人 Swift 源码。若模块有额外依赖或资源，请先向作者确认如何链接及打包。
