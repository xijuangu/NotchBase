# 模块尺寸与紧凑指示

卡片想展示更多列时，先想好窄版里用户必须看到什么。传输助手保留文件名、百分比和按钮，有空间再放速度、剩余时间。示例在两端平台目录的 `Examples/Transfer`，接口在 `macOS/Sources/NotchBaseSDK/ModuleLayout.swift` 和 `Windows/SDK/ModuleLayout.cs`。

## 一次尺寸协商

在 `module.json` 的 `capabilities` 里加入 `moduleLayout`，`minimumHostVersion` 至少为 `2.6.0`。Swift 遵循 `ModuleLayoutProviding`，C# 实现 `IModuleLayoutProvider`。只做普通流式卡片时可沿用系统布局。

1. **底座给可用空间。** `ModuleSpace` 描述这次要展示的位置和上限。单位是 macOS 点（pt）或 Windows DIP，直接用于 SwiftUI 或 WPF。
2. **模块报理想尺寸。** 返回 `ModuleSize`。可只填宽或高，留空沿用默认测量。每个维度独立校验，非正数和非有限值回退到默认。测量会重复发生，只读当前状态。
3. **底座给实际分配。** 用 `ModuleAllocation` 的 `size` / `Size` 排版。检查位置和尺寸有变化再更新视图。窗口边框、页面、滚动和动画交给底座。

| 字段（Swift / C#） | 用法 |
| --- | --- |
| `surface` / `Surface` | 区分 `card` 卡片、`indicator` 紧凑指示、`notice` 收起时的通知、`title` 展开时的通知区域（进度用标题，结果在标题下方）。C# 枚举值首字母大写 |
| `available` / `Available` | 此位置的内容预算。连续一行的两段共享这份预算 |
| `page` / `Page` | 卡片场景可取得页面尺寸，包含卡片内边距。它描述空间，页码由用户管理 |
| `side` / `Side` | 紧凑内容当前位于 `left` 或 `right`，用 `ModuleSide` 判断。卡片通常为空 |
| `isSplit` / `IsSplit` | 物理刘海将两侧分开时为真，分别按各自可用空间排版。2.9.0 的结果提醒在摄像头下方共享一行，按实际回调确认 |
| `noticeID` / `NoticeId` | 通过通知句柄的标识关联此次提醒。常驻指示和普通卡片为空 |
| Windows `NaturalSize` | 2.7.0 起，指示内容整组的自然尺寸，含图标与间隔，按钮边距由底座另加。字段可为空 |

### 卡片怎样变宽或变高

用户在「设置 → 面板与交互 → 面板宽度上限」选择档位。底座参考同页最宽的请求和标准内容宽度，受用户档位、屏幕可用宽度与滚动条约束。同页的卡片共用最后的宽度。屏幕较窄时，卡片会比预期窄。同页有其他卡片申请更多空间时，本卡也会随之变宽。宽度上限调高后，只有需要更多空间的页面才会变宽。

**高度按内容排。** 底座把理想高度作为最小内容高度的请求，先限制到可用高度。文字换行或进度条移到下一行时，实际内容可以更高，过长的页面由面板滚动。请让控件按内容换行，给列表提供合理的显示行数。`ModuleSize` 的宽高都指卡片内部内容，外框、模块标题和页面间距由底座预留。

| 传输助手申请 560 × 128 | Mac 内容宽度 | Windows 内容宽度 | 示例的响应方式 |
| --- | ---: | ---: | --- |
| 标准 | 354 | 356 | 进度另起一行，保留关键操作 |
| 适中 | 480 | 480 | 同行显示进度和速度 |
| 宽敞，上限 600 | 560 | 560 | 再加入剩余时间 |
| 宽敞，模拟只有 420 可用 | 420 | 420 | 回到窄版 |

以上是独立示例的测试结果。440 和 530 是**这个示例自己选的断点**。练习时把理想宽度从 560 改成 480，再比较宽敞档。在只有这张卡片的预览里，第三列会收起。

### 写进自己的入口类

下面的成员片段申报四处空间，演示如何根据实际卡片宽度决定显示内容。通知由[通知接口](notices.md)提供。只做卡片可以让其他三个位置返回默认值。对同一位置比较新旧尺寸，避免反复触发布局。

**Swift**　让入口类同时遵循 `ObservableObject`，卡片视图用 `@ObservedObject` 观察模块。小于 440 时将进度移到下一行，达到 530 时显示剩余时间。

```swift
@Published private(set) var cardWidth: CGFloat = 354

func idealSize(in space: ModuleSpace) -> ModuleSize {
    switch space.surface {
    case .card: ModuleSize(width: 560, height: 128)
    case .indicator: ModuleSize(width: 98, height: 18)
    case .notice: ModuleSize(width: space.side == .left ? 120 : 96)
    case .title: ModuleSize()
    }
}

func layoutDidChange(_ allocation: ModuleAllocation) {
    guard allocation.space.surface == .card,
          cardWidth != allocation.size.width else { return }
    cardWidth = allocation.size.width
}
```

**C#**　`render` 指向当前卡片的重排逻辑。`CreateView` 先按已有宽度绘制，视图加载时注册，卸载及停用时移除。多视图可通过数据绑定共享同一宽度。完整的挂载与卸载见 `Windows/Examples/Transfer/Module.cs`。

