# 从一句需求找到合适的做法

先看用户正在用什么。已有模块能解决时，告诉用户到哪里、做哪个动作、应该看到什么。做新工具时，先读最接近的一行，再看[示例与官方模块](patterns.md)。接口名称供开发时核对，面向用户说操作和效果。

## 先试现有用法

| 用户的话 | 可以直接试 |
| --- | --- |
| 总要展开才知道还剩几项 | 如果用的是开发包的「分组清单」，在模块设置打开「显示未完成数量」，再按下文选到顶部。勾选一项，数字应减一。 |
| 每次都要找到清单才能勾选 | 有未完成项时，打开「快捷操作 → 分组清单 → 完成下一项」。一次添加多条可把多行文字拖到清单。 |
| 想直接进入常用项目 | 在「常用入口」添加项目文件夹，在该行「…」选择用终端打开。 |
| 刚才的提醒没看清 | 点面板铃铛查看本次运行的结果提醒，点单条回到来源。进度仅临时显示。 |
| 额度低了叫我 | 「AI 额度」已支持按账户设置提醒阈值。确认所用服务和单位，再决定是否需要自定义数据源。 |
| 一页太挤 | 在「模块与页面」调整卡片页码。若只想改清单每页的项数，用该模块的设置。 |

**在顶部看状态**　Mac 打开「设置 → 面板与交互 → 紧凑提示」，选左侧或右侧，需要常驻时打开「始终显示紧凑提示」。Windows 在「设置 → 面板与交互」打开「常驻灵动岛」，在「显示的模块」选要看的内容。开启鼠标穿透时用已设置的顶边手势、快捷键或任务栏图标展开。位置由用户选择。

## 只需要复制、看时间或打开网页

用 UTF-8 保存为 `.notchmodule`，一份文件可在两端导入。下面这张卡片点一下就复制文字。复制命令只写入剪贴板，执行由用户决定。

```json
{
  "format": 1, "id": "org.example.notes", "title": "常用片段",
  "author": "Example", "version": 1,
  "items": [{"kind": "copy", "title": "例会", "value": "进展、问题、下一步"}]
}
```

用自己的反向域名标识和署名。可放 1 至 6 行，`copy` 存纯文本，`clock` 存时区如 `Asia/Shanghai`，`link` 存公开 HTTPS 网址。更新保留标识和署名，递增整数版本。双击预览，核对每行操作。[格式与限制](https://github.com/xijuangu/NotchBase/blob/v2.10.1/docs/INSTALL-MODULES.md#自己写一张卡片)

## 需要交互或动态数据

下表两端依次列出 Mac 和 Windows 入口。示例路径相对于开发包的 `macOS/` 或 `Windows/`。按[接口与清单](authoring.md#项目与版本)取实际引用接口要求的最高版本。格式 2 的声明只有 `actions`、`fileDrop`、`textDrop`、`compactNotices`、`moduleLayout`，其余入口按协议接入。

| 用户想做的事 | 公开入口与示例 | 试一次 |
| --- | --- | --- |
| 收起后看数字 | [紧凑指示](layout.md#长期显示一个状态)用 `makeCompactLeadingView` / `IModulePresentation.SetCompactText`。Windows 结构化指示见 `Examples/Quota` | 并排两个模块，更新数字后确认关键信息仍清楚 |
| 只在变化时提醒 | [紧凑通知](notices.md)用 `CompactNoticeDelivery` / `ICompactNoticeDelivery`，见 `Examples/Transfer` | 一次进度多次更新，完成只留一条结果。静音后卡片仍显示结果 |
| 经常做同一个动作 | `ModuleActionProviding` / `IModuleActionProvider`，见 `Examples/DropCount` | 从快捷操作触发，停用后入口消失 |
| 拖入文字或文件 | `TextDropReceiving`、`FileDropReceiving` / `ITextDropReceiver`、`IFileDropReceiver`，见 [投放规则](authoring.md#操作输入与数据) | 试一个支持的输入，再试拒绝后的原数据。Windows 投给指针下的卡片 |
| 编辑内容或拖出附件 | Mac 用 `ModuleAction.perform` 进入编辑器，`FileDragHandle` 拖出，见 `Examples/Draft`。Windows 用 `IModuleInteraction` 协调对话框，见 `Examples/Pages` | 取消编辑保留原值。Mac 取消拖出时保留附件 |
| 让我自己调参数 | `ConfigurableModule` / `IConfigurableModule`。从卡片打开设置再用 `ModuleSettingsHost` / `IModuleSettingsHost`，见 `Examples/Transfer` | 分别取消和保存，核对重开后的参数 |
| 调整宽度、分页、统一按钮样式 | 先用 `ModuleUI` 和平台控件。需要[尺寸协商](layout.md)时用 `ModuleLayoutProviding` / `IModuleLayoutProvider`，见 `Examples/Transfer`、`Examples/Pages` | 缩到窄档保留主要操作，最后一页只有一项时仍能翻回 |
| 重开保留内容，退出保护草稿 | 选项与记录分开。Mac 用 `ModuleSettingsStore`、`ShelfSnapshot`、`ModuleWithTemporaryWork`，Windows 用上下文读写、`IModuleListStorage`、`IModuleWithPendingWork` | [分组清单](authoring.md#保存和验证分页清单)保存失败后可重试，恢复偏好时保留业务记录 |
| 闲置省电，回来能接着用 | [可见性与停用](authoring.md#启用显示与停用)用 `panelVisibilityDidChange` / `IModulePresentation.VisibilityChanged`，见 `Examples/FocusLab` 和 `Examples/LocalStatus` | 隐藏时暂停绘制刷新，按任务需要保留到期判断，停用后取消任务与订阅 |
| 任务跨睡眠或重启 | 参考[持续任务](authoring.md#让计时跨重启并只提醒一次)。Windows 的 `IModuleActivity` 和设置草稿见 `Examples/Session` | 暂停后重开、运行中重开、到期后再唤醒，核对累计时间与提醒次数 |
