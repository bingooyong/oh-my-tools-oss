# DP-07 技术设计

## 模块与边界

读取 planning/DESIGN.md；当前没有 Stitch 产物或 CC Switch 截图，不能称已完成视觉还原。P0 不呈现可运行 arbitrary command；登录项保持默认关闭，P1 才集成注册。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `apps/mac-devpilot/Apps/MacDevPilot/Screens/`
- `apps/mac-devpilot/Apps/MacDevPilot/Components/`
- `apps/mac-devpilot/Apps/MacDevPilot/AppCoordinator.swift`
- `apps/mac-devpilot/Tests/UITests/`
- `apps/mac-devpilot/docs/DESIGN.md`

## 依赖与失败语义

前置：DP-02, DP-04, DP-05, DP-06, DP-08。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

回到 mock/只读呈现，禁用有风险的动作；只有出现可复现 MenuBarExtra 焦点缺陷才以 ADR 切换 NSStatusItem/NSPopover。

## Open Web

DP-02 定义 openWeb action/URL policy；DP-07 通过可注入 BrowserOpening（生产 NSWorkspace.open）打开经过校验的 HTTP/HTTPS loopback URL，不执行 shell/CLI。
P0 仅在 Running 且 listener 已验证为受管服务时启用 Open。Starting/Stopped/Unhealthy/PortConflict/External/Unknown 显示禁用原因；因此不会误开外部占用服务。Logs/Details 可继续用于诊断。
X-UI-02 验证正确 URL 单次打开、非 loopback/自定义协议拒绝、禁用态 opener 零调用；使用 fake opener，UI 自动化不打开真实业务浏览器。
