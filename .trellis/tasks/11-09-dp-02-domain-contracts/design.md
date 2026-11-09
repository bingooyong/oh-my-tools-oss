# DP-02 技术设计

## 模块与边界

禁止 [String: Any] 穿透边界。操作结果和探测结果分离；Clock、ProcessExecuting、PortInspecting、IdentityProviding、ConfirmationProof 可注入。Yams 6.2.2 只是源文档候选版本，不视为已核实。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/Domain/`
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/Contracts/`
- `apps/mac-devpilot/Tests/CoreTests/`
- `apps/mac-devpilot/Packages/DevPilotCore/Package.resolved`

## 依赖与失败语义

前置：DP-01。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

保持接口兼容或一并撤回尚未被依赖的协议与 fixture；不修改用户配置文件。
