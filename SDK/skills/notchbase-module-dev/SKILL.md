---
name: notchbase-module-dev
description: 使用 NotchBase 2.6 模块开发包创建、修改、检查和打包 macOS 或 Windows 原生模块。适用于为标准版制作可导入的 .notchplugin、验证升级和处理原生模块的展示问题。
---

# NotchBase 原生模块

找到用户给出的 Module Kit，核对根目录的 VERSION 和 README。这个技能随 2.7.0 开发包提供。若请求只涉及文字、链接或世界时钟，先说明现有共享卡片能否覆盖，尊重用户选定的交付格式。

在目标平台的开发包目录工作，项目用独立目录保存。在已有项目上改动时保留标识、署名和用户数据，先读模块源码和 module.json。新项目可用以下入口生成并检查。

紧凑通知和自适应布局可参考平台目录的 Examples/Transfer。按实际需求在 capabilities 声明 compactNotices 或 moduleLayout，minimumHostVersion 从 2.6.0 开始。更新卡片后再发提醒，进度复用句柄，完成或失败单独发送。在主线程使用本次启用的上下文。布局只申报理想尺寸，按宿主给出的实际宽高重排。用 test 查看三档和窄屏的分配，用 dev 核对连续显示、标题、减弱动态效果以及 Mac 刘海分侧。

Windows 常驻指示参考 Examples/Quota。简单文字用 SetCompactText。分别展示名称、数值、进度和图标时，通过 ICompactIndicatorHost 提交 CompactIndicator，minimumHostVersion 填 2.7.0。高频变化用 Fixed 或 Flexible 保持宽度稳定，只有实现 IModuleLayoutProvider 时才声明 moduleLayout。用 dev 对照单个和并排两侧，运行 test 核对三种位置的分配。

## Mac

在 macOS 目录执行，使用 Apple 芯片、macOS 14 及以上、Swift 6 与 Python 3。

```sh
python3 module.py doctor
python3 module.py init ../MyModule --id dev.example.note --title 速记 --author Example
python3 module.py check ../MyModule
python3 module.py test ../MyModule --trust
python3 module.py pack ../MyModule
```

修改 Module.swift。核对 Sources/NotchBaseSDK 下的 ModuleAPI.swift 和 ModuleUI.swift。用 ConfigurableModule 表达偏好，把计数等业务数据单独按模块 ID 存储。停用时取消任务，隐藏时暂停逐秒刷新。到期可通过弱引用的 ModuleHost 请求短暂展示，保留宿主拒绝时的完成状态。

需要键盘输入时，先读开发包 README 里的「在 Mac 的卡片上输入文字」。在 `ModuleActionProviding` 注册操作。展开卡片的按钮用 `@Environment(ModuleAction.perform) private var perform`，调用 `perform("edit")`。在对应操作中同步调用 `host?.presentEditor` 并处理返回值。用 `test ../MyModule --trust --action edit` 尝试操作，随后用 `dev` 分别点击卡片和菜单，验证保存及取消。

## Windows

在 Windows 目录执行，使用 Windows 11 x64、.NET 10 SDK 和 PowerShell。

```powershell
.\Module.ps1 doctor
.\Module.ps1 init ..\MyModule -Id dev.example.note -Title 速记 -Author Example
.\Module.ps1 check ..\MyModule
.\Module.ps1 test ..\MyModule -Trust
.\Module.ps1 pack ..\MyModule
```

修改 Module.cs。使用 SDK/Module.cs 和 SDK/ModuleUI.cs 里公开的接口。CreateView 每次返回新控件。通过当前模块的上下文读写数据并检查写入结果。使用 Activate 收到的 IModulePresentation 提交简短状态、订阅可见性和唤醒。设置窗口的临时上下文用于读写设置。Deactivate 时解除订阅并停止定时器。

两端的 `Examples/DropCount` 展示接收文件、文字和快捷操作。在 Windows 用 `.\Module.ps1 test .\Examples\DropCount -Trust -InvokeAction clear,clear` 依次测试操作，再用 `dev` 试拖到目标卡片。

## 构建与验收

- 新建项目会写入 `minimumHostVersion` 和 `capabilities`。根据实现的协议列出 `actions`、`fileDrop`、`textDrop`，使用这些新入口时最低版本填 `2.5.0`。原有六字段清单继续用于旧版模块。省略三个身份参数运行 `init` 可得到喝水计数示例。
- 把模板标识、模块名、署名、版本和说明改为项目自己的值，核对源码声明。新版本采用更高的三段数字版本。同一个原生模块在两个平台各自编译。
- check 编译并检查打包信息。Windows 在此时比对程序集元数据与清单，Mac 在已授权的 test 或 dev 运行中比对模块标识和标题。test 和 dev 会以当前用户权限运行代码，只对来源明确、已经审阅并获得运行授权的模块传入信任参数。test 可选执行指定标识的操作，dev 会保留预览窗口。临时设置仅用于试验生命周期和界面。
- 用 Examples/FocusLab 核对独立计时和紧凑状态。用 Examples/LocalStatus 核对用户选定的只读文件。保存路径、文件内容、网络和权限以用户请求为限。真实凭据留在用户自己的系统中。
- 用一次具体操作检查重启或升级。比如喝水记三杯，重开仍有三杯，升级到带撤销的版本后再加一杯，撤销应回到三杯。模板中保留了演示开关，按需启用。分别报告预览、打包、实际安装结果和仍需目标系统验证的部分。
- 交付源码项目、平台、最低宿主版本、数据保留说明、.notchplugin 和配套 .sha256。安装、替换日常模块或公开分发按用户授权执行。
