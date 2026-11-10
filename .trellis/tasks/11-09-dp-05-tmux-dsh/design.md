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

## 一次性启动授权合同

DP-02 定义 LaunchAuthorization：appInstanceID、operationID、serviceID、action=start、configDigest、issuedAt/expiresAt 与不可预测 nonce。由当前 App 在用户触发 Start/Restart 并通过配置/信任检查后签发，默认有效期 30s；仅用于授权启动，不是健康探测超时。
当前 App 持有内存授权注册表；Runner 在真正 spawn 前通过当前实例的本地握手核验 peer 身份、配置摘要及有效期，并原子消费授权。单纯复制请求文件不是有效授权。重复、过期、替换 config、未知 operation、旧 appInstanceID 或 App 在消费前退出均拒绝。
成功消费并登记的 Runner 可在 App 后续退出后继续运行；应用重启使未消费授权失效，但不结束已运行服务。持久 trust 仅表示配置偏好，不能代替本次动作授权。nonce/握手材料不记录或导出；该机制防止请求误重放，不宣称防御已完全控制同一 OS 用户的攻击者。
X-AUTH-01 用 fake clock/授权 broker 与隔离 Runner 覆盖所有失效分支，并断言未启动子进程。

## 2026-11-10 实现边界复核

当前 broker 是可注入身份 provider 的内存授权核心，不是 IPC transport。真实 transport 必须从 OS 获取 peer 身份并在 Runner spawn 前完成消费；DTO 或 App 侧预消费不能替代此握手。DP-06/DP-08 未验收期间，TmuxProcessAdapter 只读且拒绝所有生命周期动作，无可选依赖绕过，无按名称生成 managed 记录。完整验收仍保留，待前置完成后接线。
