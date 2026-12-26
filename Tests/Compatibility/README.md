# 2.2.2 二进制回归样本

两份文件都来自 [2.2.2 Module Kit](https://github.com/xijuangu/NotchBase/releases/tag/v2.2.2) 的公开 Counter 示例，作者为 NotchBase，模块版本为 1.0.0。开发包 SHA-256 为 `ecb7a7855a8c202751d0edb54ec1e2bb08740d6965192b98a52d6769c21ab7e6`。

- Mac 样本由 Apple Swift 6.3.3 在 arm64 上执行 `bash build_plugin.sh --example` 生成，使用本机临时签名。
- Windows 样本使用 .NET SDK 10.0.405，按当时 Build-Plugin.ps1 的项目模板交叉编译原始 Module.cs、Counter.cs 和打包工具，输出 Any CPU 的 WPF 程序集。

运行 `python3 Tests/Compatibility/verify.py` 核对整包及内容。macOS 安装测试在新进程中覆盖安装、重开、更新、停启、安全模式与移除。Windows 桌面测试用旧包安装后升级到新包，输入测试在标准应用重启后再次点击旧包。保留这两份原件，新增对照时使用新目录或新文件名。编译器、构建路径及签名时间可能影响重编译结果。

## 2.6.0 的 Windows 尺寸回调

`Transfer-260-Windows.notchplugin` 来自标签 [v2.6.0](https://github.com/xijuangu/NotchBase/tree/v2.6.0) 的「传输助手」。在该标签执行 `python3 scripts/package_module_kit.py`，开发包的 SHA-256 为 `cb20257283125e3ea875bc624451a953a8f069b89d047f869dbda920e309dfdd`。解压后进入 Windows 目录，以 .NET SDK 10.0.405 执行 `.\Module.ps1 pack .\Examples\Transfer`。

Windows 桌面检查给旧包和本次构建的模块分别创建临时配置，核对同一组尺寸回调、并排指示、下载进度和通知结束后恢复的百分比。旧包保留发布时的 SDK 类型引用，校验值收录在 [verify.py](verify.py)。

## AI 额度的最早可安装版本

从本次发布的开发包构建[独立模块](../../docs/RELEASING.md#ai-额度)。在隔离的旧宿主里核对预览和授权，把安装记录交给带随附版的新宿主。升级后保留选定页面、独立包身份和设置入口。只出现一份模块。

- Mac 把 [v2.6.0](https://github.com/xijuangu/NotchBase/tree/v2.6.0) 源码放到 `build/v260`，使用下面的 2.2.2 基线，运行 `./scripts/test_plugin_install.sh SDK build/v222 build/v260`。移动下载原件后，候选版从已安装副本恢复并提供切回随附版的入口。
- Windows 把 [2.7.0 源码](https://github.com/xijuangu/NotchBase/tree/3c56f17a84d3126ac709541a8ee2c6065862b284)放到 `build/v270`。[2.8.1 发布页](https://github.com/xijuangu/NotchBase/releases/tag/v2.8.1)中的 `NotchBase-AIQuota-v1.1.0-Windows-x64.notchplugin` 原件保存在 `AIQuota-281-Windows.notchplugin`。先核对 `verify.py` 的 SHA-256。生成下文的示例和新的 AI 额度独立包后，运行 `./Tests/Compatibility/Windows/Run.ps1 -Baseline build/v222 -QuotaBaseline build/v270`，让 2.7.0 安装原版并检查要求 2.9.0 的新包会在加载前被挡下。在原版设置窗口添加无密钥的合成账户并选择手动刷新。新宿主接手原审批后更新到 1.2.0，停用、重启再启用，核对第 3 页的账户名、刷新方式、模块状态和包摘要。

## 跨版本交接

在 `build/v222` 准备标签 `v2.2.2` 的源码。CI 固定到该标签解析出的提交 `d5c2cf1b025258c2e3978c44fd351029b45152b1`。两个独立进程分别编译并引用各自的 SDK 与标准宿主，共用同一份临时配置。

- Mac 执行 `./scripts/test_plugin_install.sh SDK build/v222`。旧宿主安装计数器，保存第三页、步长 10 与停用状态。新宿主重新启用并检查实际增加量。
- Windows 先按[构建说明](../../docs/RELEASING.md#windows-本地构建)生成示例，再运行 `./Tests/Compatibility/Windows/Run.ps1 -Baseline build/v222`。通过 WPF 选页和授权，在用户数据目录的测试替身中保留开关、目标与计数，换新版宿主后继续点击。
- 两个旧宿主都尝试安装依赖新接口的「轻计时」。核对限制提示、旧包可用性、授权和备份。新宿主还需直接安装冻结样本，核对两条路径上的安装记录。

## 来源与版本窗口

每一列都用相同的示例状态比较两个宿主。Mac 的工作表测试使用启用后的「随手计数」1.1.0，Windows 在升级测试中使用第 3 页的 1.0.0，当前计数 2、目标 12。2.3.0 窗口增加最近一次正常加载的版本与「复制诊断」。Windows 同时沿用原包中的计算器图标。

| 宿主 | macOS | Windows |
| --- | --- | --- |
| 2.2.2 | ![Mac 已安装模块详情](Screens/macOS-222.png) | ![Windows 已安装模块详情](Screens/Windows-222.png) |
| 2.3.0 | ![Mac 版本与诊断](Screens/macOS-230.png) | ![Windows 版本与诊断](Screens/Windows-230.png) |
