# DP-06 执行计划

## 进入条件

- [ ] 已核验前置任务：DP-03。
- [ ] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [ ] 用户已要求进入实施；本次“use trellis 规划”仅生成计划，不运行 start。

## 最小实施切片

- [ ] **06.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：先完成只读 lsof 结构化解析、IPv4/IPv6/FD 区分、部分可见状态与完整 ProcessIdentity。
- [ ] **06.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：以 fake signal sender 覆盖 PID reuse、UID/path/start-time/port 变化、系统/当前 App/未知进程拒绝。
- [ ] **06.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：在测试创建的进程上验证 TERM、等待、重新扫描、独立 KILL 确认及 respawn；接口接受绑定身份的确认凭据。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

以下是**拟执行命令**，本轮未执行。脚本入口、Scheme 和测试类过滤名由 DP-01/对应实现任务建立并核验，不得把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter Port
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter SafeTerminator
apps/mac-devpilot/scripts/verify.sh integration --suite ports
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [ ] Given/When/Then 全部有证据；检查 G-04, G-06, G-07 对应项。
- [ ] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。子任务仅验收本阶段证据贡献；完整 Gate 由 DP-09 聚合，不能要求未来模块先通过。
- [ ] 关闭终止入口、保留只读扫描；只回收本次测试创建且身份未变的资源。
- [ ] 只处理本任务改动；不得批量撤回或提交其他工作树内容。
