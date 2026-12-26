# 参与 NotchBase

先从一个用户操作出发，写明期望结果和验证方法。涉及拖放、存储或扩展时，同时考虑取消、重新启动和旧版升级。提交围绕一件事组织。修改行为时附上能重现问题的测试，界面改动附相同状态的前后截图。

从 [GitHub Issues](https://github.com/xijuangu/NotchBase/issues) 领取独立可验收的任务。参考[工单约定](docs/agents/issue-tracker.md)、[术语](CONTEXT.md)和[架构决策](docs/agents/domain.md)。先用公开入口重现用户观察到的行为，再提交实现与验证结果。公开材料统一采用合成样本。

## 代码放在哪里

| 要改什么 | 目录 | 从哪个入口验证 |
| --- | --- | --- |
| macOS 客户端 | `Sources/NotchBase/`、`App/` | `./scripts/test.sh`、`./scripts/build_app.sh` |
| Windows 的模块规则、布局和本地数据 | `windows/Core/` | `dotnet run --project windows/Checks -c Release` |
| Windows 窗口、交互和安装 | `windows/NotchBase/`、`windows/Installer/` | Windows 桌面检查和安装测试 |
| AI 额度 | `Sources/NotchBase/AIQuota/`、`windows/NotchBase/AIQuota/` | `./scripts/test_ai_quota.sh`、`dotnet run --project windows/QuotaChecks -c Release`，共用[合成样本](Tests/Contracts/ai-quota.json) |
| 共享卡片 | `Examples/SharedCards/`、`Tests/Contracts/` | 用同一组文件检查两端的读取和拒绝结果 |
| 原生扩展 | `SDK/`、`windows/SDK/` | 从[独立开发包](docs/NATIVE-MODULES.md)编译示例，导入标准版，再验证个人版兼容 |

## 贡献和评审官方模块

所有新增或重写的官方模块，包括随标准版交付的模块，只依赖公开 SDK 和平台公开接口。先从解压的开发包独立构建同一份模块源码。遇到缺口，先用外装示例复现并补齐 SDK、旧包兼容检查、示例和文档，再让官方模块使用。底座保留安装、窗口和通知管理。评审时检查条件编译、宿主专用调用和按模块标识放行的功能。

在[随附模块清单和验收步骤](docs/SDK-PARITY.md)登记来源和迁移范围。在仓库根目录按平台运行 `python3 scripts/check_bundled_modules.py macos` 或 `python scripts/check_bundled_modules.py windows`。提交时附开发包版本、独立构建结果及标准版实测范围。旧模块沿用清单里列出的现有行为，新增能力同样走公开入口。

## 如何判断改动有效

在仓库根目录运行 `python3 scripts/check.py --plan` 预览本次需要的检查，去掉 `--plan` 即可执行。默认检查工作区，包含暂存、未暂存和新增的文件。要连同分支上的提交一起检查，运行 `python3 scripts/check.py --base origin/main`。Windows 上可用 `python` 调用同一脚本。

文档改动只核对版本、链接和下载入口。改动随包 Skill 时还会核对离线开发包。Mac 改动在本机验证，在 PR 里写明运行的命令和结果。GitHub 的 Mac 任务只在正式版本标签上执行。Mac 也可用 .NET 10 交叉编译 Windows 应用。涉及系统交互时，在对应平台复核实际操作。详见[按改动选择检查](docs/RELEASING.md#按改动选择检查)。

- 布局从首次打开、移动模块、收起和恢复配置验证。面板缩小时背景紧跟内容，指针有时间回到卡片。
- Windows 跟踪隐藏、常驻、切换与关闭中的重开，检查不透明度和升级时旧数据保留。
- macOS 暂存从接收、拖出、取消、重启和清空验证。测试只使用临时文件和隔离设置，保留原件。
- 计时通过可控时间验证暂停、到期、重置与休眠后恢复。隐藏的卡片按需停止刷新。
- 共享格式通过公开示例、异常输入、预览、升级和导出验证。原生模块覆盖确认前零执行、更新失败保留旧版、停用、安全模式及原文件移走后的重启恢复。
- 发布从干净的提交构建，验证应用标识、版本、许可、包内文件、安装结果和下载校验值。将真实机器上的测试和自动化覆盖分开记录。
- 独立工具从空目录解压开发包。用喝水计数核验重启和升级，用轻计时核验隐藏与唤醒，用本地状态核验零值、过期与错误恢复。用投放计数验证目标、取消和清除操作。[测试与发布](docs/RELEASING.md)列出桌面和跨版本命令。

## 合并和版本

主分支保持可发布。功能在短期分支上开发，按可验证的改动提交。提交前检查 `git diff --check` 和将要公开的文件。每个平台的窗口代码负责系统交互，模块规则通过明确的输入和输出测试。保留已发布格式的兼容样例，改变持久化格式先提供迁移用例。

`VERSION` 使用主版本、次版本、补丁版本。发布标签为 `v<版本>`。更新应用版本、变更记录、面向用户的说明和开发文档。个人构建、用户数据、机器路径和证书始终留在本地。详见[发布指南](docs/RELEASING.md)。
