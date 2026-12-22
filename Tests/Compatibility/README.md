# 2.2.2 二进制回归样本

两份文件都来自 [2.2.2 Module Kit](https://github.com/xijuangu/NotchBase/releases/tag/v2.2.2) 的公开 Counter 示例，作者为 NotchBase，模块版本为 1.0.0。开发包 SHA-256 为 `ecb7a7855a8c202751d0edb54ec1e2bb08740d6965192b98a52d6769c21ab7e6`。

- Mac 样本由 Apple Swift 6.3.3 在 arm64 上执行 `bash build_plugin.sh --example` 生成，使用本机临时签名。
- Windows 样本使用 .NET SDK 10.0.405，按当时 Build-Plugin.ps1 的项目模板交叉编译原始 Module.cs、Counter.cs 和打包工具，输出 Any CPU 的 WPF 程序集。

运行 `python3 Tests/Compatibility/verify.py` 核对整包及内容。macOS 安装测试在新进程中覆盖安装、重开、更新、停启、安全模式与移除。Windows 桌面测试用旧包安装后升级到新包，输入测试在标准应用重启后再次点击旧包。保留这两份原件，新增对照时使用新目录或新文件名。编译器、构建路径及签名时间可能影响重编译结果。

## 跨版本交接

在 `build/v222` 准备标签 `v2.2.2` 的源码。CI 固定到该标签解析出的提交 `d5c2cf1b025258c2e3978c44fd351029b45152b1`。两个独立进程分别编译并引用各自的 SDK 与标准宿主，共用同一份临时配置。

- Mac 执行 `./scripts/test_plugin_install.sh SDK build/v222`。旧宿主安装计数器，保存第三页、步长 10 与停用状态。新宿主重新启用并检查实际增加量。
- Windows 先按[构建说明](../../docs/RELEASING.md#windows-本地构建)生成示例，再运行 `./Tests/Compatibility/Windows/Run.ps1 -Baseline build/v222`。通过 WPF 选页和授权，在用户数据目录的测试替身中保留开关、目标与计数，换新版宿主后继续点击。
- 两个旧宿主都尝试安装依赖新接口的「轻计时」。核对限制提示、旧包可用性、授权和备份。新宿主还需直接安装冻结样本，核对两条路径上的安装记录。