```csharp
private double cardWidth = 356;
private System.Action? render;

public ModuleSize IdealSize(ModuleSpace space) => space.Surface switch
{
    ModuleSurface.Card => new(560, 128),
    ModuleSurface.Indicator => new(98, 18),
    ModuleSurface.Notice => new(Width: space.Side == ModuleSide.Left ? 120 : 96),
    _ => default
};

public void LayoutDidChange(ModuleAllocation allocation)
{
    if (allocation.Space.Surface != ModuleSurface.Card || cardWidth == allocation.Size.Width) return;
    cardWidth = allocation.Size.Width;
    render?.Invoke();
}
```

### 通知与标题的尺寸

只有一侧时省略另一段。分侧布局分别测量，连续布局还要容纳另一侧和间隔。标题会先给页码和操作按钮留位置。可针对 `notice` 与 `title` 分别申请宽度。标题通常用默认测量即可。底座保留通知的可读行高和关键数字，放不下的两段可依次播放。长文、动画和点击定位由底座处理。通知的分配只服务于当前提醒，别用它改动卡片宽度。

## 长期显示一个状态

用户决定在 Mac 的「紧凑提示」或 Windows 的「常驻灵动岛」显示哪个模块。模块提供最新内容。通知临时占用紧凑区，播完恢复最新指示。事件提醒请用[紧凑通知](notices.md)。

**Mac**　实现 `makeCompactLeadingView() -> AnyView?`、`makeCompactTrailingView() -> AnyView?` 中所需的一侧，空侧沿用默认 `nil`。指示按 `.indicator` 的实际分配独立排版。传输助手的左侧小于 36 pt 时用图标，大一点显示百分比，达到 78 pt 再加进度条。使用等宽数字和读屏标签。

**Windows 简单状态**　在 `Activate` 的上下文取得 `IModulePresentation`，调用 `SetCompactText("68%")`。单行上限 24 个 UTF-16 代码单元，传 `null` 恢复默认。`SetCompactText` 从 2.3.0 起可用。格式 2 的 `minimumHostVersion` 从 2.5.0 起填写。`Examples/Transfer` 用 `SetCompactIndicator(new(Value: "68%", Progress: 0.68))` 分开提交百分比和进度，空间紧张时保留数值。示例还使用显式通知类型与设置请求，最低版本为 2.9.0。

**Windows 结构化指示**　若希望图标、名称、数值与进度一起显示，用 `Windows/SDK/CompactIndicator.cs`。只要引用 `ICompactIndicatorHost`、`CompactIndicator` 或 `NaturalSize` 就把最低版本设为 `2.7.0`，包括试探类型的代码。仅用这一入口可保留空 `capabilities`。实现尺寸回调才增加 `moduleLayout`。

```csharp
// context 来自 Activate，在 UI 线程提交当前整组状态
if (context is ICompactIndicatorHost host)
{
    host.SetCompactIndicator(new CompactIndicator(
        Text: "额度", Value: "68%", Progress: .68,
        Alignment: CompactAlignment.Center,
        Width: CompactWidth.Flexible(96, 144)));
}
```

`Text` 和 `Value` 各容纳最多 24 个 UTF-16 代码单元的单行内容。`Progress` 为 0 到 1。`Icon` 省略时沿用模块图标。`Alignment` 可选 `Center`、`Leading`、`Trailing`。每次提交替换整组内容，传 `null` 或无效内容恢复默认。只改变尺寸偏好时，调用一次 `InvalidateCompactLayout()`。把它放在偏好变更处，避免在测量回调中重复请求。

| 宽度策略 | 适用情况 |
| --- | --- |
| `CompactWidth.Automatic` | 默认，优先用 `IdealSize` 的宽度，省略时按实测内容 |
| `CompactWidth.ContentFit` | 随当前内容自然伸缩 |
| `CompactWidth.Fixed(127)` | 频繁切换数值时预留稳定宽度 |
| `CompactWidth.Flexible(96, 144)` | 将自然宽度限制在选定范围内 |

后三项优先于 `IdealSize` 提交的宽度，最终都受屏幕与另一侧内容约束。空间紧张时优先保留图标和关键数字。只要宽度保持稳定，直接在 `CompactIndicator` 中设置 `Width: CompactWidth.Fixed(127)` 就够了。`Windows/Examples/Quota` 演示另一种做法。保持 `Automatic`，通过 `IdealSize` 返回 127 或默认值，在切换偏好后调用 `InvalidateCompactLayout()`。用预览比较单个、并排左侧与并排右侧的变化。

## 怎样验证

从平台目录运行。先审阅示例，获准执行后使用信任参数。

| 目的 | Mac | Windows |
| --- | --- | --- |
| 核对上表四种宽度 | `python3 module.py test Examples/Transfer --trust` | `.\Module.ps1 test .\Examples\Transfer -Trust` |
| 手动切换三档与通知位置 | `python3 module.py dev Examples/Transfer --trust` | `.\Module.ps1 dev .\Examples\Transfer -Trust` |
| 定位常驻指示 | 在预览里对照刘海和连续布局 | `.\Module.ps1 dev .\Examples\Quota -Trust` |

- **宽敞档依旧很窄**　看 `PASS moduleLayout` 输出。检查 `moduleLayout` 声明、卡片返回的宽度、用户上限，以及当前屏幕是否容纳得下。
- **卡片被截断或抖动**　检查每种位置是否分开保存尺寸，依据实际分配重排。去掉固定整页宽高的写法。测量期间只读状态，收到重复尺寸时跳过更新。
- **指示挤掉另一侧**　检查内容最小宽度。连续布局给双方预留空间。Windows 用 `test` 查看单个与并排位置，再到标准版核对实际缩放。
- **静态检查通过后**　试试同页放两张不同宽度的卡片，切页后再回来，核对按钮、滚动、文字和通知结束后的状态。
