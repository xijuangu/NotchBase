# 测试与发布

[首页](../README.md) · [上手与升级](USAGE.md) · [架构](ARCHITECTURE.md) · [模块指南](MODULES.md) · [路线图](ROADMAP.md)

## 本地构建

需要 macOS 14 及以上、Swift 6、macOS SDK、Git 和 Python 3。在仓库根目录执行。首次构建需要获取 DynamicNotchKit 1.1.0，固定提交 `cd0b3e52d537db115ad3a9d89601f20e0bee8d27`。终端库 SwiftTerm 1.21.0 固定在 `222bb3b8dfeeb64ebc37873f5564e5fd241fcbb5`。单独测试 SDK 无需这两个依赖。

```bash
./scripts/test.sh
./scripts/build_app.sh
./scripts/test_extras.sh --terminal
./scripts/test_file_drop.sh
./scripts/test_panel.sh
./scripts/benchmark.sh
```

| 命令 | 验证范围 |
| --- | --- |
| `test.sh` | 在独立偏好域检查布局、显示器策略、手势、窗口队列、旧配置、宿主授权、模块启停与批量文件处理。包含 `test_sdk.sh` 和六个非终端可选模块的独立测试。 |
| `test_sdk.sh` | 用三个独立编译单元验证 SDK、字符统计示例及调用方。补充检查个人版导入和单目标测试的兼容性。 |
| `build_app.sh` | 标准版输出到 `build/`。完整 Xcode 优先 SwiftPM，只有命令行工具时用 `swiftc`。可通过 `NOTCHBASE_BUILD=swiftpm` 或 `NOTCHBASE_BUILD=swiftc` 指定。`build/build-method` 记录实际成功路径。 |
| `test_extras.sh` | 将七个可选模块与两个基础模块一起编译，验证默认开关、路由、排序、编辑冲突、重启和停用。加 `--terminal` 会在测试目录启动真实 zsh，使用两个离屏窗口验证关窗重连、进程退出和回收。 |
| `test_file_drop.sh` | 用独立拖动粘贴板与模拟拖动信息测试窗口层级、延迟松手、拒绝移动、自投、重复回调、类型变化和文本上限。 |
| `test_panel.sh` | 复用标准构建的窗口库。显示短暂的非激活窗口，检查换屏后的层级恢复、模拟交付、单项与批量命中、拖出穿透、翻页高度、快速开合和收起中重开。 |
| `benchmark.sh` | 在无界面进程中运行性能探针。使用内存偏好和合成路径，不写入中转记录。 |

终端和两个窗口测试需要已登录的图形会话。它们只驱动测试进程的窗口与代理，不合成真实的跨应用鼠标拖动。构建后再运行窗口测试，避免同时改写测试要链接的库。

