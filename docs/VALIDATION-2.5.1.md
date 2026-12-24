# 2.5.1 的 Windows 交互验证

[工单 #21](https://github.com/xijuangu/NotchBase/issues/21) · [使用指南](WINDOWS.md) · [交互决策](adr/0003-windows-edge-wake.md) · [2.5.0 性能基线](VALIDATION-2.5.md)

## 点击去了哪里

在独立的 Windows 托管桌面启动标准版。另一个进程把纯绿色窗口放在面板下面，记录左右键抬起和拖动，并读取覆盖处的屏幕像素。对照[旧窗口实现](https://github.com/xijuangu/NotchBase/actions/runs/51263064071)，第一次点击被灵动岛接收。换用[新窗口实现](https://github.com/xijuangu/NotchBase/actions/runs/51270350982)后，下方窗口收到了点击和拖动。

| 验收入口 | 检查内容 |
| --- | --- |
| [跨进程输入](../windows/InputChecks/IslandChecks.cs) | 收起时点击、右键、拖动、顶边快速点击、抬起后保持收起。移出再停留展开，滚轮翻页、操作计时器、手动收起。 |
| [打开方式](../windows/Checks/PanelChecks.cs) | 可控时间验证 400 ms 临界点，分别检查常驻和隐藏时的四种顶边选项、跨屏重计、手动收起、拖动、全屏与后台请求。 |
| [设置与恢复](../windows/Checks/RecoveryChecks.cs) | 老版本的点击、整岛悬停、隐藏、仅托盘和自定义时间。新设置逐项保存、重启和异常字段恢复。 |
| [窗口与快捷键](../windows/DesktopChecks/OverlayChecks.cs) | 收起开始时恢复穿透，中途重开恢复交互。另一进程占用已保存的组合时可从设置清除。改绑遇到冲突时原键位仍可用。 |
| [模块与投放](../windows/InputChecks/PluginChecks.cs) | 重启后从顶边进入已安装的模块。展开时把合成文件和文字拖入目标卡片，核对接收者与处理结果。 |

## 设置对照

使用相同大小的设置窗口，分别从两个版本的初始选项打开「面板与交互」。截图来自托管 Windows 桌面的隔离测试。

| 2.5.0 窗口 | 2.5.1 窗口 |
| --- | --- |
| ![熟悉的点击与悬停选项](windows-interaction-2.5.0.png) | ![按展开、收起和位置分组的设置](windows-interaction-2.5.1.png) |

[设置检查](../windows/DesktopChecks/SettingsChecks.cs)还覆盖最小宽度、键盘焦点、录制取消、拖动预览和写入失败时恢复。默认窗口可直接查看全部初始选项。较小窗口可以垂直滚动。

## 复核范围

自动化使用托管桌面的系统输入和独立窗口。顶边停留使用现有的指针采样，按键状态与前台窗口的拖动状态一起判断。短于一次采样间隔的点击依赖系统提供的近期按键信息。不同品牌鼠标、浏览器、混合缩放的实体双屏，以及显卡驱动和系统动画设置的组合，可按[实机清单](RELEASING.md#windows-实机复核)继续验证。
