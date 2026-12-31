# DP-06 执行计划

## 进入条件

- [x] 已核验前置任务：DP-03与新Ports的PORT-03/04/05/08；2026-11-10联合148项回归通过。
- [x] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [x] 用户目标“完成 docs/mac-devpilot/PORTS-PLAN.md”已授权实施。

## 最小实施切片

- [x] **06.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：消费PORT-02/03/04交付的监听解析/共享inventory/精确身份，冻结ProcessProtectionPolicy和单次proof；不重复scanner。
- [x] **06.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：以 fake signal sender 覆盖 PID reuse、UID/path/start-time/port 变化、系统/当前 App/未知进程拒绝。
- [x] **06.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：实现必需端口审计并在测试创建的进程上验证TERM、等待、复探和respawn；force能力未证明时验证零KILL。若后续证明支持，再单独验独立KILL确认和身份绑定。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

已执行下列Core系列定向测试和最新全量回归，记录393 tests / 38 suites通过；Ports当前必需门禁与本地交付已完成，原G-04/G-06/G-07更广范围聚合仍未完成。脚本入口、Scheme 和测试类过滤名由 DP-01/对应实现任务建立并核验，不得把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter Port
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter SafeProcessTerminator
# 隔离integration放实际SPM测试中；verify.sh integration当前BLOCKED，不接受--suite参数。
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [ ] Given/When/Then 全部有证据；检查 G-04, G-06, G-07 对应项。
- [ ] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。子任务仅验收本阶段证据贡献；完整 Gate 由 DP-09 聚合，不能要求未来模块先通过。
- [ ] 关闭终止入口、保留只读扫描；只回收本次测试创建且身份未变的资源。
- [ ] 只处理本任务改动；不得批量撤回或提交其他工作树内容。


2026-11-10规划补充：先读 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/design.md`、acceptance.md和research两份审计；按最新Ports上下文实施。默认结束入口策略依父PRD最终用户答复。不得因旧草案写有KILL就跳过平台能力门禁。

## 实施责任拆分（2026-11-10）

审计存储已在子任务11-10-ports-06-audit验证；服务外层确认/共享锁在子任务11-10-ports-06-service-stop实现。DP-06本体已实现普通进程保护策略、单次proof与TERM状态机（最多4个实现文件及必要测试）。所有动作扫描调用freshSnapshot，确保审计边界之后开始采集。

实际证据：`apps/mac-devpilot/docs/evidence/Ports/final-core-tests.json/.txt`、`requirements-map.md`、`final-review.md`。G09b为N/A-unsupported且force不可用；这不是强制成功验收。

## Ports贡献最终结果（2026-11-11）

`apps/mac-devpilot/docs/evidence/Ports/verification.json`与`delivery.json`记录当前必需PORT-G01–G08/G09a/G10–G15/G16a全PASS及实际本地交付。G08真实私有tmux整链、G03/G04/G16a实际菜单/键盘/视觉均有独立证据；G09b N/A-unsupported，G16b由用户明确延期为DEFERRED-user，不记PASS。两个Ports子切片已completed，原任务保持in_progress，未将Ports限定范围替代原G-04/G-06/G-07完整聚合。
