# 工单分流

| 技能角色 | 项目标签 | 含义 |
| --- | --- | --- |
| `needs-triage` | `needs-triage` | 待维护者判断 |
| `needs-info` | `needs-info` | 等待补充复现信息 |
| `ready-for-agent` | `ready-for-agent` | 范围与验收明确，代理可独立完成 |
| `ready-for-human` | `ready-for-human` | 需要人工处理，例如在实体双屏上验收 |
| `wontfix` | `wontfix` | 已决定不采纳，记录原因 |

每条工单同时使用至多一个分流标签。外部反馈交给 `/triage`，`/to-tickets` 拆好的任务直接按依赖顺序执行。
