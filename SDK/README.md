# NotchBase Module Kit

用这个开发包做出一张能直接安装的卡片。可以从喝水计数开始，也可以改造轻计时或本地状态。作者只需解压开发包和准备对应平台的工具链。使用者安装 NotchBase 2.3.0 后，双击收到的 `.notchplugin` 即可预览。

## 做第一个模块

在解压后的开发包根目录打开终端，按所用平台运行下列命令。先阅读生成的源码。确认可以运行后，再执行带信任参数的步骤。

### Apple 芯片 Mac

需要 macOS 14 或更新版本、带 Swift 6 的 Xcode 或命令行工具、Python 3。

```sh
cd macOS
python3 module.py init ../Water
python3 module.py check ../Water
python3 module.py dev ../Water --trust
python3 module.py test ../Water --trust
python3 module.py pack ../Water
```

### Windows 11 x64

需要 .NET 10 SDK 和 PowerShell。将开发包解压到本地普通文件夹，在 PowerShell 中运行。

```powershell
Set-Location Windows
.\Module.ps1 init ..\Water
.\Module.ps1 check ..\Water
.\Module.ps1 dev ..\Water -Trust
.\Module.ps1 test ..\Water -Trust
.\Module.ps1 pack ..\Water
```

| 命令 | 检查点 |
| --- | --- |
| `init` | 在新目录或空目录创建 `module.json` 和 `Module.swift` 或 `Module.cs` |
| `check` | 编译并检查打包信息，模块代码保持未运行状态 |
| `dev` | 打开预览窗口，试用卡片、紧凑提示和模块设置。关闭窗口后继续 |
| `test` | 在独立进程里创建视图、切换可见性并结束模块。业务规则还需用实际操作验证 |
| `pack` | 在项目目录生成 `.notchplugin` 和 `.notchplugin.sha256`。同版本再次打包会替换这两份文件 |

Windows 的 `check` 还会读取程序集元数据，将标识、标题、简介和完整类型名与清单核对。Mac 在 `dev` 和 `test` 启动模块后核对实际标识和标题。

预览和测试使用临时配置。原生代码以你当前账户的权限运行，可以访问文件和网络。请先审阅代码和来源，再传入 `--trust` 或 `-Trust`。

## 安装、重启、升级

1. 双击 `Water/org.example.hydration-1.0.0.notchplugin`，选好页码，核对作者、版本与来源。勾选「我信任此模块的来源」并安装。也可以在「设置 → 模块与页面」导入。
2. 在面板点三次「+1 杯」。退出 NotchBase 再打开，应仍为 3 杯。停用再启用一次，计数应保持不变。在模块设置把目标改成 12 杯，核对卡片显示 3 / 12 杯。固定后，Mac 紧凑提示左侧显示杯数 3，Windows 常驻灵动岛显示 3/12。
3. 在 `Module.swift` 中将 `supportsUndo = false` 改为 `supportsUndo = true`，Windows 对应 `Module.cs` 中的 `SupportsUndo`。把 `module.json` 的 `version` 改成 `1.1.0`，保留标识和署名。
4. 重跑 `check`、`test`、`pack`，导入新生成的 1.1.0 文件并确认更新。打开原页，加一杯到 4 杯，点「撤销上一杯」回到 3 杯。此示例只撤销最近一次添加，退出或停用后保留计数。

## 试用其他示例

两端都带有 `Examples/FocusLab` 和 `Examples/LocalStatus`。从上面的平台目录继续执行，把命令中的 `../Water` 或 `..\Water` 换成对应示例目录，直接从 `check` 开始。

- **轻计时**　选择 15 秒并开始，收起面板。到点后重新展开查看完成状态。暂停、继续、重置后核对所选时长。退出应用或停用后保留时长，下一次手动开始。面板由宿主控制，固定、全屏或编辑时可稍后查看。
- **本地状态**　将开发包中的 `Data/Quota.json` 复制到本机普通文件夹，在卡片中选中这份副本。把副本里的 `percent` 从 36 改为 0，保存后点「刷新」，剩余额度应变为 0%。还可以试用 `Data/Build.json` 和 `Data/Services.json`。卡片或紧凑指示可见时约每 30 秒复查。选取的路径保存在本机，上次有效数据留在本次内存中。换文件或清除选择时重新开始。
- **随手计数**　旧版作者入口继续可用。在 `macOS` 下运行 `bash build_plugin.sh --example`，或在 `Windows` 下运行 `.\Build-Plugin.ps1 -Source .\Examples\Counter\Counter.cs -Author NotchBase -Version 1.0.0 -Output .\Counter.notchplugin`。此示例展示最初的平台接口，喝水计数提供统一的升级练习。

本地状态接受最大 64 KiB 的本地普通 JSON 文件。文件夹和文件都应使用真实路径。根对象提供标题、更新时间和 1 至 3 行数据，可加到期时间。时间使用 UTC，例如 `2026-12-20T12:00:00Z`。每行包含 `label`，并选用整数 `percent`（0 到 100）或文字 `value`。可选的 `status` 支持 `ok`、`warning`、`error`。同一个文件暂时不可读时，卡片标明上次有效结果。示例只展示数据，文件由你自己的工具更新。

## 做成自己的模块

在首次分享前，把 `org.example.hydration` 换成独有标识，同时更新源码和 `module.json` 的标题、简介及类型名，填写自己的署名。模块版本使用三段数字。模块身份由标识和署名共同确定，同一模块应沿用这两项，并按版本递增。

Mac 可查阅 `macOS/Sources/NotchBaseSDK/` 的 Swift 接口和视图组件，Windows 对应 `Windows/SDK/Module.cs` 和 `ModuleUI.cs`。两端共用信息与行为约定，分别编译。分享时附带适用平台、所需 NotchBase 版本、数据与权限说明、安装文件和校验文件。使用 2.3 的新界面组件或展示接口时，请提示接收者先升级到 2.3.0。

### 让编程助手帮忙

把解压目录交给助手，指定平台，再复制这段提示词。

> 请阅读这个 NotchBase Module Kit 的 VERSION、README.md 和 skills/notchbase-module-dev/SKILL.md。仅用开发包，在独立目录为当前平台制作喝水计数模块。点三次后重启仍显示 3 杯，停用再启用保持计数。再升级到支持撤销的版本，保留页码和计数，加一杯再撤销应回到 3 杯。先展示源码与数据用途，运行前核对信任范围。交付源码、两个版本的安装文件与 SHA-256，分别列出已验证结果和需要我试用的步骤。

[开发指南](https://github.com/xijuangu/NotchBase/blob/main/docs/NATIVE-MODULES.md) · [安装与移除](https://github.com/xijuangu/NotchBase/blob/main/docs/INSTALL-MODULES.md) · [MIT 许可](https://github.com/xijuangu/NotchBase/blob/main/LICENSE)
