# 实施顺序

- [x] 研究并冻结已知服务模板、精确Stop、安全边界和Settings/login API；记录ADR-007。
- [x] 三个trellis-implement lane：Dsh生命周期；Colima/模型/偏好；App/设置/登录桥接。共享API按design.md，Xcode仅App owner修改。
- [x] 串行定向测试和隔离真实tmux生命周期fixture；修复失败。读写限本次资源，真实服务不作为测试。
- [x] 实际test-owned Settings窗口打开/关闭/重开；服务/login均fake；截图浅/深色和设置全项。
- [x] trellis-check独立复核并修复；全量Core、4组合构建、UITests编译、格式和bundle/通用包。
- [x] 安装稳定路径并运行新版本，保留原包，写最终证据/spec/HANDOFF、--no-commit归档。

本次用户已明确“创建任务，规划并实现”，已有授权覆盖规划收敛后的实施，不设置重复确认交接。技术调整由主会话做必要取舍并记录，不扩大到通用进程管理器。

最终证据：`apps/mac-devpilot/docs/evidence/Lifecycle/verification.json`。正式安装 `/Applications/MacDevPilot.app` 已运行；限制见验收记录，通用DP任务保持原状态。
