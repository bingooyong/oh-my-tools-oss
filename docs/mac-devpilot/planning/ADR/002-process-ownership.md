# ADR-002：启动记录与实时指纹共同证明所有权

状态：规划决策，来自 PRD/SDD §2.4、§2.5、§4.7。

## 决策

以 operationID/serviceID 绑定持久启动记录和实时 sessionID/name、runner PID/start-time/path/UID、realpath cwd、后代身份及端口归属。任何证据缺失、变化或矛盾均降为 External/Unknown 并拒绝生命周期破坏动作。

启动请求在当前用户私有目录保存，包含配置摘要与当前授权；Runner 根据结构化请求启动，不能接收任意 Shell 命令。应用重启只读核验，不依据 state.json 自动认领或启动服务。

## 停止协议

受管服务走语义化 Stop；仅操作精确 session/持有进程。通用端口终止先确认、重新核验、SIGTERM、等待、复探；SIGKILL 默认禁用，启用仍需独立确认与复核。不允许关闭全局确认要求。

外部同名 session 不自动接管、覆盖或关闭。禁止 `kill-server`、按端口批量杀进程和提权。失效指纹导致 signal sender 零调用。

## 取舍与验证

宁可显示身份不完整并禁止操作，也不按名字或端口猜测所有权。普通用户可能看不到全部进程信息，这是产品的部分可见状态。

DP-06 测 PID reuse/UID/path/start-time/port 变化；DP-05 测陈旧 owner、session 前缀歧义、Runner 变更、后代脱离和重启恢复。DP-09 测端到端清理及退出保留。指纹复核无法完全消除 POSIX 检查与发信号之间的竞态，必须披露这一限制。
