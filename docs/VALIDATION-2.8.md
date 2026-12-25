# AI 额度与独立模块验收

[规格 #37](https://github.com/xijuangu/NotchBase/issues/37) · [PR #44](https://github.com/xijuangu/NotchBase/pull/44) · [发布核对 #43](https://github.com/xijuangu/NotchBase/issues/43) · [复现命令](RELEASING.md#ai-额度) · [数据来源](AI-QUOTA-SOURCES.md)

## 首次打开与升级

在同一页对照 2.7 的标准版与 2.8 的标准版。使用空白配置和相同的系统外观，保留两平台各自的默认宽度。Windows 截图中的系统负载来自测试环境。

| 场景 | 2.7 基线 | 2.8 随附 AI 额度 |
| --- | --- | --- |
| Mac 第 2 页 | ![计时和常用入口](validation-2.8/mac-before.png) | ![第 2 页末尾的添加账户入口](validation-2.8/mac-after.png) |
| Windows 第 1 页 | ![负载、计时和常用入口](validation-2.8/windows-before.png) | ![第 1 页末尾的添加账户入口](windows-modules.png) |

Mac 使用同一套 SwiftUI 挂载方式在隔离配置中打开面板。Windows 从 [2.7 基线](https://github.com/xijuangu/NotchBase/actions/runs/51616225057)与 [2.8 的 WPF 窗口检查](https://github.com/xijuangu/NotchBase/actions/runs/51703960625/job/159831805956)提取面板截图。后者还单独执行了跨进程鼠标检查，结果见下文。

- 首次启动时，Mac 显示七张卡片，分三页。Windows 显示四张卡片，在同一页。未添加账户时，打开面板、切页、关闭和唤醒均保持离线。
- 迁移已有配置时，保留分页、模块顺序和开关。新模块在「未启用」中。已确认安装的同名独立包沿用原来的授权，每次只加载一份实现。
- 用开发包生成独立模块，移除随附版后再导入。检查预览、授权、选页、重启、停用、移除和重新添加。用损坏的旧安装记录复现页码丢失问题，再次授权后仍回到原页。新安装采用本次选择的页码。

## 账户和数据

两端共用 [27 组响应样本](../Tests/Contracts/ai-quota.json)。另用可控时钟、隔离存储、模拟请求和独立命令行进程验证交互。所有示例读数均为合成数据。

| 用户操作 | 检查结果 |
| --- | --- |
| 连接 Kimi Coding Plan | 5 小时和月度总额分别显示。月度套餐即使混有旧周字段，也只用当前有效窗口选取最低余量。缺少周期的顶层计数跳过，月度编程明细计入共享总额。 |
| 添加 DeepSeek 和 Codex | DeepSeek 按币种展示总余额及服务状态，零值可见。Codex 读取限额窗口和重置时间，缺少窗口时提示查看 `/status`。 |
| 连接自定义接口 | 验证 HTTPS、认证方式、嵌套对象和数组下标、数值范围、超时和响应大小。地址或认证改变后需重新输入密钥。重定向停止在原地址。 |
| 编辑账户 | 账户名区分同名连接。密钥栏留空可沿用原有密钥。误将该密钥粘贴到公开配置字段时，保存会被拦截。 |
| 选择顶部账户 | 卡片与设置同步。轮播时每 10 秒展示下一个账户。断开选中账户后回到可用账户。 |
| 低额度与恢复 | 跌至阈值时提醒一次，恢复后再提醒一次。同侧连续刷新保持安静。无阈值的隐藏账户暂停自动查询，手动刷新时只标记到期。 |

<p>
  <img src="validation-2.8/mac-card.png" width="47%" align="top" alt="Mac 多账户示例，显示用量、余额和更新时间">
  <img src="validation-2.8/windows-card.png" width="47%" align="top" alt="Windows 账户示例，显示 5 小时、月度和双币种余额">
</p>

[Windows 账户卡片复验](https://github.com/xijuangu/NotchBase/actions/runs/51706402140/job/159839742327) · [Mac 账户列表](validation-2.8/mac-settings.png) · [Windows 首次添加](validation-2.8/windows-empty.png) · [Windows 账户列表](validation-2.8/windows-accounts.png) · [两端添加账户步骤](AI-QUOTA.md#添加第一个账户)

## 验证环境

Mac 在 Apple Silicon、macOS 26.7 上使用标准构建、AppKit 窗口和独立应用进程。额外使用 2.6.0 的 SDK 和加载器导入独立模块，移走源文件后，第二个进程仍能还原卡片与设置。面板检查连续开合 100 次，记录到的隐藏及停用模块更新次数均为 0。另用最多 12 个独立模块进行完整应用采样。不同硬件与系统负载会影响测量结果。

Windows 使用 GitHub 托管桌面。用 Windows 导出的时钟、带换行的文字和链接测试 Mac 的读取与再次导出。用固定模块包回归旧版授权、设置与版本兼容。Windows 紧凑指示和前台设置窗口另有[专项对照](VALIDATION-2.7.md)。

- [第一次鼠标检查](https://github.com/xijuangu/NotchBase/actions/runs/51703960625/job/159831805956)定位到旧计数器所在的窗口，单击后未观察到计数写入。原因尚未复现。[复查](https://github.com/xijuangu/NotchBase/actions/runs/51706402140/job/159839742327)增加了实际命中「加一次」按钮的检查。两次启动各单击一次，分别读回 1 和 2。
- 同轮性能采样准备空白页时，原脚本只停用了三项核心模块，随附的 AI 额度仍在第 1 页。脚本现按启动后的实际模块列表停用所有卡片，确认清空后再逐批加入 0、1、6、10 和 12 张测试卡片。保留原有的逐页数量检查和 100 次开合测试。[最终工作流和附件核对](https://github.com/xijuangu/NotchBase/issues/43)

自动化覆盖的接口数据与线上服务可用性分开核验。服务商调整字段、套餐或登录方式后，先按[接口说明](AI-QUOTA-SOURCES.md)核对真实语义，再添加可公开的合成样例。

## 复验结果

[Windows 桌面复验](https://github.com/xijuangu/NotchBase/actions/runs/51710353965/job/159852794047)通过 6,812 项核心检查及窗口、安装、鼠标操作和性能测试。使用 2.7.0 宿主将独立包安装在第 3 页，升级至 2.8 后仍在原页，保留原授权和一个「添加账户」入口。另用 2.8 首次运行的配置核对[默认启用的四张卡片](windows-settings.png)。

**开合与翻页**　10 张测试卡片分在 5 页，开启动画，预热 5 轮后采集 100 轮。以下为从请求开始到面板完成布局或收起的时间，包含动画和等待界面空闲的时间。两个平台的操作和机器不同，适合在相同环境复测。

| 测试场景 | 展开 P50 / P95 | 收起 P50 / P95 | 卡片显示 / 隐藏 |
| --- | ---: | ---: | ---: |
| [Mac 每轮打开后再翻一页](../Tests/PanelPerformanceChecks.swift) | 422 / 434 毫秒 | 339 / 346 毫秒 | 400 / 400 次 |
| [Windows 每轮打开下一页](../windows/DesktopChecks/PerformanceChecks.cs) | 295 / 313 毫秒 | 273 / 302 毫秒 | 200 / 200 次 |

**免密钥示例**　在 Mac 上直接用模块的 HTTPS 客户端读取[教程中的公开 JSON](AI-QUOTA.md#接入自己的接口)，按 `items.0.percent` 读回 36%。
