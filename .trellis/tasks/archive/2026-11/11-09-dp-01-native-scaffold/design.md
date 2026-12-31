# DP-01 技术设计

## 模块与边界

项目根为 apps/mac-devpilot；内部沿用输入文档 Apps/Packages/Tools/Tests/config/docs/scripts 布局。无需 pnpm script 或 Tauri 集成；签名关闭的编译证据不等于可分发包。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `apps/mac-devpilot/MacDevPilot.xcodeproj/`
- `apps/mac-devpilot/Apps/MacDevPilot/`
- `apps/mac-devpilot/Packages/DevPilotCore/Package.swift`
- `apps/mac-devpilot/Tools/DevPilotRunner/`
- `apps/mac-devpilot/scripts/`
- `apps/mac-devpilot/docs/`
- `原生 macOS CI 工作流`

## 依赖与失败语义

前置：DP-00。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

按本任务补丁或独立提交撤回新增原生工程；不回滚 ToolDock、pnpm lock 或已有 CI。
