# DP-09 执行计划

## 进入条件

- [ ] 已核验前置任务：DP-04, DP-05, DP-06, DP-07, DP-08。
- [ ] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [ ] 用户已要求进入实施；本次“use trellis 规划”仅生成计划，不运行 start。

## 最小实施切片

- [ ] **09.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：完整执行领域/契约/隔离 tmux 与动态端口测试，覆盖交叉并发、失效所有权、IO 压力和配置中断。
- [ ] **09.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：执行原生 UI、多屏键盘/VoiceOver、退出恢复、资源泄漏及硬件标注的性能测量。
- [ ] **09.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：汇总需求→代码行→用例→命令→证据，单列真实 Colima/dsh 授权测试，给出聚合结论。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

以下是**拟执行命令**，本轮未执行。脚本入口、Scheme 和测试类过滤名由 DP-01/对应实现任务建立并核验，不得把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
apps/mac-devpilot/scripts/verify.sh all
xcodebuild -project apps/mac-devpilot/MacDevPilot.xcodeproj -scheme MacDevPilot -configuration Release -destination "generic/platform=macOS" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [ ] Given/When/Then 全部有证据；检查 G-01, G-02, G-03, G-04, G-05, G-06, G-07, G-08, G-09, G-10, G-11, G-12 对应项。
- [ ] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。子任务仅验收本阶段证据贡献；完整 Gate 由 DP-09 聚合，不能要求未来模块先通过。
- [ ] 将失败能力降为禁用/只读，保留证据与复现 fixture；清理只限测试自有资源，不掩盖失败或绕过 Gate。
- [ ] 只处理本任务改动；不得批量撤回或提交其他工作树内容。
