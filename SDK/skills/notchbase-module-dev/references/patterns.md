# 从现成模块里选一段做法

先挑一个与用户操作最接近的例子，只读要复用的部分。下面的 `Examples/` 在开发包的平台目录里，官方源码链接对应 2.10.1。离线时可直接按示例和包内公开声明开发。

## 需求变化时怎么选

- **看服务状态**　先用 `Examples/LocalStatus` 读取 `Data/Services.json`，试正常、过期、不可读。只想偶尔看时保留手动刷新。用户要异常提醒时再对照 `Examples/Transfer`，按服务保存上次有效状态，首次异常和恢复各提示一次。持续监控需要单独约定后台刷新频率。
- **记录或清单**　从喝水计数示例或 `Examples/Pages` 开始。嫌输入慢时先试快捷操作、文字投放。嫌列表长时先改每页项数。需要每页三项时，给 Mac 的 `Options.sizes` 或 Windows 的 `PageSizes` 增加 3，保留旧选项。用六行文字检查跨页勾选和重开。
- **查看任务进度**　用 `Examples/Transfer` 把最新状态放在卡片。要随时看时加紧凑指示，要完成提醒时发结果。用户只关心失败时，成功只更新卡片。提醒的未读、返回摘要和跳转交给底座。
- **临时编辑**　Mac 看 `Examples/Draft`，Windows 看 `Examples/Pages` 的输入和 `Examples/Session` 的设置草稿。先区分“取消本次编辑”和“清空已有内容”，再决定保存时机。

## 官方实现对照

| 想借用的行为 | Mac | Windows | 离线起点 |
| --- | --- | --- | --- |
| 卡片和紧凑区都隐藏后暂停采样 | [CPU 与内存](https://github.com/xijuangu/NotchBase/tree/v2.10.1/Sources/NotchBase/SystemMonitor) | [CPU 与内存](https://github.com/xijuangu/NotchBase/tree/v2.10.1/windows/NotchBase/SystemMonitor) | LocalStatus |
| 暂停、恢复、到期一次提醒 | [专注计时](https://github.com/xijuangu/NotchBase/tree/v2.10.1/Sources/NotchBase/FocusTimer) | [专注计时](https://github.com/xijuangu/NotchBase/tree/v2.10.1/windows/NotchBase/FocusTimer) | FocusLab、Transfer |
| 分页、快捷操作、路径失效 | [常用入口](https://github.com/xijuangu/NotchBase/tree/v2.10.1/Sources/NotchBase/QuickAccess) | [常用入口](https://github.com/xijuangu/NotchBase/tree/v2.10.1/windows/NotchBase/QuickAccess) | Pages、DropCount |
| 多账户、刷新、阈值提醒 | [AI 额度](https://github.com/xijuangu/NotchBase/tree/v2.10.1/Sources/NotchBase/AIQuota) | [AI 额度](https://github.com/xijuangu/NotchBase/tree/v2.10.1/windows/NotchBase/AIQuota) | LocalStatus 配合 `Data/Quota.json` |
| 只保存路径、拖出取消 | [文件中转](https://github.com/xijuangu/NotchBase/tree/v2.10.1/Sources/NotchBase/FileShelf) | — | Draft |
| 编辑草稿与恢复内容 | [文字暂存](https://github.com/xijuangu/NotchBase/tree/v2.10.1/Sources/NotchBase/TextShelf) | — | Draft |
| 日期切换、事件缓存与授权 | [日历日程](https://github.com/xijuangu/NotchBase/tree/v2.10.1/Sources/NotchBase/Calendar) | — | Draft 可参考取消编辑。事件访问使用 Mac 的 EventKit |

**另做一份**　从对应版本的[官方源码清单](https://github.com/xijuangu/NotchBase/blob/v2.10.1/docs/SDK-PARITY.md#随附模块源码)复制目标平台的完整项目。更换清单与源码中的标识、名称、署名和存储键或文件路径。AI 额度有专用构建脚本，见开发包 README。

**更新原项目**　保留身份、存储和已有选项。先检查[各项能力的版本](authoring.md#项目与版本)，对照旧项目找出影响当前操作的变化。只在采用相关接口时提高最低版本。用原数据更新，核对启停、页码和已有记录。
