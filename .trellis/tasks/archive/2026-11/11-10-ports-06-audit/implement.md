# 实施

1. 添加新typed事件和协议，先写兼容/负向存储测试。
2. 最小扩展OperationJournal复用append/轮转边界；完整write返回后才能供动作层视为意图成功。
3. 增加验证过的保留策略与自身文件清理，保留结果写失败不影响/重发动作的外层接口。
4. scoped format；root串行运行PortAudit/Redaction；trellis-check独立复核。动作门禁仍由DP-06后续完成。

## 实施记录（2026-11-11）

typed PortAuditEvent与私有journal append/rotation/retention已完成。PortAuditTests覆盖legacy兼容、部分记录、容量、权限/软硬链接/目录替换和结果写失败；PortsRuntimeSettingsTests覆盖fresh install私有父目录、live retention和无效策略。

最新共同证据：`apps/mac-devpilot/docs/evidence/Ports/final-core-tests.json/.txt`（392 tests / 37 suites、Swift6 warnings-as-errors、exit0）。本轮没有package/install/archive；完整G16由PORT-07/09负责。
