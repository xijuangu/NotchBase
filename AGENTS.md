# NotchBase

日常改动先在本地用 `python3 scripts/check.py --plan` 查看范围，按[贡献指南](CONTRIBUTING.md)运行相关检查。完整桌面回归用于发布和明确要求的专项验收。按用户能独立验收的行为组织改动，沿用项目已有的模块边界与发布流程。

## Agent skills

### Issue tracker

公开需求、缺陷和跨会话任务使用 GitHub Issues，见 [工单约定](docs/agents/issue-tracker.md)。

### Triage labels

用五个分流标签标明下一步由谁处理，见 [标签映射](docs/agents/triage-labels.md)。

### Domain docs

双端共用一套术语与决策记录（single-context），见 [领域文档](docs/agents/domain.md)。
