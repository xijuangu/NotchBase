# 测试与发布

[首页](../README.md) · [Mac 使用指南](USAGE.md) · [Windows 使用指南](WINDOWS.md) · [架构](ARCHITECTURE.md) · [模块开发](MODULES.md) · [路线图](ROADMAP.md)

[VERSION](../VERSION) 定义双端版本号。[Info.plist](../App/Info.plist) 同步 macOS 的版本和递增的构建号，[Directory.Build.props](../windows/Directory.Build.props) 直接读取版本文件。更新记录见 [CHANGELOG](../CHANGELOG.md)。

## 按改动选择检查

开发时先在仓库根目录运行 `python3 scripts/check.py`。加 `--plan` 可只看命令，加 `--base origin/main` 可对比主分支。指定 `macos` 或 `windows` 时只执行该平台的快速检查。脚本用[同一组规则](../scripts/ci_scope.py)判断影响范围，移动文件时同时计算新旧路径。

| 场景 | 检查内容 |
| --- | --- |
| 本地开发 | 按工作区改动运行基础检查、相关平台编译和规则测试。Mac 编译结果放在临时目录，开发包校验使用 `build/checks`，保留既有应用和发布文件 |
| 推送到 `main` | 只运行 Linux 上的 `checks`，核对版本、链接、下载入口和代码空白。改动随包 Skill 或开发包说明时核对离线文件和校验值，改动 CI 时用临时 Git 仓库验证任务选择 |
| 拉取请求 | 纯 Mac、文档和 Skill 改动只运行 `checks`。涉及 Windows、共享格式或范围未知时再运行 `pr-windows`。Mac 验证结果写在 PR 中 |
| 正式版本标签 | 推送与 `VERSION` 一致的 `v主版本.次版本.补丁版本` 标签，或在该标签上手动运行，执行双端桌面、安装升级、性能采样、开发教程、打包和互通验证 |
| 发布分支 `release/**`、其他 `v*` 标签、普通分支手动运行 | 基础检查和完整的 Windows 任务 |
| 手动勾选 `windows_only` | 在正式标签上单独运行 Windows 任务和基础检查 |

快速检查会编译标准应用，运行核心规则，再按文件补充 SDK、示例或 AI 额度等专项检查。Mac 交叉编译可验证 Windows 代码与跨平台规则，窗口置顶、鼠标穿透、拖放和动画体验需要在对应系统的交互桌面上复核。基准提交缺失时，普通推送补齐 Linux 检查，拉取请求再加 Windows 快速检查。

## 双端发布检查

GitHub 托管 Mac 只在正式版本标签上执行。若已在本机构建 Mac 应用和开发包，可在同一标签上手动勾选 `windows_only`，单独验证 Windows 桌面和当前用户安装包。下载同一轮 `desktop-checks` 中的 `contracts/Counterpart.notchmodule`，按下文在本机核验导出结果。

[GitHub Actions](../.github/workflows/verify.yml) 在独立的 macOS 和 Windows 桌面运行以下任务。涉及安装、注册表和模拟系统鼠标的脚本限定在一次性的 GitHub 托管 Windows 环境中。

| 任务 | 验证内容 | 交付或复核 |
| --- | --- | --- |
| `macos` | Swift 规则、七张随附卡片的组合、SDK 独立打包、原生模块安装与跨进程恢复、标准应用归档、真实窗口与隔离粘贴板 | `NotchBase-macOS` 与 `NotchBase-ModuleKit` 内的 ZIP、`NotchBase-AIQuota-macOS` 内的独立模块和各自的校验文件 |
| `windows` | C# 规则、SDK、WPF 桌面截图、标准安装、启动转交、覆盖升级、启动项、卸载、常驻交互、导入共享卡片和原生模块、快捷操作、跨进程文件和文字投放、个人模块示例 | `NotchBase-Windows` 内的安装包、`NotchBase-AIQuota-Windows` 内的独立模块和各自的校验文件。`desktop-checks` 保存测试截图与导出的样例。 |
| `interop` | 用 macOS 的读取器打开 Windows 安装、更新后导出的文件，再导出并读回。反方向由 Swift 核对[实际导出样例](../Tests/Contracts/MacExport.notchmodule)的字节，Windows 解析这份样例并逐项比对。 | 时钟、含换行和特殊字符的文字、HTTPS 链接及身份字段一致。 |

