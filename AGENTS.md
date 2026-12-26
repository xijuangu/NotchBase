# NotchBase

日常改动先在本地用 `python3 scripts/check.py --plan` 查看范围，按[贡献指南](CONTRIBUTING.md)运行相关检查。Mac 改动在本机验证，GitHub 托管 Mac 仅用于正式版本标签。Windows 拉取请求按需运行快速检查。按用户能独立验收的行为组织改动，沿用项目已有的模块边界与发布流程。

所有官方模块（含随附模块）只依赖公开 SDK 和平台公开接口。缺少能力时，先用独立模块复现，补齐公开接口、兼容验证、示例和文档，再接入官方模块。提交和评审都要核对[同一份源码的独立构建](docs/SDK-PARITY.md)，同时验证随附版和已安装独立包的升级与恢复。

## Agent skills

### Issue tracker

公开需求、缺陷和跨会话任务使用 GitHub Issues，见 [工单约定](docs/agents/issue-tracker.md)。

### Triage labels

用五个分流标签标明下一步由谁处理，见 [标签映射](docs/agents/triage-labels.md)。

### Domain docs

双端共用一套术语与决策记录（single-context），见 [领域文档](docs/agents/domain.md)。
