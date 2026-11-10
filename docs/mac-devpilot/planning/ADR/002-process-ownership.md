# ADR-002：启动记录与实时指纹共同证明所有权

状态：规划决策，来自 PRD/SDD §2.4、§2.5、§4.7。

## 决策

以 operationID/serviceID 绑定持久启动记录和实时 sessionID/name、runner PID/start-time/path/UID、realpath cwd、后代身份及端口归属。按文末动作矩阵区分必要与辅助证据；必要证据缺失或冲突时拒绝对应破坏动作。

启动请求在当前用户私有目录保存，包含配置摘要与当前授权；Runner 根据结构化请求启动，不能接收任意 Shell 命令。应用重启只读核验，不依据 state.json 自动认领或启动服务。

## 停止协议

受管服务走语义化 Stop；仅操作精确 session/持有进程。通用端口终止先确认、重新核验、SIGTERM、等待、复探；SIGKILL 默认禁用，启用仍需独立确认与复核。不允许关闭全局确认要求。

外部同名 session 不自动接管、覆盖或关闭。禁止 `kill-server`、按端口批量杀进程和提权。失效指纹导致 signal sender 零调用。

## 取舍与验证

宁可显示身份不完整并禁止操作，也不按名字或端口猜测所有权。普通用户可能看不到全部进程信息，这是产品的部分可见状态。

DP-06 测 PID reuse/UID/path/start-time/port 变化；DP-05 测陈旧 owner、session 前缀歧义、Runner 变更、后代脱离和重启恢复。DP-09 测端到端清理及退出保留。指纹复核无法完全消除 POSIX 检查与发信号之间的竞态，必须披露这一限制。

## 一次性启动授权合同

DP-02 定义 LaunchAuthorization：appInstanceID、operationID、serviceID、action=start、configDigest、issuedAt/expiresAt 与不可预测 nonce。由当前 App 在用户触发 Start/Restart 并通过配置/信任检查后签发，默认有效期 30s；仅用于授权启动，不是健康探测超时。
当前 App 持有内存授权注册表；Runner 在真正 spawn 前通过当前实例的本地握手核验 peer 身份、配置摘要及有效期，并原子消费授权。单纯复制请求文件不是有效授权。重复、过期、替换 config、未知 operation、旧 appInstanceID 或 App 在消费前退出均拒绝。
成功消费并登记的 Runner 可在 App 后续退出后继续运行；应用重启使未消费授权失效，但不结束已运行服务。持久 trust 仅表示配置偏好，不能代替本次动作授权。nonce/握手材料不记录或导出；该机制防止请求误重放，不宣称防御已完全控制同一 OS 用户的攻击者。
X-AUTH-01 用 fake clock/授权 broker 与隔离 Runner 覆盖所有失效分支，并断言未启动子进程。

## OwnershipVerdict 与按动作的证据要求

| Verdict | 含义 | 动作规则 |
| --- | --- | --- |
| managed | 当前动作所需持久记录与实时身份匹配 | 仅允许所核验范围的操作 |
| stale | 旧记录中的进程/session 已不存在 | 不发信号；只读协调记录 |
| external | 对象存在且可证实不属于本应用 | 诊断，不接管/停止 |
| insufficient | 缺少完成本动作核验的必要信息 | 保留诊断并拒绝破坏动作 |
| conflicting | 记录与实时指纹明确矛盾 | 拒绝操作并标记冲突 |

| 判定目标 | 必需证据 | 辅助/非前提证据 |
| --- | --- | --- |
| 允许创建新服务 | 工具/目录/config/policy 有效，一次性授权有效，无同名/外部端口冲突 | HTTP 不是启动前提 |
| 显示 Running | 启动记录 + 精确 session/Runner 指纹 + listener 归属 + HTTP 健康全部一致 | CPU/内存/日志尾部不影响所有权 |
| 停止 Runner/session | 启动记录 + 精确 sessionID + Runner PID/start-time/path/UID/cwd 实时一致 | 尚无 port/HTTP 不妨碍停止受管 Starting/Failed Runner |
| 对子进程发信号 | 子进程自身实时指纹 + 可信启动/父子链记录 + 对应停止策略 | 不因曾经同端口就推断归属 |
| 通用端口终止 | 确认绑定的目标身份、受影响 listener 与实时复核匹配 | HTTP 响应不是信号授权 |

缺失辅助字段不等于 conflicting；缺失必要字段为 insufficient。Runner 选用受控子进程托管并保持自身稳定 PID，不用 exec 替换自身；pnpm/Node 子进程 exec/fork 由记录和实时证据协调。若 Runner 已消失且后代脱离，残留 listener 不能借旧 owner 记录自动结束，转只读诊断/独立端口确认流程。
