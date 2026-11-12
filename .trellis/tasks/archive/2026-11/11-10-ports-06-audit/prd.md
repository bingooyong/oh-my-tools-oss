# Ports 审计前置切片

属于已批准完整Ports实施目标及既有DP-06，不创建第二套终止器。将原06.3的存储部分提前并行；仅依赖已验证PORT-02与PORT-08。完整动作仍等待PORT-03/04/05/08。

范围：typed PortAuditEvent/PortAuditRecording；复用OperationJournal的0700/0600、FD相对append与轮转，增加可验证的retention配置；不发信号，不调用服务，不读真实日志。

验收：旧OperationDiagnosticEvent兼容；新事件字段完整且无raw argv/env/任意stdout；完整append失败throws；有界memory/磁盘保留仅自身命名文件；IO/权限/符号链接故障测试。存储write返回不是fsync/crash durability。Root串行Swift测试，独立check。

## 实施记录（2026-11-11）

typed PortAuditEvent与私有journal append/rotation/retention已完成。PortAuditTests覆盖legacy兼容、部分记录、容量、权限/软硬链接/目录替换和结果写失败；PortsRuntimeSettingsTests覆盖fresh install私有父目录、live retention和无效策略。

最新共同证据：`apps/mac-devpilot/docs/evidence/Ports/final-core-tests.json/.txt`（392 tests / 37 suites、Swift6 warnings-as-errors、exit0）。本轮没有package/install/archive；完整G16由PORT-07/09负责。
