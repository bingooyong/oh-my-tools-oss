# DP-08 执行计划

## 进入条件

- [ ] 已核验前置任务：DP-02, DP-03。
- [ ] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [ ] 用户已要求进入实施；本次“use trellis 规划”仅生成计划，不运行 start。

## 最小实施切片

- [ ] **08.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：复用 DP-02 已交付的严格 YAML/Codable codec 与 schema 校验；在真实文件读取边界验证字节上限、拒绝策略与原字节保留。
- [ ] **08.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：实现私有目录、验证/备份/原子替换与恢复；建立迁移分派合同（v1 无历史迁移），测试不支持版本只读及迁移备份规则。
- [ ] **08.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：实现热加载/编辑冲突/信任失效、可移植导出与预览模型；Settings 接线交 DP-07，导入导出不带运行态授权且不自动启动。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

以下是**拟执行命令**，本轮未执行。脚本入口、Scheme 和测试类过滤名由 DP-01/对应实现任务建立并核验，不得把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter ConfigRepository
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter ConfigSchema
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [ ] Given/When/Then 全部有证据；检查 G-03, G-08, G-10 对应项。
- [ ] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。子任务仅验收本阶段证据贡献；完整 Gate 由 DP-09 聚合，不能要求未来模块先通过。
- [ ] 从保存前备份恢复已知兼容版本；未知/损坏文件保留只读。禁止将源码示例自动写入用户 Application Support。
- [ ] 只处理本任务改动；不得批量撤回或提交其他工作树内容。