本地复核互通时，将对应的 `desktop-checks` 解压到 `build/desktop-checks`，在本次发布的源码目录运行以下命令。

```bash
swiftc -swift-version 6 Sources/NotchBase/Modules/SharedCard.swift Tests/WindowsExportChecks.swift -o build/check-card
build/check-card build/desktop-checks/contracts/Counterpart.notchmodule
```

手动运行工作流、推送发布分支或版本标签时，下载 Windows 正式版 2.0.0 和 2.0.1，核对各自的 SHA-256 后分别安装并覆盖升级。测试使用合成数据，比对原件、旧暂存列表和自定义布局。完整的 Windows 任务也覆盖新装、同版本覆盖和卸载。

在 [Windows 输入检查](../windows/InputChecks/Program.cs) 中核对首次启动的不透明度、跨进程左击、右击和拖动、顶边唤醒、快捷键、展开后滚轮翻页、收起重开、全屏恢复与旧配置下的摘要点击，以及把长路径的共享卡片和原生模块拖进设置。若进程返回 `77`，表示运行器缺少交互桌面。工作流会记录跳过的检查，请在可交互的桌面补测。发布时只取同一个标签提交的两套标准包、两份独立模块与开发包，个人版示例与桌面检查文件留在测试区。

## 随附模块的独立安装

