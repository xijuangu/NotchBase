# 紧凑通知

拿“下载一个文件”做例子。平时希望看到当前进度，用[紧凑指示](layout.md#长期显示一个状态)。任务开始、完成或失败时想提醒一次，用紧凑通知。用户下次展开卡片时，应该能看到任务的最终结果，即使已经静音。

**先看效果。** 在解压后的平台目录，审阅 `Examples/Transfer` 后运行下面的预览命令。依次点「模拟下载」「推进至 90%」「完成下载」。第一轮连着点，第二轮等进度提示播完再点完成。两次都应看到独立的完成提醒。

| Mac | Windows |
| --- | --- |
| `python3 module.py dev Examples/Transfer --trust` | `.\Module.ps1 dev .\Examples\Transfer -Trust` |

## 取得发送入口

新版示例使用 `"minimumHostVersion": "2.9.0"`，在 `capabilities` 中加入 `compactNotices`。每次发送时选择类型。

| 想告诉用户什么 | Swift | C# | 交付方式 |
| --- | --- | --- | --- |
| 当前正在进行，例如“正在连接” | `.progress` | `NoticeKind.Progress` | 约 3 秒，原位更新，进度条可选 |
| 完成、失败或需要查看，例如“上传完成” | `.result` | `NoticeKind.Result` | 约 6 秒并进入最近通知，可带最终进度 100% |

**兼容旧版**　若最低支持 2.6.0 至 2.8.1，请只引用 `CompactNoticeHost` / `ICompactNoticeHost` 和单参数 `post` / `Post`。2.9.0 读取这些旧消息时，会把发送时任一段含进度条的消息归类为进度，其余归为结果。之后更新数值或进度会保持原类型。显式指定类型、引用新版宿主接口或从卡片请求设置，都要将最低版本提高到 2.9.0，即使使用了可选类型转换。

希望改变卡片和通知的理想尺寸时再加入 `moduleLayout`，见[尺寸协商](layout.md)。完整清单见[接口与清单](authoring.md#项目与版本)。

在 UI 线程使用**本次启用**的宿主。下面是入口类中的成员片段，已有启停方法时把逻辑合进去。示例针对一项任务，多任务可按自己的任务 ID 分别保管句柄。

**Swift**　让入口类遵循 `CompactNoticeProviding`，该协议已继承 `HostedModule`。类型定义在 `macOS/Sources/NotchBaseSDK/CompactNotice.swift`。

```swift
private weak var notices: (any CompactNoticeDelivery)?
private var ticket: (any CompactNoticeTicket)?

func connect(to host: any ModuleHost) {
    notices = host as? any CompactNoticeDelivery
}

func activationDidChange(isActive: Bool) {
    if !isActive { ticket = nil; notices = nil }
}
```

**C#**　让入口类实现 `ICompactNoticeProvider`。接口在 `Windows/SDK/Module.cs` 和 `Windows/SDK/CompactNotice.cs`。设置窗口有自己的临时上下文，发送通知用 `Activate` 收到的对象。

```csharp
private ICompactNoticeDelivery? notices;
private ICompactNoticeTicket? ticket;

public void Activate(IModuleContext context) => notices = context as ICompactNoticeDelivery;
public void Deactivate() { ticket = null; notices = null; }
```

## 一次任务的三步

每一步先更新自己的业务状态和卡片。下面的三段调用分别放到开始、进度变化、成功完成的回调中。失败时把最后一条换成警告图标和简短原因。让同一任务只进入一次结束状态。

```swift
// 1. 开始
ticket = notices?.post(.init(
    left: .init(icon: .download, text: "下载中"),
    right: .init(value: "68%", progress: 0.68)
), kind: .progress)

// 2. 进度变化
ticket?.update(side: .right, value: "90%", progress: 0.90)

// 3. 成功
ticket?.update(side: .right, value: "100%", progress: 1)
ticket = nil
notices?.post(.init(left: .init(icon: .check, text: "下载完成"),
                    right: .init(value: "182 MB")), kind: .result)
```

```csharp
// 1. 开始
ticket = notices?.Post(new CompactNotice(
    Left: new(NoticeIcon.Download, "下载中"),
    Right: new(Value: "68%", Progress: .68)), NoticeKind.Progress);

// 2. 进度变化
ticket?.Update(NoticeSide.Right, value: "90%", progress: .90);

// 3. 成功
ticket?.Update(NoticeSide.Right, value: "100%", progress: 1);
ticket = null;
notices?.Post(new CompactNotice(Left: new(NoticeIcon.Check, "下载完成"),
                                Right: new(Value: "182 MB")), NoticeKind.Result);
```

| 情况 | 应该怎么做 |
| --- | --- |
| 发送成功 | 存下返回的句柄。`id` / `Id` 是本条通知的标识，对应布局里的 `noticeID` / `NoticeId` |
| 返回 `nil` / `null` | 可能是全局关闭、模块静音、停用、输入无效或上下文已过期。保留卡片结果，等下一次独立事件 |
| 同一任务更新 | 指定**原有的一侧**，至少给出数值或进度之一，省略的字段保持原值。两者同时显示时一起更新。图标、正文、队列位置和阅读计时保持不变 |
| 更新返回 `false` | 检查侧别和字段。旧提示已播完或撤回时，后续进度只更新卡片。完成或失败仍单独发送 |
| 任务取消 | 撤回提示用 `ticket?.cancel()` 或 `ticket?.Cancel()`，再清理引用。取消实际任务由模块自己处理。仅放开句柄会让消息继续排队 |
| 静音、停用或退出 | 宿主清理相关通知。停止旧回调，再启用时获取新的入口。业务记录的保存由模块负责 |

## 组合内容

`CompactNotice` 的 `left` / `right` 各接收一个 `NoticeSegment`。C# 构造参数首字母大写。至少提供一侧，每个提供的段至少包含一项有效内容。留空的一侧直接省略。

| 字段 | 约定 |
| --- | --- |
| `icon` | Swift 提供 `.download`、`.check`、`.warning`、`.timer`、`.info`。C# 对应 `NoticeIcon.Download`、`Check`、`Warning`、`Timer`、`Info` |
| `text` | 完整消息或名称，可单独使用。换行和制表符会整理成一行。把“完成”这类纯文字放在这里 |
| `value` | 数字和单位，例如 `68%`、`12 秒`。去掉首尾空白后最多 12 个文本元素，至少有一位数字，内部保持单行且无制表符。跨端建议用 0–9 |
| `progress` | 0 到 1 的有限数值。68% 写成 `0.68`。省略表示无需进度条 |

单侧纯文字可直接发 `notices?.post(.init(right: .init(text: "构建完成")), kind: .result)` 或 `notices?.Post(new CompactNotice(Right: new(Text: "构建完成")), NoticeKind.Result)`。调试时用 `isValid` / `IsValid` 检查内容，用 `accessibilityLabel` / `AccessibilityLabel` 核对读屏文字。任一段无效会影响整条通知。

## 用户会看到什么

- **收起时**　结果提醒向下展开一行，显示来源和消息。进度仍使用紧凑区。进度在物理刘海两侧分别排版，单段时另一侧留空。结果在摄像头下方连成一行。平时隐藏时也能临时出现，结束后恢复用户的选择。
- **展开或固定时**　进度临时替换标题，结果显示在标题下方。页码、滚动位置和焦点保持原样。点单条提醒才定位到来源卡片。
- **Windows 开启穿透时**　普通点击继续交给下方窗口。通过用户已启用的顶边唤醒方式、快捷键或托盘查看。Mac 和关闭穿透的 Windows 可以点击通知。
- **多条消息**　按到达顺序，在本次运行中逐条展示。连续结果可选响一声，提示音默认关闭。长文停顿后滚动一遍，减弱动态效果时分段显示。阅读受阻时宿主可暂停。进度刷新保持原位。若下载中间收到计时结束，顺序为“下载进度 → 计时结束 → 下载结果”。
- **回看和已读**　铃铛保留本次运行最近 50 条结果。播放结束和打开列表时保留未读。点开一条或主动标记后变为已读。静音、停用和移除清理该来源。有效句柄撤回时同步清理记录，已播完的句柄会失效。只提交适合在屏幕上短暂展示和稍后回看的内容，密钥、登录信息和敏感原文留在模块内。
- **锁屏或息屏**　期间的进度跳过展示，句柄可立即失效。恢复后，一条摘要汇总期间收到的未读结果。打开摘要进入列表。全屏、菜单和拖动只暂停播放，键鼠空闲按正常使用处理。底座管理未读、摘要、声音和来源定位。
- **其他入口**　`reveal(for:)` / `RequestReveal()` 请求短暂展开面板，可能被拒绝。Windows `IModuleContext.Notify` 提供普通反馈。紧凑通知用上面的 `post` / `Post`，无需额外展开或调用系统通知。

## 怎样验证

`test` 检查运行期间实际产生的通知。原版 `Transfer` 的通知由按钮触发，直接 `test` 可检查尺寸。要在命令行里连同进度和结果一起测，做下面这个练习。

### 给示例加可测试的操作

1. 在平台目录确认 `TransferLab` 尚不存在，把 `Examples/Transfer` 复制为 `TransferLab`，保留原示例。Mac 用 `cp -R Examples/Transfer TransferLab`，Windows 用 `Copy-Item .\Examples\Transfer .\TransferLab -Recurse`。以下修改都在副本中进行，用于预览和测试。
2. 在副本的 `module.json` 将 `capabilities` 改为 `["actions", "compactNotices", "moduleLayout"]`，保留 `minimumHostVersion` 为 `2.9.0`。
3. 按平台添加两个快捷操作。`progress` 只推进到 90%，`demo` 演练完整流程。两者都复用示例的方法。

**Mac**　在 `Module.swift` 文件末尾追加以下扩展，放在所有类型的外面。

```swift
extension TransferModule: ModuleActionProviding {
    var moduleActions: [ModuleAction] {
        [
            ModuleAction(id: "progress", title: "只看进度", icon: icon) { [weak self] in
                self?.start()
                self?.advance()
            },
            ModuleAction(id: "demo", title: "演练全程", icon: icon) { [weak self] in
                self?.start()
                self?.advance()
                self?.finish()
            }
        ]
    }
}
```

**Windows**　在 `Module.cs` 的 `TransferModule` 类声明末尾追加 `, IModuleActionProvider`，将以下属性放在该类的花括号内，与 `CreateView` 同级。

```csharp
public System.Collections.Generic.IReadOnlyList<ModuleAction> ModuleActions =>
    [
        new("progress", "只看进度", () => { Change(68); Change(90); }),
        new("demo", "演练全程", () => { Change(68); Change(90); Change(100); })
    ];
```

审阅代码后，从同一平台目录分别跑两次。

```sh
python3 module.py test TransferLab --trust --action progress
python3 module.py test TransferLab --trust --action demo
```

```powershell
.\Module.ps1 test .\TransferLab -Trust -InvokeAction progress
.\Module.ps1 test .\TransferLab -Trust -InvokeAction demo
```

第一次应看到 `PASS compactNotices · 1`，从 68% 更新到 90% 仍只占一条。第二次应看到 `PASS compactNotices · 2`，进度与结果各一条。两次都查找 `PASS moduleLayout`，对照[四种宽度](layout.md#怎样验证)。找不到 `demo` 时确认传入的是副本目录，操作标识与清单匹配。

**再看真实交互。** 打开「传输设置」，关闭「完成提醒显示文件大小」，再完成一次下载，结果中应只显示「下载完成」。点结果回到传输助手，再打开铃铛，核对只有结果进入列表。 用 `dev` 手动点三个按钮观察中间的 90%，切换连续、标题、减弱动态效果，Mac 加测刘海。把完成提醒换成单侧长文字，观察末尾和恢复。在标准版的「设置 → 面板与交互」核对「紧凑通知」总开关和「允许提醒的模块」，再试单模块静音、隐藏时临时出现、点击定位与恢复。涉及安装时先换成自己的身份并取得用户同意。
