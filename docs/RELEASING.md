# 测试与发布

[首页](../README.md) · [架构](ARCHITECTURE.md) · [模块指南](MODULES.md) · [路线图](ROADMAP.md)

## 构建与测试

从不含个人源码的全新检出开始。准备 Swift 6、macOS SDK、Git 和 Python 3。首次构建会拉取 DynamicNotchKit 1.1.0。

```bash
./scripts/test.sh
./scripts/build_app.sh
./scripts/test_file_drop.sh
./scripts/test_panel.sh
```

| 脚本 | 覆盖范围 |
| --- | --- |
| `test.sh` | 两个基础模块的默认状态、显式开关、空注册表、生命周期、排序分页、独立配置、投放路由、文件地址过滤和动效策略。使用隔离偏好与测试模块。 |
| `build_app.sh` | 标准版输出到 `build/`。完整 Xcode 环境优先 SwiftPM，只有 Command Line Tools 时直接调用 Swift 编译器。可用 `NOTCHBASE_BUILD=swiftpm` 或 `NOTCHBASE_BUILD=swiftc` 指定路径。 |
| `test_file_drop.sh` | 通过独立粘贴板和模拟拖动信息检查系统窗口层级、延迟松手、取消和重复回调。 |
| `test_panel.sh` | 复用已构建的窗口库，短暂显示独立窗口。用文件中转卡片检查单项与批量命中、拖出穿透、分页高度、快速开合和中途重开。 |

最后两项需要已登录的 macOS 图形会话。测试不会合成系统鼠标事件。标准版和个人版的源文件范围、条件编译与产物目录见[构建边界](ARCHITECTURE.md#构建边界)。

## 手动验收

1. 用新偏好验证标准版初次展开显示「CPU 与内存」和「文件中转」。检查两者独立设置。分别关闭、重启，确认选择保留。全部关闭时应有空态指引，拖文件经过刘海不应出现投放提示。
2. 用 `--example-module --settings` 启动，启用最小开发样例，检查排序分页、两侧指示和偏好恢复。连续开合后无残留窗口，面板外的点击正常抵达原应用。
3. 重新启用「文件中转」，验证真实跨应用拖动。在访达中测试单项、多项、文件夹、移出、Esc 取消和拖出复制。确认图标显示在岛上方，松手只交付一次，原件保留。
4. 有条件时覆盖无刘海屏幕、不同缩放、全屏空间、外接屏热插拔和减弱动态效果。记录实际测过的机器与工具链。性能比较应区分关闭全部模块和启用两个基础模块两种情况。

## 打包与发布

核对 `App/Info.plist` 的版本和构建号，以及 `AppEnvironment.swift` 的版本回退值。检查暂存文件、提交历史、截图、作者邮箱和日志。确保个人模块、它们的测试与依赖缓存均未纳入版本管理，展示截图标明来源和发布边界。

```bash
./scripts/package_release.sh
cd build/release
shasum -a 256 -c NotchBase-v0.3.2-macOS-arm64.zip.sha256
```

脚本只读取 `build/NotchBase.app`，检查 Info.plist，校验签名并复查解压后的应用。个人构建带有单独的标记，不能直接替换标准应用参与打包。ZIP 包含带两个基础模块的应用、`LICENSE`、`NOTICE` 和 `THIRD_PARTY_NOTICES.txt`。校验值针对具体下载件，重新打包后需重新生成。

发布时使用指向实际验证提交的附注标签 `v<版本>`。在 GitHub Release 标明平台、架构、签名与公证状态、校验值和测试范围。上传后从公开地址重新下载核对。