准备旧宿主源码和 [2.10.0 对应的开发包](SDK-PARITY.md#在仓库根目录复验)。将 [2.2.2](https://github.com/xijuangu/NotchBase/tree/v2.2.2)、[2.6.0](https://github.com/xijuangu/NotchBase/tree/v2.6.0) 和 [2.9.0](https://github.com/xijuangu/NotchBase/tree/v2.9.0) 分别放到 `build/v222`、`build/v260` 和 `build/v290`。在有图形桌面的 Mac 上构建标准版后执行：

```bash
python3 scripts/package_module_kit.py
kit="NotchBase-v$(cat VERSION)-ModuleKit"
unzip -oq "build/release/$kit.zip" -d build/test-kit
./scripts/test_plugin_install.sh "build/test-kit/$kit/macOS" build/v222 build/v260 build/v290 "build/release/$kit.zip"
```

第 4 个参数启用 2.9.0 的旧授权交接和六个迁移模块的完整安装检查。第 5 个参数指定与本次发布一致的开发包，旁边应有同名 `.sha256`。检查源码输入、导出符号、已批准安装的加载、启停和恢复。验证文件与文字时只使用临时目录。Windows 按[本地构建步骤](#windows-本地构建)生成独立包，再运行 WPF 和安装程序检查。

## AI 额度

两端先运行离线检查。使用[共享样本](../Tests/Contracts/ai-quota.json)、隔离设置、受控服务及模拟的命令行进程。自动化只使用合成数据。查询个人账户需要持有人单独授权。

| 平台 | 账户与刷新 | 从开发包独立构建 |
| --- | --- | --- |
| Mac | `./scripts/test_ai_quota.sh` | `./scripts/package_ai_quota.sh "/path/to/ModuleKit/macOS"` |
| Windows | `dotnet run --project windows/QuotaChecks -c Release` | `./windows/Modules/AIQuota/Build.ps1 -Kit 'C:\ModuleKit\Windows'` |

两个构建脚本省略路径时使用仓库内 SDK。发布任务使用解压的开发包。Mac 由 `test_plugin_install.sh` 构建并核对实际加载。Windows 请先完成上面的构建，再运行 `DesktopChecks`。核对新装、旧版布局、移除后经确认导入、重启只保留一个实例、移除独立版与恢复随附版。发布时取出 `NotchBase-AIQuota-macOS` 和 `NotchBase-AIQuota-Windows` 中同名的模块及校验文件。

## 模块开发包

`python3 scripts/package_module_kit.py` 按[固定清单](../scripts/package_module_kit.py)生成 `build/release/NotchBase-v<版本>-ModuleKit.zip` 和同名 `.sha256`。清单收录两端 SDK、示例、打包工具及其依赖的源码。两端在独立目录解压后编译示例，核对日志中的 ZIP 摘要。Mac 用解压后的 `macOS` 子目录作为 `./scripts/test_plugin_install.sh` 的参数。Windows 构建两个版本，再运行桌面、装卸和指针测试。

运行 `python3 Tests/ModuleKitChecks.py` 核验目录、校验文件、示例身份和源码边界。对照 [2.2.2 的原始二进制](../Tests/Compatibility/README.md)，在隔离设置中从旧宿主切换到新宿主。将旧版源码放到 `build/v222` 后，Mac 可以传入第二个目录参数 `./scripts/test_plugin_install.sh SDK build/v222`，Windows 生成示例后运行 `.\Tests\Compatibility\Windows\Run.ps1 -Baseline build/v222`。工作流固定使用旧标签对应的提交。

验证[独立版 AI 额度的跨版本恢复](../Tests/Compatibility/README.md#ai-额度的最早可安装版本)时，Mac 把 `build/v260` 作为第 3 个参数传给 `test_plugin_install.sh`。Windows 另将 [2.7.0 的源码](https://github.com/xijuangu/NotchBase/commit/3c56f17a84d3126ac709541a8ee2c6065862b284)放到 `build/v270`。先用开发包生成 Windows 模块，再给同一条 PowerShell 命令加上 `-QuotaBaseline build/v270`。在 Windows 旧宿主安装 2.8.1 发布的 1.1.0 原件，再检查要求 2.9.0 的新包会提示升级。新宿主复用第 3 页的安装记录并升级独立模块，核对审批、包摘要、所在页和添加账户入口。

### 单独修订已发布的开发指南

同一客户端版本只补文档时，保留原标签、原开发包与校验文件。例如更新 2.8.0 的离线说明后，从包含修订的提交生成带修订号的 ZIP。`VERSION` 继续表示配套客户端版本。

```sh
python3 scripts/package_module_kit.py --revision 2
archive="build/release/NotchBase-v$(cat VERSION)-ModuleKit-r2.zip"
python3 Tests/ModuleKitChecks.py "$archive"
```

核对 ZIP 和校验文件中的文件名一致，去掉顶层目录后与旧包逐项比较。文档修订只允许 README、Skill 和教学资料变化。修改了可执行片段时，可以从对应平台的解压目录验证[通知练习](../SDK/skills/notchbase-module-dev/references/notices.md#给示例加可测试的操作)。`python3 Tests/ModuleGuideChecks.py <平台目录>` 用文档片段编译示例副本，审阅示例和片段后加 `--trust` 可验证进度更新与完成事件的通知条数和四种宽度。向同一 Release 追加新 ZIP 和同名 `.sha256`，复核公开下载后再更新官网、首页、安装指南和 `scripts/check_docs.py` 的默认开发包链接。

### 紧凑通知与自适应布局

[2.10 验收记录](VALIDATION-2.10.md)列出九份迁移源码的独立构建、旧版布局、窗口对照、性能与评审结果。[2.9 验收记录](VALIDATION-2.9.md)覆盖结果提醒、未读、返回摘要和设置入口。[2.6 验收记录](VALIDATION-2.6.md)列出几何对照和压力测试。[Windows 紧凑指示与设置验收](VALIDATION-2.7.md)补充旧模块、新版独立预览、多档缩放和跨进程窗口检查。

开发期间，变更记录用 `## [版本] · 开发中` 标出当前源码版本。首页和安装指南继续指向变更记录中最近一次公开发布。发布前把标题改为带版本链接和日期的正式条目，并一起更新应用、开发包和 SHA-256 的下载地址。`python3 scripts/check_docs.py` 会按相应阶段校验应用、模块和开发包的下载入口。

独立工具从解压后的开发包编译传输助手和[合成通知模块](../Tests/AuthorTools/NoticeProbe)。Mac 用 `./scripts/test_plugin_install.sh` 运行，Windows 用下方的 `Test-Module.ps1`，然后运行桌面回归。检查三档宽度、窄屏约束、单侧文字、六条连续提醒、重启加载和停用撤回。

在有刘海的屏幕和外接显示器上，对照左侧空白、活动进度和完成消息。用同一页面记录标题变化前、中、后的几何、焦点与滚动位置。Windows 还要对照顶边能否点击、普通区域穿透以及计时结束前后的前台窗口。检查 Actions 的原生输入步骤是否有跳过提示，并在验收记录中区分真实桌面、模拟尺寸和未验证的场景。

回归结果提醒时，用同一个模块分别发送进度与结果。核对进度只短暂展示，短结果展示约六秒，长消息可读完一遍，铃铛保留本次运行最近 50 条结果。锁屏后息屏，触发两条结果，先亮屏再解锁。应当只汇总一次，点摘要后两条均未读。开启提示音重试，核对一次摘要只响一次。另用全屏、菜单和拖动暂停长消息，检查解除后从原位置继续。自动化优先使用可控事件，保留测试机的锁屏、声音和显示器设置。

Windows 从面板打开模块设置时，检查任务栏、Alt+Tab 和已有前台窗口。再从主设置打开同一模块，核对父子窗口关系。官方模块与外装示例都按[公开 SDK 验收约定](SDK-PARITY.md)复验。

## Windows 本地构建

在 Windows 11 x64 上准备 .NET 10 SDK、Python 3、PowerShell 7.2 以上和 Inno Setup 6.3 以上。先退出当前应用。在干净的源码目录中使用 PowerShell。

```powershell
python scripts/package_module_kit.py
$name = "NotchBase-v$((Get-Content VERSION -Raw).Trim())-ModuleKit"
Expand-Archive -LiteralPath "build/release/$name.zip" -DestinationPath build/test-kit -Force
$kit = (Resolve-Path "build/test-kit/$name/Windows").Path
$tool = Join-Path $kit 'Module.ps1'
$out = Join-Path $PWD 'build/windows/plugins'
$counter = Join-Path $kit 'Examples/Counter/Counter.cs'
& (Join-Path $kit 'Build-Plugin.ps1') -Source $counter -Author NotchBase -Version 1.0.0 -Output (Join-Path $out 'Counter-v1.notchplugin')
& (Join-Path $kit 'Build-Plugin.ps1') -Source $counter -Author NotchBase -Version 1.1.0 -Output (Join-Path $out 'Counter-v2.notchplugin')
.\windows\Test-Module.ps1 -Kit $kit -Output $out
python scripts/check_bundled_modules.py windows --archive "build/release/$name.zip" --output-dir $out
.\windows\Modules\AIQuota\Build.ps1 -Kit $kit
python Tests/AIQuotaPackageChecks.py Windows-x64
& $tool doctor
& $tool test (Join-Path $kit 'Examples/DropCount') -Trust -InvokeAction clear,clear
foreach ($sample in 'FocusLab', 'LocalStatus', 'DropCount') {
    $folder = Join-Path $kit "Examples/$sample"
    $info = Get-Content (Join-Path $folder 'module.json') -Raw | ConvertFrom-Json
    & $tool test $folder -Trust
    & $tool pack $folder
    $file = "$($info.id)-$($info.version).notchplugin"
    Copy-Item -LiteralPath (Join-Path $folder $file) -Destination (Join-Path $out "$sample.notchplugin")
}
dotnet run --project windows/ExampleChecks -c Release
dotnet run --project windows/LocalStatusChecks -c Release
dotnet run --project windows/QuotaChecks -c Release
dotnet run --project windows/Checks -c Release
dotnet run --project windows/SdkChecks -c Release
dotnet run --project windows/DesktopChecks -c Release
dotnet publish windows/NotchBase -c Release -r win-x64 --self-contained true -o build/windows/publish
.\windows\Installer\Build.ps1
```

[Build.ps1](../windows/Installer/Build.ps1) 核对 PE 的标准版标记、版本、x64 运行时和文件清单，收集 MIT 与 .NET 许可，再调用 Inno Setup。安装包与同名 `.sha256` 写入 `build/release/`。校验方法见 [Windows 安装指南](WINDOWS.md#安装与升级)。仅核对发布目录可加 `-ValidateOnly`。编译器路径可用 `-Compiler` 指定。

`windows/Checks` 使用纯 .NET 规则，可在 Mac 或 Windows 上运行。WPF 界面、运行时行为和当前用户安装流程在 Windows 验证。`windows/Build-Personal.ps1 -Example` 在独立目录编译「随手计数」。托管桌面会启动这份个人构建，两次点击之间重启应用，核对计数从 1 变为 2，并验证标准版打包器拒绝它。

## macOS 本地构建

准备 macOS 14 或以上、Swift 6、macOS SDK、Git 和 Python 3。首次构建会获取 DynamicNotchKit 1.1.0，固定提交为 `cd0b3e52d537db115ad3a9d89601f20e0bee8d27`。在仓库根目录依次执行以下命令。

```bash
./scripts/test.sh
./scripts/test_extras.sh
./scripts/test_ai_quota.sh
./scripts/build_app.sh
./scripts/test_plugin_install.sh
python3 Tests/AIQuotaPackageChecks.py macOS-arm64
./scripts/test_file_drop.sh
./scripts/test_panel.sh
./scripts/test_panel_performance.sh
./scripts/benchmark.sh
```

| 脚本 | 覆盖范围 |
| --- | --- |
| `test.sh` | 分页、手势、选屏、模块生命周期、投放、暂存恢复、共享卡片和 Swift 自动注册。日历和常用入口的终端测试使用系统服务替身。 |
| `test_sdk.sh` | 已包含在 `test.sh` 中。独立编译 SDK、字符统计、随手计数和调用方。 |
| `test_plugin_install.sh` | 校验标准版导出的 SDK 符号，分进程验证安装、更新、启用、安全模式、移除及重启。[完整迁移命令](#随附模块的独立安装)另需传入旧版源码。 |
| `test_ai_quota.sh` | 核对四种连接方式、断开、账户轮播、提醒和到期处理。加 `--render` 在本机图形会话用合成数据渲染卡片与设置。 |
| `test_extras.sh` | 七张随附卡片的组合测试，覆盖注册、移除、重启、重新添加、快捷操作、投放和停用清理。 |
| `build_app.sh` | 生成标准版 `build/NotchBase.app`。完整 Xcode 优先使用 SwiftPM，命令行工具使用 `swiftc`。用 `NOTCHBASE_BUILD=swiftpm` 或 `NOTCHBASE_BUILD=swiftc` 指定构建方式，实际结果见 `build/build-method`。 |
| `test_file_drop.sh` | 用独立拖动粘贴板和模拟拖动信息验证窗口层级、延迟松手、移动请求、自投、重复回调、类型变化和文本大小限制。 |
| `test_panel.sh` | 验证日历切日与编辑窗口、常用入口分页、页面分组与预览、图钉、面板缩放与收起保护、换屏、拖出穿透和快速开合。 |
| `test_panel_performance.sh` | 独立载入 0、1、6、12 个原生模块与两种十卡布局，分别测可见、隐藏、停用和百轮开合。 |
| `benchmark.sh` | 在无界面进程中测量 CPU 与内存、文件中转两张卡片，见[性能基线](#性能基线)。 |

运行两个窗口测试需要已登录的图形会话。先完成标准版构建，测试期间保持链接库稳定。用[人工验收](#人工验收与发布)补充真实跨应用拖放和系统日历写入。

测试个人模块时，再执行 `./scripts/build_app.sh --local`，产物为 `build/local/NotchBase.app`。个人版与标准版共享偏好和暂存列表。切换前保存正在编辑的内容，退出旧实例。详见[构建边界](ARCHITECTURE.md#构建边界)。

## macOS 离线打包

```bash
./scripts/package_release.sh
python3 Tests/ReleaseChecks.py
(cd build/release && shasum -a 256 -c NotchBase-v2.8.0-macOS-arm64-adhoc.zip.sha256)
```

校验命令以 2.8.0 的 Apple Silicon 构建为例，执行时按实际版本与架构替换文件名。脚本检查标准构建的签名、版本、图标、资源、许可和源码摘要，读取应用架构后生成 ZIP 与同名 `.sha256` 文件。

- **构建输入**　[build_manifest.py](../scripts/build_manifest.py) 汇总宿主和 SDK 源码、根清单、应用元数据、权限、图标及构建脚本，摘要写入 `Contents/Resources/Source.sha256`。改动这些输入后重新构建。
- **交付文件**　选用 `build/release/` 下的 ZIP 和校验文件。ZIP 包含标准应用、`SharedCards/` 下的三张示例卡片、`LICENSE`、`NOTICE` 和 `THIRD_PARTY_NOTICES.txt`。每次重签或重新封装后都用最终 ZIP 的 SHA-256。
- **临时签名检查**　[ReleaseChecks.py](../Tests/ReleaseChecks.py) 逐项比对归档清单和内容，检查签名、七张随附卡片、共享卡片导入、日历权限和个人构建隔离。它在临时副本上验证强化运行时与权限回读。正式签名包由下节的公证脚本验证。

## Developer ID 签名与 Apple 公证

本地测试使用临时签名。切换到 Developer ID 前，需在开启强化运行时的分发副本上复测第三方原生模块的加载策略，单独验证签名、公证和模块兼容性。准备经 Apple 公证的下载包时，先完成离线检查，再配置 Developer ID。`--notarize` 会将标准应用的副本提交给 Apple，GitHub 发布由维护者单独执行。

### 第一次配置

1. 在 [Apple Developer 账户](https://developer.apple.com/account/) 的 **Membership details** 中确认团队、会员状态和 Team ID。新团队可参考 [Apple Developer Program 注册说明](https://developer.apple.com/cn/help/account/membership/program-enrollment/)。
2. 执行 `./scripts/check_signing.sh` 检查本机工具和有效签名身份数量。已有带私钥的 Developer ID Application 证书时，直接配置公证凭据。
3. 申请新证书时，在「钥匙串访问 → 证书助理 → 从证书颁发机构请求证书」填写邮箱和常用名称，CA 邮箱留空，存储到磁盘。在 [Certificates](https://developer.apple.com/account/resources/certificates/list) 中选择 **Developer ID Application**，上传 `.certSigningRequest`，在生成请求的 Mac 上安装返回的 `.cer`。展开「我的证书」确认配套私钥，再次执行预检。详见 Apple 的 [CSR 步骤](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request/)和 [Developer ID 证书说明](https://developer.apple.com/help/account/certificates/create-developer-id-certificates/)。
4. 使用 Apple 账户公证时，按 [Apple 说明](https://support.apple.com/zh-cn/102654)生成 App 专用密码。通过以下交互命令输入账户、Team ID 和 App 专用密码，将凭据保存到本机钥匙串。已有配置可直接复用，详见 [Apple 公证流程](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)。

```bash
xcrun notarytool store-credentials NotchBase-notary
```

只有一个有效签名身份时脚本会自动选择。多个身份时，用 `NOTCHBASE_SIGN_IDENTITY` 指定证书全名，重名时使用 40 位 SHA-1 指纹。使用其他钥匙串配置时，将 `NOTCHBASE_NOTARY_PROFILE` 设为对应名称。公证凭据会在提交时验证。

### 提交标准版

```bash
./scripts/check_signing.sh
./scripts/package_release.sh --notarize
(cd build/release && shasum -a 256 -c NotchBase-v2.8.0-macOS-arm64-notarized.zip.sha256)
```

1. 脚本核对标准构建并复制到项目内的临时目录。在副本上启用强化运行时，按 [NotchBase.entitlements](../App/NotchBase.entitlements) 声明日历能力，使用时间戳正式签名，再执行 `codesign --verify --deep --strict`。
2. 上传临时 ZIP，等待 `notarytool` 返回 `Accepted`。遇到错误时，保留提交编号，执行 `xcrun notarytool log <提交编号> --keychain-profile "${NOTCHBASE_NOTARY_PROFILE:-NotchBase-notary}"` 查询原因。
3. 对签名副本装订并验证票据，再次归档。解压后复查签名、权限、票据、系统执行评估、文件差异和构建摘要。
4. 确认脚本成功退出，按本次输出路径取用 `build/release/` 中的 `-notarized.zip` 和 SHA-256。若本次提交失败，目录中可能仍有上次的同名文件。

## 性能基线

[2.5.0 验收记录](VALIDATION-2.5.md)对照[2.3.0](VALIDATION-2.3.md)，分别列出完整标准应用、外装模块及窗口反复开合的结果。比较时保留设备、版本、预热、采样时长及干扰因素。

**Windows**　[标准应用采样](../windows/InputChecks/FullAppProbe.cs)在托管桌面上运行自包含标准版，查看日志中的 `PASS PERF` 行可核对六种配置。[外装模块测试](../windows/InputChecks/NativeWorkload.cs)通过同一个应用导入独立的示例包，核对授权、页面、可点击位置和每页的进度条数量，再按模块数分别记录紧凑和展开开销。五页场景先在末页按钮上连续观察两段，再移到卡片标题。检查窗口和定时器时，完成上文的编译后单独启动桌面测试进程。

```powershell
dotnet build windows/PerformanceFixtures -c Release -o build/windows/performance
$env:NOTCHBASE_PERFORMANCE = '1'
try { dotnet run --project windows/DesktopChecks -c Release }
finally { Remove-Item Env:NOTCHBASE_PERFORMANCE }
```

在 `kind` 为 `notices` 的两行中对照 `startup` 和 `warm`。前者在新进程中测量，后者在模块开合测试结束后用新的临时配置重测。两轮各播放 250 条提醒，原位更新 5,000 次。分别检查暂停、播放和清空后的 CPU 时间与内存，结合同进程的隐藏样本判断启动开销。用 `NOTCHBASE_PERFORMANCE_IDLE_SECONDS` 调整空闲采样秒数。

**Mac 标准应用**　使用签名有效的标准版目录，光标远离屏幕顶部。下例按顺序测试六种设置，每种预热两秒，记录三段五秒样本。第三个参数后可再指定 `empty`、`default`、`hidden`、`compact-1`、`compact-2`、`expanded` 中的一项。

```sh
mkdir -p build/checks
swiftc -swift-version 6 -O Tests/FullAppProbe.swift -o build/checks/full-app
build/checks/full-app build/NotchBase.app 5 3
```

对比两个版本时，用 `xcrun vtool -show-build build/NotchBase.app/Contents/MacOS/NotchBase` 记录链接的 SDK。先用相同的构建环境按旧、新、新、旧的顺序测量。若之前对照的构建环境不同，可再用第二套环境构建这两个版本，分别比较同一环境下的 CPU 时间、RSS 和中断唤醒次数。

**Mac 外装模块**　运行 `./scripts/test_full_app_performance.sh build/NotchBase.app 5 1`，参数依次是标准版、每段秒数和重复段数。脚本编译 12 个带计数器的测试包。每组用临时目录和临时标识启动标准版副本，等待窗口出现后预热两秒。用 `READY` 查看窗口出现的时刻，用 `PERF native` 查看可见数量、CPU、内存和唤醒。另用 `./scripts/test_panel_performance.sh 100 2` 在真实窗口中记录布局、视图创建和开合耗时。

**长时间观察**　在独立桌面上运行 `build/checks/full-app build/NotchBase.app 300 288 hidden` 可按五分钟间隔观察 24 小时。窗口脚本支持 `./scripts/test_panel_performance.sh 1000 60`。Windows 可用环境变量 `NOTCHBASE_PERFORMANCE_IDLE_SECONDS` 延长各静置场景的采样时间。单列开合次数、内存趋势、更新次数和唤醒后的行为。机器休眠、人工操作和屏幕变化需单独标记。

**macOS**　[性能探针](../Tests/PerformanceProbe.swift) 独立运行 CPU 与内存、文件中转两张卡片，使用临时目录并关闭文件列表恢复，以测量内存中的路径去重和投放路由。下面是 2.0.0 在 Apple Silicon、macOS 26.7、Swift 6.3.3、`-O` 下的一次记录。CPU 时间为进程在观察区间消耗的用户和系统时间之和。RSS 包含 Swift 运行时，发布次数来自监控模块的采样快照。

| 阶段 | 观察时长（秒） | CPU 时间（秒） | RSS 起止（MiB） | 发布次数 |
| --- | ---: | ---: | ---: | ---: |
| 全部停用 | 2.127 | 0.000369 | 9.30 → 9.48 | 0 |
| 启用但隐藏 | 2.128 | 0.000205 | 9.58 → 9.61 | 0 |
| 两张可见 | 2.130 | 0.001060 | 9.81 → 9.86 | 3 |
| 收起后 | 2.133 | 0.000342 | 9.86 → 9.89 | 0 |

同次测试中，投放目标选择 10,000 次用时 11.631 ms，2,000 个合成文件地址去重为 1,000 条并清空用时 6.312 ms。两项均在内存中执行，预热一次后取 7 轮中位数。

回归检查关注三个结果。隐藏和停用时采样发布为零，可见时持续更新，收起后采样任务停止。评估七张卡片的整体资源占用、暂存写盘、长期能耗、动画帧率和访达拖动延迟时，请在目标设备上运行完整应用并单独记录。

## 人工验收与发布

使用独立测试环境，准备可丢弃的文件、文字和日程。记录系统版本、架构、显示器和缩放比例。下表适用于两端的共同操作，涉及系统日历和访达的部分在 Mac 验证。

### Windows 实机复核

[2.5.1 的 Windows 交互验证](VALIDATION-2.5.1.md)记录了跨进程输入、升级配置和设置窗口的对照结果。以下步骤用于补充实体设备与日常应用的检查。

1. 在干净的普通账户启动。最大化浏览器，灵动岛常驻不透明度为 70%，指针经过降至 15%。直接点击、右键和拖动下方的标签页，再把窗口拖到顶边验证系统贴靠。移开后重新在顶边中央停留 400 ms，应展开面板。移出 250 ms 后开始收起，立即可以操作下方窗口。
2. 分别在隐藏和常驻模式收起长面板，中途重新展开一次。确认内容跟随边界退出、没有闪回旧页，原窗口能接收输入。开启「减少动态效果」复查即时收起。
3. 拖动两个不透明度滑块，用方向键微调，重启后核对数值。关闭穿透，选择并排两项，核对摘要点击定位、整岛悬停、启停恢复。升级时检查原有常驻、悬停、隐藏和延迟。
   - 分别在常驻和隐藏时检查四个顶边选项。点击展开只占用屏幕顶边中央的窄条。仅托盘时左键切换、右键打开快捷操作。
   - 录制全局快捷键，试用第二个应用已占用的组合，原组合应仍可用。重启复查后清除。验证穿透时计时完成和模块请求不会打断拖动。
4. 启动短计时，锁屏或睡眠后恢复，核对完成提醒和重置。用常用入口打开项目目录，验证 Windows Terminal 和 PowerShell 的工作目录。
5. 把共享卡片拖到设置列表，取消后再次导入，换页并导出，再用 Mac 打开。用同前缀的长路径文件核对导入的是所选卡片。若有外接屏，在 100% 和 150% 缩放间换屏。
6. 从两个旧版本分别升级，在通用设置打开旧版暂存文件夹，核对原文和文件路径。新用户看到四张随附卡片，旧布局中被移除的常用入口应继续保持移除。
7. 在副屏设置窗口预览长页，再点原按钮结束。关闭穿透后检查短按与稍长按倒计时都打开计时页，同一屏幕退出全屏后常驻岛重新出现。将常用入口每页项数从 1 调到 10，逐一检查末页翻页按钮的位置。

### 页面、模块和升级

| 场景 | 核对结果 |
| --- | --- |
| 首次启动 | Windows 一页显示 CPU 与内存、专注计时、常用入口和 AI 额度。Mac 第 1 页为 CPU 与内存、文件中转、文字暂存，第 2 页为专注计时、常用入口、AI 额度，第 3 页为日历日程。 |
| AI 额度 | 新装时点「添加账户」。用[免密钥样例](AI-QUOTA.md#接入自己的接口)核对 36%、手动刷新和紧凑指示。断开后查看空状态。移除随附版，再导入独立包，核对只出现一张卡片。 |
| 升级 | 保留用户的分页、顺序、开关、移除记录和模块偏好。Windows 另测当前用户覆盖安装、保留数据卸载和明确清理后重装。 |
| 分组与预览 | 新增空页并移入模块，组内排序只影响本页。再次点同页结束预览。原先固定的面板回到原页，其余面板收起。记住的浏览页保持原样。 |
| Mac 暂存恢复 | 文件路径与已保存文字默认随重启恢复。分别关闭恢复并重启，核对开关仍关闭。重置默认值会保存当前列表，移除后重新添加得到空列表。检查未保存草稿的退出提示。 |
| Mac 文件与文字 | 从访达拖入单项、多项、文件夹，取消后再拖出。图标在面板上方，松手交付一次，取消保留条目和原件。检查文字的拖入、编辑、复制和清空。 |
| 常用入口 | 用含中文、空格和引号的路径，分别验证文件夹和普通文件所在目录。核对 iTerm2 和 macOS 终端打开的路径、应用缺失提示与普通点击行为。 |
| 日历日程 | 检查连接前、拒绝和撤销权限时的月历。反复切换有多条日程和空白的相邻日期，检查背景与边框。验证新建、编辑、跨日全天、放弃草稿与确认删除。另查只读、重复、邀请日程和编辑期间的外部变更。 |
| 专注计时 | 分别设置专注和休息的时分秒，核对暂停、收起后到期及按圆圈箭头恢复上次类型与时长。 |
| 显示与交互 | 按[显示器清单](DISPLAYS.md)检查混合缩放、唤醒、热插拔和全屏。另测长短页切换、减弱动态效果和键盘操作。 |
| 原生模块 | 使用开发包打出的计数器，检查取消、勾选信任、选择页面、停用更新、移走原件后重启和移除。 |
| 共享卡片 | 从访达打开示例，检查预览、取消、导入、更新、导出和移除。核对原文件可以再次导入。 |

发布前确认版本、构建号、更新记录、提交身份、第三方许可和个人源码隔离。对已验证的发布提交打附注标签。发布页注明架构、系统要求、签名、公证、SHA-256、实测范围和待验项。最后从下载地址取回文件，用随附的校验文件复核。
