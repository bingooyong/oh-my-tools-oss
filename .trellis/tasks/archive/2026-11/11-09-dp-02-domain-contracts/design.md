# DP-02 技术设计

## 模块与边界

禁止 [String: Any] 穿透边界。操作结果和探测结果分离；Clock、ProcessExecuting、PortInspecting、IdentityProviding、ConfirmationProof 可注入。Yams 6.2.2 官方版本/许可已核实并锁定；两遍解析与内部 CYaml 绑定见 ADR-004 和 research/yams.md。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
当前实现路径：

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DomainModels.swift`
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift`
- `apps/mac-devpilot/Packages/DevPilotCore/Tests/DevPilotCoreTests/`
- `apps/mac-devpilot/Packages/DevPilotCore/Package.resolved`

## 依赖与失败语义

前置：DP-01 技术基线；与原生交互验证的分离见 ADR-005。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

保持接口兼容或一并撤回尚未被依赖的协议与 fixture；不修改用户配置文件。

LaunchAuthorization 与 OwnershipVerdict 为本阶段冻结接口；字段、原子消费和按动作证据矩阵见 planning/ADR/002-process-ownership.md，DP-05 实现 broker/Runner 握手。
openWeb 为独立 ServiceAction，由安全 URL 策略校验后交 UI 执行，不转成 CLI。