使用个人模块时额外运行 `./scripts/build_app.sh --local`，测试 `build/local/NotchBase.app`。普通构建和个人构建的输入及输出范围见[构建边界](ARCHITECTURE.md#构建边界)。

## 离线打包

```bash
./scripts/package_release.sh
python3 Tests/ReleaseChecks.py
(cd build/release && shasum -a 256 -c NotchBase-v1.1.1-macOS-arm64-adhoc.zip.sha256)
```

以上校验命令使用 1.1.1 Apple Silicon 文件名。脚本从应用读取架构，只接受与源码、版本、图标、资源和许可匹配的标准构建。`Contents/Resources/Source.sha256` 是构建输入摘要，覆盖标准应用与 SDK 的 Swift 源码、根清单、应用元数据、图标及构建脚本。改动这些输入后必须重新构建。

发布 ZIP 含标准应用、`LICENSE`、`NOTICE` 和 `THIRD_PARTY_NOTICES.txt`。同名 `.sha256` 对应这一次生成的 ZIP。重新封装、重签和公证后应以最终文件的校验值为准。`build/NotchBase.zip` 是构建副本，正式交付选用 `build/release/` 中的文件。

`Tests/ReleaseChecks.py` **仅检查 ad hoc 包**。它核对签名、版本、完整文件清单和每个文件的字节，拒绝额外文件、符号链接、过期输入和个人构建标记。若有个人构建同时存在，还会验证它确实被拒绝。它还用独立副本进行无时间戳的临时签名，验证强化运行时下的权限回读，不接触发布包或证书。正式签名包由下节流程独立验证。

## Developer ID 签名与 Apple 公证

**只在准备向 Apple 提交应用时执行本节。** 先准备完整的开发工具、有效的 Developer ID Application 证书与对应私钥、预先配置好的 `notarytool` 钥匙串配置。环境变量只填证书全名和配置名称。不要在仓库、脚本或日志中保存密码、私钥和令牌。

先完成上面的标准构建和离线检查。将下面的占位名称换成已有的本机配置，再运行命令。

```bash
export NOTCHBASE_SIGN_IDENTITY='Developer ID Application: Example Name (TEAMID)'
export NOTCHBASE_NOTARY_PROFILE='existing-notary-profile'
./scripts/package_release.sh --notarize
(cd build/release && shasum -a 256 -c NotchBase-v1.1.1-macOS-arm64-notarized.zip.sha256)
```

1. 脚本核对标准构建，复制到项目内的临时目录。仅对副本开启强化运行时，使用 [App/NotchBase.entitlements](../App/NotchBase.entitlements) 声明日历与 Apple Events 能力，使用时间戳正式签名，运行 `codesign --verify --deep --strict`。
2. 使用指定的钥匙串配置上传临时 ZIP，等待 `notarytool` 返回 `Accepted`。拒绝时保留终端中的提交编号，使用 `xcrun notarytool log <提交编号> --keychain-profile "$NOTCHBASE_NOTARY_PROFILE"` 查看原因。
3. 对签名副本装订并验证票据，重新归档。解压后再次检查签名、票据、系统执行评估、文件差异及构建摘要。所有步骤通过后才把带 `-notarized` 后缀的 ZIP 和 SHA-256 放进 `build/release/`。
4. 如果提交失败，确认这一轮的退出状态，避免误取目录内同名旧包。不要手动改名冒充公证包。该脚本不会替换原应用，也不会上传到 GitHub。

## 性能基线

[探针源码](../Tests/PerformanceProbe.swift)仅覆盖两张默认卡片。以下是 1.1.0 在 Apple Silicon、macOS 26.7、Swift 6.3.3、`-O` 下的一次运行记录。CPU 时间是该进程在观察区间消耗的用户及系统时间之和。RSS 包含 Swift 运行时。计数来自监控模块实际发布的快照。

| 阶段 | 观察时长（秒） | CPU 时间（秒） | RSS 起止（MiB） | 发布次数 |
| --- | ---: | ---: | ---: | ---: |
| 全部停用 | 2.107 | 0.000445 | 8.78 → 8.95 | 0 |
| 启用但隐藏 | 2.129 | 0.000318 | 9.00 → 9.00 | 0 |
| 两张可见 | 2.122 | 0.001440 | 9.12 → 9.23 | 3 |
| 收起后 | 2.134 | 0.000341 | 9.23 → 9.25 | 0 |

预热一次后取 7 轮中位数。选择投放目标 10,000 次耗时 10.521 ms。2,000 个合成文件地址去重为 1,000 条并清空耗时 7.204 ms。两项均为内存操作，不读取文件内容。

探针的回归条件是隐藏和停用阶段无采样发布，可见时有更新，最后采样任务已停止。短时数据不能推算整机应用的内存、长期能耗、动画帧率或访达拖动延迟。检查这些指标需在目标机器上记录完整应用。

## 1.1.1 验证范围

- 构建号 8。使用 Swift 6 和 `swiftc` 生成 arm64 标准版、个人版及临时签名 ZIP。验证标准版不含个人模块，核对许可、权限回读、签名、解压清单及 SHA-256。
- 在离屏原生窗口中运行 zsh，检查旧偏好迁移、三套配色、字号调整、目录切换、后台输出、按键切换、查找及焦点恢复。常规表单与工作区分别创建验证。原有模块、SDK、模拟投放和面板窗口测试通过。
- 离屏检查不覆盖真实桌面窗口拖动、系统输入法候选或 VoiceOver 朗读。正式签名、公证和硬件兼容性的限制与 1.1.0 相同。

## 1.1.0 验证范围

| 项目 | 本轮结果 |
| --- | --- |
| 构建与分发 | 构建号 7。macOS 26.7、Apple Silicon、Swift 6.3.3 上以 `swiftc` 生成标准版和个人版，校验签名、输入摘要、许可、包清单与 SHA-256。保留旧版交付。 |
| 默认状态与升级 | 独立偏好域中验证只有两张默认卡片、七个可选模块，原有开关和顺序保留。SDK、样例、个人模块兼容检查通过。 |
| 终端 | 真实 PTY 交互，测试中文、空格和特殊字符目录、无效目录重试、后台输出、重开和切换标签、退出状态与进程回收。未向用户终端注入命令。 |
| 其他模块 | 电池、计时、日历、音乐、文本和常用入口用可控数据源与模拟操作验证。测试不读取个人日历、不连接真实播放器、不覆盖通用剪贴板。 |
| 仍需实机 | 最低系统、完整 Xcode 的 SwiftPM 路径、Intel、日程与播放器授权、真实电源变化、输入法组合输入、访达跨应用拖放和多屏。暂未正式签名及公证。 |

## 1.0.0 验证范围

| 项目 | 本轮结果 |
| --- | --- |
| 版本与构建 | 1.0.0，构建号 6。macOS 26.7、Apple Silicon 和 Swift 6.3.3 下通过 `swiftc` 路径生成 arm64 标准版与个人版。最低部署目标为 macOS 14。 |
| 升级与隔离 | 隔离偏好域模拟 0.3.2 的开关、顺序、紧凑指示、模块设置和分页。验证个人模块暂时缺席后再注册。未替换在用的应用。 |
| 构建与分发 | 无个人源码副本可构建标准版。独立示例可编入个人版。临时签名、解压复核、归档清单与 SHA-256 通过。未使用正式凭据，未执行 Apple 公证。 |
| 窗口与投放 | 合成屏幕、AppKit 窗口及模拟拖放回调通过。需要实物显示器、真实鼠标和访达完成下列验收。 |
| 工具链 | 本机 Command Line Tools 的 `swift-package` 启动时缺少 `BuildServerProtocol` 符号。完整 Xcode 的 SwiftPM 构建、macOS 14 及 Intel 运行情况仍待验证。 |

## 人工验收与发布

- 在独立测试环境检查默认两张卡片、全部关闭的空态以及[旧版升级和回退](USAGE.md#从旧版升级)。个人版和标准版使用同一偏好域，先保存中转内容再切换。
- 在获准的测试设备上连接日历和两种播放器，核对首次许可、拒绝与撤销、标题隐藏、播放状态和切歌。检查电源切换、终端中文候选、Control-C、多行粘贴提醒与关窗后继续运行。
- 在访达实测单项、多项、同名文件、文件夹、移出、Esc 取消、改名后再拖出及复制到另一应用。图标应始终在面板上方，松手只交付一次，取消后保留引用和原件。
- 按[显示器清单](DISPLAYS.md)检查混合缩放、睡眠唤醒、外接屏热插拔和全屏空间。加测减弱动态效果、键盘编辑和菜单操作。
- 确认版本、构建号、变更记录、提交身份、第三方许可和个人源码隔离。使用指向已验证提交的附注标签。决定对外发布后，在发布页注明架构、系统要求、签名、公证、校验值和测试范围。从实际下载地址取回文件再复核。
