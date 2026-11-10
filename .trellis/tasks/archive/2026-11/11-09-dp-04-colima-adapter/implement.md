# DP-04 执行计划

## 进入条件

- [x] 已核验前置任务：DP-03。
- [x] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [x] 用户已要求进入实施并执行 `task.py start`；真实 Colima 操作仍未授权。

## 最小实施切片

- [x] **04.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：建立 DP-00 版本对应、脱敏且含坏数据的 list/status fixtures 与 parser。
- [x] **04.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：实现 per-profile 操作锁、start/stop 进度、120s 默认超时与状态复探；动作通过 fake executor 测试。
- [x] **04.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：只读比较目标 Mac list/status 结果和 UI 快照；真实 start/stop 列为另行授权的手工验收。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

以下命令已执行，未运行真实 Colima。定向 Colima **12/12**、Core 全量 **72 tests / 7 suites** 均在 Swift 6 warnings-as-errors 下通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter Colima
colima list --json
colima status --profile default
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [x] Given/When/Then 全部有证据；检查 G-02, G-09, G-10 对应项。
- [x] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`，并完成独立复核。子任务仅验收本阶段证据贡献；完整 Gate 由 DP-09 聚合。
- [x] 适配器动作仅对注入 executor 生效；未对真实 Colima 回滚或发起生命周期操作。
- [x] 只处理本任务改动；保留其他 dirty worktree 内容。
