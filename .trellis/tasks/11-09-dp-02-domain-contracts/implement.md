# DP-02 执行计划

## 进入条件

- [ ] 已核验前置任务：DP-01。
- [ ] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [ ] 用户已要求进入实施；本次“use trellis 规划”仅生成计划，不运行 start。

## 最小实施切片

- [ ] **02.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：定义 ServiceDefinition、ServiceConfiguration、ProbeEvidence、OperationResult、错误域与 Adapter 协议。
- [ ] **02.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：先写完整状态表和 FakeClock 测试，再实现状态归约、同服务 actor single-flight 与 Reconciling。
- [ ] **02.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：定义 schemaVersion=1、范围/唯一 ID/token/loopback 校验和信任摘要；核验 Yams 许可证与 Swift 6 兼容版本后精确锁定依赖。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

以下是**拟执行命令**，本轮未执行。脚本入口、Scheme 和测试类过滤名由 DP-01/对应实现任务建立并核验，不得把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter Domain
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter ConfigSchema
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [ ] Given/When/Then 全部有证据；检查 G-02, G-08, G-10 对应项。
- [ ] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。
- [ ] 保持接口兼容或一并撤回尚未被依赖的协议与 fixture；不修改用户配置文件。
- [ ] 只处理本任务改动；不得批量撤回或提交其他工作树内容。
