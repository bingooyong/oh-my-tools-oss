# DP-05 技术设计

## 模块与边界

依赖 DP-06 身份与端口能力、DP-08 已校验配置。tmux 多参数是否直启必须在隔离 socket 验证；不假定 Process argv 能自动保证 tmux 内层不经 Shell。Runner 授权绑定配置摘要，配置更改后失效；HTTP 禁止越出 loopback 的重定向、限制响应大小。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `apps/mac-devpilot/Tools/DevPilotRunner/`
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/Adapters/TmuxProcessAdapter.swift`
- `apps/mac-devpilot/Tests/IntegrationTests/`
- `apps/mac-devpilot/Tests/Fixtures/Runner/`

## 依赖与失败语义

前置：DP-03, DP-06, DP-08。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

只清理测试运行记录中指纹一致的精确 session 和测试子进程；真实 state/log 保留，无法确认的仅记录。禁止 kill-server。
