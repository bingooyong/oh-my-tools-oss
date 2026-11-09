# DP-05 执行计划

## 进入条件

- [ ] 已核验前置任务：DP-03, DP-06, DP-08。
- [ ] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [ ] 用户已要求进入实施；本次“use trellis 规划”仅生成计划，不运行 start。

## 最小实施切片

- [ ] **05.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：实现私有权限的启动请求、Runner 握手、operationID/sessionID/cwd/uid/PID/start-time/path 记录与重启协调。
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
- [ ] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。
- [ ] 只清理测试运行记录中指纹一致的精确 session 和测试子进程；真实 state/log 保留，无法确认的仅记录。禁止 kill-server。
- [ ] 只处理本任务改动；不得批量撤回或提交其他工作树内容。
