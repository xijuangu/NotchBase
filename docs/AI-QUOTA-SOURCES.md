# AI 额度从哪里来

[首页](../README.md) · [模块开发包](NATIVE-MODULES.md)

**Kimi Coding Plan 和 Codex 看各时间段还剩多少，DeepSeek 看账户余额。** 例如 5 小时额度还剩 70%，表示该时段可用的份额。可以发送多少次请求，还取决于服务的计费规则和每次请求的用量。

以下记录 2026 年 12 月 25 日查阅的接口、公开源码和对接取舍。核对依据为服务商文档、公开响应样例和[双端测试样本](../Tests/Contracts/ai-quota.json)。本次调研未使用个人密钥或账户发起查询。

## Kimi Coding Plan

在 [Kimi Code 控制台](https://www.kimi.com/code/console)创建 API Key。按[Kimi 官方说明](https://www.kimi.com/code/docs/kimi-code/faq.html)，Kimi Code 使用会员额度，开放平台的[中国站](https://platform.kimi.com/docs/api/balance)和[国际站](https://platform.kimi.ai/docs/api/balance)按量计费，各有专用密钥和余额查询接口。

国内站的会员额度查询采用以下请求。密钥与使用模型的密钥相同，应按可消费套餐额度的凭据保管。

```http
GET https://api.kimi.com/coding/v1/usages
Authorization: Bearer <Kimi Code API Key>
Accept: application/json
```

[官方客户端](https://github.com/MoonshotAI/kimi-code/blob/1b73a9375bbed05b94b26ba5257190504c17ecea/packages/account/src/managed-usage.ts#L6-L15)提供了查询地址，[登录流程](https://github.com/MoonshotAI/kimi-code/blob/1b73a9375bbed05b94b26ba5257190504c17ecea/packages/account/src/toolkit.ts#L515-L532)使用 OAuth。上面的 API Key 调用方式参考 [CodexBar 的实现](https://github.com/steipete/CodexBar/blob/4fe80b9893462a85ea3a472f76afdcba2d913a27/Sources/CodexBarCore/Providers/Kimi/KimiUsageFetcher.swift#L37-L67)和[直接使用密钥的响应样例](https://github.com/steipete/CodexBar/issues/3694)。目前公开资料能证实这些用例，第三方调用的兼容性和查询频率仍待[官方说明](https://github.com/MoonshotAI/kimi-code/issues/2937)。

### 怎么读会员额度

[会员权益](https://www.kimi.com/help/kimi-code/benefits)列出滚动 5 小时限额和月度共享额度。月度额度用尽时，短时段即使还有余量，使用也会受限。按[官方解析逻辑](https://github.com/MoonshotAI/kimi-code/blob/1b73a9375bbed05b94b26ba5257190504c17ecea/packages/account/src/managed-usage.ts#L101-L130)逐个读取有效窗口。

| 响应字段 | 含义 | 处理方式 |
| --- | --- | --- |
| `usages.limit_5h` | 滚动 5 小时限额 | 单独显示剩余百分比和重置时间 |
| `usages.limit_month_total` | 会员月度共享额度 | 单独显示，按返回时间重置 |
| `usages.limit_7d` | 部分历史响应中的周限额 | 有周额度数据时显示 |
| `usages.limit_month_code` | 月度共享额度中用于编程的份额 | 计入[月度明细](https://github.com/MoonshotAI/kimi-code/blob/1b73a9375bbed05b94b26ba5257190504c17ecea/apps/kimi-code/src/utils/usage/usage-format.ts#L55-L79)，与总额合并看待 |

每个窗口里的 `used_ratio` 表示已用比例，支持数字或数字字符串。取值从 0 到 1，例如 0.3 表示剩余 70%。`reset_time` 为可选的 ISO 8601 时间字符串，允许带小数秒。仅有重置时间时，余量仍然未知。

### 兼容计数格式

[早期接入示例](https://github.com/LaneSun/kimi-code-usage/blob/main/README.md#L62-L67)将顶层 `usage` 对应到周额度。`limits[]` 按 `window.duration` 和 `window.timeUnit` 区分时段，例如 300 个 `TIME_UNIT_MINUTE` 对应 5 小时。计数读自 `usage` 或 `limits[].detail`，重置时间为 `resetTime`。当 `limit` 大于零，剩余百分比为 `remaining / limit × 100`。缺少 `remaining` 时用 `limit - used` 求剩余量。计数只用于算比例，单位由 Kimi 定义。

[公开问题报告](https://github.com/MoonshotAI/kimi-code/issues/3908)记录了两套字段同时出现的情况。某个 5 小时窗口的已用比例为 0，计数却显示已用 88、剩余 12。参考[同周期校验](https://github.com/steipete/CodexBar/blob/4fe80b9893462a85ea3a472f76afdcba2d913a27/Sources/CodexBarCore/Providers/Kimi/KimiUsageSnapshot.swift#L29-L52)，仅在窗口长度相同、两边重置时间相差至多 2 秒时，才用有效计数修正这个零值。跨周期时保留当前比例。两秒容差是本地兼容策略。

收到 401 或 403 时，检查密钥来源、有效期和访问权限。遇到 429 时稍后重试。即使 HTTP 返回 200，错误对象或空数据也表示暂时无法确定额度。可用官方 CLI 的 [`/usage`](https://www.kimi.com/code/docs/kimi-code-cli/reference/slash-commands.html) 复核。

## DeepSeek

按[官方认证说明](https://api-docs.deepseek.com/zh-cn/)使用 DeepSeek API Key，发送带有 Bearer 请求头的 `GET https://api.deepseek.com/user/balance`。

- [查询余额](https://api-docs.deepseek.com/zh-cn/api/get-user-balance/)返回 `balance_infos` 数组。每项的 `currency` 为 `CNY` 或 `USD`，`total_balance` 为十进制字符串，已包含有效赠金和充值余额。分币种展示，保留小数精度。
- `is_available` 表示当前是否有余额可供调用。即使为假，返回的金额仍有意义。空数组意味着缺少余额数据。
- [服务错误码](https://api-docs.deepseek.com/zh-cn/quick_start/error_codes/)中，401 为认证失败，402 为账户余额不足，429 为请求过于频繁。状态码本身无法给出具体余额。

## Codex CLI

使用 [Codex App Server](https://developers.openai.com/codex/app-server/) 的本地标准输入输出。用户先在 Codex CLI 登录自己的 ChatGPT 账户。查询沿用 CLI 的授权，应用无需处理登录凭据。

1. 启动 `codex app-server`，每行收发一条 JSON。发送含 `clientInfo` 的 `initialize` 请求，等同一请求编号成功返回，再发 `initialized` 通知。
2. 发送 `account/rateLimits/read`，按请求编号读取结果，区分中途到达的通知。只查询额度就能完成这个流程，无需创建对话或提交模型请求。
3. 优先查看 `result.rateLimitsByLimitId.codex`，单组结果可读取兼容字段 `result.rateLimits`。按服务返回的 `primary` 和 `secondary` 分别展示，避免将同一额度重复计算。
4. `usedPercent` 是已用百分数。例如 25 表示还剩 75%。`windowDurationMins` 是窗口分钟数，`resetsAt` 是 Unix 秒。缺少重置时间就省略时间，到点后重新查询。

[账户处理代码](https://github.com/openai/codex/blob/e5704dc1557174665ce8721e68004e06707ae34c/codex-rs/app-server/src/request_processors/account_processor.rs#L1217-L1264)会检查登录方式。仅使用 OpenAI API Key 时，ChatGPT 账户的窗口可能无法查询。[自定义网关配置](https://github.com/openai/codex/blob/e5704dc1557174665ce8721e68004e06707ae34c/codex-rs/app-server/README.md#L1252-L1287)也可能让 CLI 返回网关用量，此时两个窗口都可能为空。缺少窗口时提示当前来源未提供可用限额。

## 自定义 API

选择可信服务提供的 HTTPS 查询地址、认证方式、剩余量字段和单位。例如响应为 `{"data":{"items":[{"remaining":4000}]}}`，服务约定单位为 Token，就填写 `data.items.0.remaining` 并选择 Token。点分隔字段，数组从 0 开始。支持人民币、美元、剩余百分比、请求次数和 Token 数。

百分比字段直接读取 0 到 100 的剩余值。例如希望显示剩余 75%，服务应返回 75。只有已用比例时，由服务端先换算为剩余百分比。布尔值、空值和缺失的字段均视为数据不可用，数字 0 是有效结果。

以下是设计依据，实际字段由服务提供方定义。

- 选择用于读取状态的 [HTTP GET](https://www.rfc-editor.org/rfc/rfc9110#section-9.3.1) 接口。沿用 [JSON Pointer](https://www.rfc-editor.org/rfc/rfc6901#section-4) 按对象字段和数组下标逐层取值的思路，模块使用上面的点分写法。
- 远程接口使用 HTTPS。需要 Bearer 认证时，遵循 [RFC 6750](https://www.rfc-editor.org/rfc/rfc6750#section-2.1) 的请求头方式。密钥留在对应服务的认证配置中，避免出现在网址、诊断内容、截图和重定向请求里。
- 查询频率遵循服务限制。遇到 [HTTP 429](https://www.rfc-editor.org/rfc/rfc6585#section-4) 时暂缓重试。服务可通过 `Retry-After` 给出等待时间。上次成功结果需要同时标明更新时间，方便区分旧数据与当前值。
