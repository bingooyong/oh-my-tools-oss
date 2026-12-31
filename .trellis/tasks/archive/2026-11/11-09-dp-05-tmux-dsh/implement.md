# DP-05 执行计划

## 进入条件

- [ ] 已核验前置任务：DP-03, DP-06, DP-08。
- [x] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [x] 用户已通过“review and start”及后续“继续”授权本地实施；任务已为 in_progress。

## 最小实施切片

- [ ] **05.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：实现一次性 LaunchAuthorization 与 App/Runner 原子消费握手、防重放/过期/实例变更测试；建立私有启动记录及按动作所有权判定。
- [ ] **05.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：隔离 socket 验证 tmux 多 argv 直启 helper、精确 session 匹配、端口冲突拒绝与并发单飞。
- [ ] **05.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：实现 loopback 健康探测、日志、stop/restart 与残留/重生判定；App 退出默认保留服务。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

以下是**拟执行命令**，本轮未执行。脚本入口、Scheme 和测试类过滤名由 DP-01/对应实现任务建立并核验，不得把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter Tmux
apps/mac-devpilot/scripts/verify.sh integration --suite tmux
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [ ] Given/When/Then 全部有证据；检查 G-02, G-03, G-04, G-05, G-09, G-10 对应项。
- [ ] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。子任务仅验收本阶段证据贡献；完整 Gate 由 DP-09 聚合，不能要求未来模块先通过。
- [ ] 只清理测试运行记录中指纹一致的精确 session 和测试子进程；真实 state/log 保留，无法确认的仅记录。禁止 kill-server。
- [ ] 只处理本任务改动；不得批量撤回或提交其他工作树内容。

## 2026-11-10 当前切片与前置复核

ADR-003 的 DP-06/DP-08 未完成；不能把本次 fake provider 或内存 token 当作真实 App/Runner 握手。保留上述完整验收项未勾选，先收敛上次未经充分身份检查的草稿。

本次最小行为差异：缺少安全能力时不得执行；会话名/端口不能证明所有权。行为位于 Core broker 和 tmux adapter 的调用边界。

本次改动边界：
- LaunchAuthorizationBroker.swift 及测试：强制绑定 peer、实时身份 provider、broker 持有配置摘要、并发原子消费、关闭/配置撤销。
- TmuxProcessAdapter.swift 及测试：严格结构化只读解析与保守 External/Unknown；删除绕过 Runner 的直接服务启动/停止草稿；生命周期入口零执行。
- verify-tmux-argv.py 与独立短命 fixture：独立 socket + 私有目录，记录实际 argv/PID，测试精确匹配及重复名称；自然退出，不操作真实服务。
- 删除 ServiceContext 尚无真实消费者的可选 launchAuthorization 接线；不扩展 Runner CLI。

后续顺序仍为 DP-06 身份/端口与 DP-08 配置存储 → DP-05 实际 IPC、持久启动记录与健康/stop/restart → DP-07 UI。本轮检查通过仅代表上述切片，不代表 DP-05、G-03/G-05/G-10 整体通过。不提交、不替换运行中的 App。

验证发现的既有执行器/路径问题已拆为独立子任务 `11-10-dp05-runtime-regressions`；父任务只承接其测试证据。
