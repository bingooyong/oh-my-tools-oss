# 实施与验证

- [x] 捕获原 FD 用例单独失败：dp05-fd-regression.json。
- [x] 回归先验证每次成功返回后的 pipe FD 数量，并保留超时/取消用例。
- [x] peer 路径负向用例暴露编码 NUL 漏检：dp05-unit.json。
- [x] 最小修复完成；新增编码 NUL 与字面百分号名测试。
- [x] 跑定向测试、全量 Core、四组合构建、格式；复核后记录证据与归档。

不放宽 FD 容差，不通过等待掩盖泄漏。旧测试和其他工作树改动保留。

验证：父任务 DP-05 verification.json，最终 100 tests/9 suites、四组合构建与独立复核通过。
