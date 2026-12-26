# 官方模块的独立构建与验收

全部官方模块（含随附模块）只依赖 [Swift SDK](../SDK/Sources/NotchBaseSDK)、[Windows SDK](../windows/SDK) 中的公开接口和平台公开接口。外部作者拿到同一份模块源码与解压的 Module Kit，应能独立构建并复现相同交互。是否另发独立包由发布计划决定。见[公开 SDK 优先](adr/0009-public-sdk-first.md)和[随附来源与旧布局](adr/0010-sdk-module-migration.md)。

## 遇到能力缺口

1. 用[独立项目](NATIVE-MODULES.md#从独立开发包开始)和合成数据，记录在标准版中做了什么、期望看到什么、哪个公开入口无法实现。先保留这个失败用例。
2. 在 SDK 增加可选能力，底座为所有模块提供同一入口并检查当前来源。保留已发布协议和旧包格式。需要新能力的模块声明最低版本及相应功能，兼容旧宿主的模块演示能力缺失时的行为。
3. 将外装示例、清单及说明放入开发包。重新打包解压，从示例构建并实际导入标准版。运行 `python3 Tests/Compatibility/verify.py` 核对[旧包原件](../Tests/Compatibility/README.md)，另按[跨版本步骤](../Tests/Compatibility/README.md#跨版本交接)验证旧包在新宿主运行、新包在最低兼容版本运行、版本不足时保留原安装。核对升级前后的设置、位置、停用和重启恢复。
4. 以上通过后再接入官方模块。底座统一负责授权、窗口、通知呈现和来源跳转。模块通过公开接口提交自己的内容。评审时检查直接引用、动态查找、仅随附版可走的编译分支、共享底座私有存储及按模块标识开放的专用交互。登记分发来源和升级路径的规则见 [0007](adr/0007-bundled-native-packages.md)。

## 在仓库根目录复验

提交评审时，先附上外装示例、最低版本、兼容结果与作者指南，再附官方模块使用相同接口的验证。并行开发的分支按这个顺序集成。把经过整体验收的同一份源码作为合并和打包的依据。

按平台选一列。Mac 使用 Apple 芯片、macOS 14 及 Swift 6。Windows 使用 .NET 10 SDK 和 WPF 引用包，已备好引用包的 Mac 也可交叉编译。Windows 上可将 `python3` 换成 `python`。

| 目标 | Mac | Windows |
| --- | --- | --- |
| 构建全部已登记模块 | `python3 scripts/check_bundled_modules.py macos` | `python scripts/check_bundled_modules.py windows` |
| 单独试验一个项目 | `python3 scripts/check_bundled_modules.py macos --project SDK/Examples/Transfer` | `python scripts/check_bundled_modules.py windows --project windows/Examples/Transfer` |
| 核对官方模块、外装示例及宿主依赖反例 | `python3 Tests/BundledModuleChecks.py macos` | `python Tests/BundledModuleChecks.py windows` |

脚本默认按当前 `VERSION` 在 `build/checks` 生成开发包。已有同版本发布包时，在构建命令后加 `--archive` 和 ZIP 路径，将原名的 `.zip.sha256` 文件放在旁边。脚本会运行包内工具，请先确认来源可信。

检查会核对摘要与内容，再为每个模块单独解压到空目录。清单列出 `sources` 的项目在目标平台调用包内的 `pack`。在 Mac 上交叉编译 Windows 项目时，临时 WPF 工程只引用包内 SDK，打包工具单独编译。两端的 AI 额度沿用原来的多文件构建入口。普通检查完成后清理临时产物，追加 `--output-dir` 可保留模块和校验值。构建阶段无需启动模块或连接账户。

**新增项目**　在独立目录放置 `module.json` 和全部模块源码。用上表的 `--project` 指向该目录。多文件项目在清单的 `sources` 中逐项列出源码，脚本核对该目录下的 Swift 或 C# 文件，跳过生成目录 `bin`、`obj`、`.build`。将同一源码目录相对仓库根目录的路径加入[构建脚本](../scripts/check_bundled_modules.py)中对应平台的 `BUNDLED` 列表，更新下方清单。当模块或 SDK 实现变动时，`python3 scripts/check.py --plan` 会列出对应平台的独立构建。普通 Markdown 只做轻量检查，随包说明另核对开发包。

**核对证据**　Mac 应列出 7 个模块，Windows 应列出 4 个模块。回归检查先构建「传输助手」，再尝试编译加入宿主私有依赖的副本。只有编译器准确指出问题文件和缺失的宿主类型，反例才通过。完成构建后，按[标准版安装与升级](RELEASING.md#随附模块的独立安装)验证实际加载、重启和恢复。

## 随附模块源码

下表每个链接指向一个平台的实际实现。2.10.0 迁移的九份实现带有 `module.json`，模块版本从 1.0.0 开始。同一模块在两个系统中使用相同标识，二进制文件按平台分别构建。

| 模块 | macOS | Windows | 重点验证 |
| --- | --- | --- | --- |
| CPU 与内存 | [SystemMonitor](../Sources/NotchBase/SystemMonitor) | [SystemMonitor](../windows/NotchBase/SystemMonitor) | 按可见性采样、逐核负载、紧凑读数、切页停采 |
| 专注计时 | [FocusTimer](../Sources/NotchBase/FocusTimer) | [FocusTimer](../windows/NotchBase/FocusTimer) | 自定时长、暂停、睡眠恢复、到期只提醒一次、退出确认 |
| 常用入口 | [QuickAccess](../Sources/NotchBase/QuickAccess) | [QuickAccess](../windows/NotchBase/QuickAccess) | 路径顺序、分页、快捷操作、终端偏好与缺失文件 |
| 文件中转 | [FileShelf](../Sources/NotchBase/FileShelf) | — | 路径恢复、拖出取消、清空列表时保留原件 |
| 文字暂存 | [TextShelf](../Sources/NotchBase/TextShelf) | — | 原文恢复、编辑器草稿、切页、保存失败后重试 |
| 日历日程 | [Calendar](../Sources/NotchBase/Calendar) | — | EventKit 授权、编辑与取消、跨日和列表更新 |
| AI 额度 | [AIQuota](../Sources/NotchBase/AIQuota) | [AIQuota](../windows/NotchBase/AIQuota) | 随附与外装切换、账户入口、合成响应与重启 |

上表前六行的项目可直接用开发包的 `pack` 命令打包。AI 额度沿用原有的跨版本构建方式，请在对应版本的仓库根目录运行[平台构建脚本](RELEASING.md#ai-额度)，指定解压后的开发包路径。

### 试做一个自己的计时器

1. 从与开发包对应的源码标签复制上表中自己平台的 `FocusTimer` 整个目录，放在开发包目录旁边。保留原目录作为对照。
2. 修改副本里的 `module.json` 与源码，给模块起一个新名字，填写自己的标识和署名，保持入口类型一致。查找并替换复用的偏好键和文件路径。Mac 的旧偏好键以 `focus-timer` 命名，Windows 的上下文按模块标识保存数据。
3. 在开发包根目录运行 `python3 macOS/module.py pack ../FocusTimer` 或 `.\Windows\Module.ps1 pack ..\FocusTimer`。双击生成的 `.notchplugin`，核对标识、版本、来源和功能，再确认安装。新标识的模块可以和原来的计时器并排使用。
4. 如果想验证原样构建的官方模块，在隔离的测试账户里先移除对应的随附模块，再导入相同标识的安装包。移除暂存模块会清理它的本机副本。切回随附版时，移除独立包，再从「已移除」中重新添加。

### 底座和模块各负责什么

- **Mac**　[Draft](../SDK/Examples/Draft) 演示编辑器、工作保护和暂存清理。[Pages](../SDK/Examples/Pages) 演示多文件清单、翻页与重开。Windows 也有[同名清单](../windows/Examples/Pages)，可对照两个平台的实现。模块可分别处理停用、退出、关闭编辑器和替换实例。窗口入口与是否允许替换由底座统一执行。未加载的安装记录保持静止。
- **Windows**　[Session](../windows/Examples/Session) 演示可见性、自定义紧凑内容、快捷操作、设置与任务。模块使用公开的列表存储和系统提醒请求。宿主按当前实例、权限和用户选择执行，停用后撤回。
- **来源与兼容**　[Mac 登记入口](../Sources/NotchBase/App/AppEnvironment.swift)与 [Windows 登记入口](../windows/NotchBase/DesktopHost.cs)保留标准版的启动行为和安全模式。九份迁移实现使用 2.10.0 的接口，清单要求最低版本 2.10.0。AI 额度独立包 1.2.0 沿用 Mac 2.6.0 和 Windows 2.9.0 的最低版本。[旧版交接](../Tests/Compatibility/README.md)覆盖历史安装包。
