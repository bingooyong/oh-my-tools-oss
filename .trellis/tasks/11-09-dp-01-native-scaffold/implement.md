# DP-01 执行计划

## 进入条件

- [x] DP-00 只读基线已完成并独立复核，证据见 planning/baseline.md。
- [ ] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [x] 用户已明确要求 review and start，授权进入本地实施。

## 最小实施切片

- [x] **01.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：创建 Swift 6/macOS 14 的 Package、App 与 Runner target；固定 App Scheme 为 MacDevPilot。
- [x] **01.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：配置 LSUIElement、Debug/Release、arm64/x86_64 编译和 helper bundle 路径；不引入 XcodeGen 等未授权依赖。
- [x] **01.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：建立本地 verify/doctor/build-app 命令入口、CI 定义和文档入口；注册 Trellis 原生包与规范，绑定规划 ADR。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

以下是**拟执行命令**，本轮未执行。脚本入口、Scheme 和测试类过滤名由 DP-01/对应实现任务建立并核验，不得把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
xcodebuild -list -project apps/mac-devpilot/MacDevPilot.xcodeproj
xcodebuild -project apps/mac-devpilot/MacDevPilot.xcodeproj -scheme MacDevPilot -configuration Debug -destination "generic/platform=macOS" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [ ] Given/When/Then 全部有证据；检查 G-01, G-12 对应项。
- [ ] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。子任务仅验收本阶段证据贡献；完整 Gate 由 DP-09 聚合，不能要求未来模块先通过。
- [ ] 按本任务补丁或独立提交撤回新增原生工程；不回滚 ToolDock、pnpm lock 或已有 CI。
- [ ] 只处理本任务改动；不得批量撤回或提交其他工作树内容。

## 2026-11-09 当前结果

实现切片已落盘，Core 2 tests、四组合构建、bundle/helper、App smoke、本地 universal ad-hoc 包与静态检查通过。独立复核无阻断代码问题。任务保留 in_progress，等待菜单/设置实际交互验收；详见 apps/mac-devpilot/docs/ACCEPTANCE.md。未提交、未发布、未操作用户服务。
