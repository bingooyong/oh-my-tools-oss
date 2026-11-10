# DP-03 技术设计

## 模块与边界

用户绝对路径覆写优先；受控路径候选其次，校验可执行常规文件和 Node/pnpm 启动依赖。Colima CLI 超时与 VM 生命周期分开，绝不递归强杀未知后代。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
本阶段实际源码路径（SPM target 目录）：

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift`
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ToolLocator.swift`
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/CommandPolicy.swift`
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/OperationJournal.swift`
- `apps/mac-devpilot/Packages/DevPilotCore/Tests/DevPilotCoreTests/`

## 依赖与失败语义

前置：DP-02。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

撤回新执行器并保留 fake 路径；不结束任何无法证明归属的进程。
