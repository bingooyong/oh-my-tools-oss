# DP-03 执行计划

## 进入条件

- [ ] 已核验前置任务：DP-02。
- [ ] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [ ] 用户已要求进入实施；本次“use trellis 规划”仅生成计划，不运行 start。

## 最小实施切片

- [ ] **03.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：先写路径/参数攻击样例、工具缺失与 GUI PATH 测试，再实现 ToolLocator 与 CommandPolicy。
- [ ] **03.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：实现 Process argv、双流持续消费、总量 1 MiB 上限、超时/取消/回收，仅处理持有的子进程。
- [ ] **03.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：建立 OperationJournal、日志轮转、敏感键/query/日志内容脱敏及诊断预览模型。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

以下是**拟执行命令**，本轮未执行。脚本入口、Scheme 和测试类过滤名由 DP-01/对应实现任务建立并核验，不得把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter ProcessExecutor
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter ToolLocator
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter Redaction
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [ ] Given/When/Then 全部有证据；检查 G-03, G-07, G-09, G-12 对应项。
- [ ] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。
- [ ] 撤回新执行器并保留 fake 路径；不结束任何无法证明归属的进程。
- [ ] 只处理本任务改动；不得批量撤回或提交其他工作树内容。
