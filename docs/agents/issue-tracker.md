# GitHub Issues

使用 `xijuangu/NotchBase` 的 Issues。公开材料用示例数据，个人模块、私人路径和原始日志留在本机。

- **查找**　在仓库根目录用 `gh issue list --state open` 查重，用 `gh issue view <编号> --comments` 读取正文、标签和讨论。
- **记录**　用 `gh issue create --title "标题" --body-file -` 发布规格或任务。写清用户操作、影响平台、期望结果和验收方法。跨端任务注明共同表现和平台差异。
- **拆分**　`/to-tickets` 按可独立验收的行为拆分，先建前置任务。用 GitHub 子工单和阻塞关系。功能不可用时，在父单列任务清单，子单写 `Part of #编号` 和 `Blocked by: #编号`。
- **交接**　优先选前置任务已完成、尚未分配的工单。用 `gh issue edit` 调整负责人和标签。用 `gh issue comment` 分列自动化结果、实机结果与待验项，附相关提交或 PR。验收完成后用 `gh issue close` 关闭。
- **探索**　`/wayfinder` 用 `wayfinder:map` 父单记录待定问题，各子单按研究、原型、讨论或执行分类，解决后将结论和链接汇总到父单。

**PRs as a request surface: no.**
