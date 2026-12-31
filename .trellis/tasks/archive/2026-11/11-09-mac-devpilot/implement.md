# Mac DevPilot 执行与验证计划

规划已通过复核，用户已要求 review and start。父任务管理整体需求、任务图和最终验收，实施启动具体子任务；不把父任务本身当作编码大任务。

## 顺序与工作包

WP0=DP-00；WP1=本轮规划（需用 WP0 事实复核）；WP2=DP-01～DP-08；WP3=DP-09；交付=DP-10。

| ID | 任务 | 前置依赖 | 贡献门禁证据 |
| --- | --- | --- | --- |
| DP-00 | [本机只读基线审计](../archive/2026-11/11-09-dp-00-baseline/implement.md) | 无 | G-09, G-12 |
| DP-01 | [Swift 原生工程与构建基建](../11-09-dp-01-native-scaffold/implement.md) | DP-00 | G-01, G-12 |
| DP-02 | [领域模型、状态机与配置契约](../archive/2026-11/11-09-dp-02-domain-contracts/implement.md) | DP-01 | G-02, G-08, G-10 |
| DP-03 | [受控执行器、工具发现与诊断](../archive/2026-11/11-09-dp-03-process-executor/implement.md) | DP-02 | G-03, G-07, G-09, G-12 |
| DP-04 | [Colima 多 profile 发现与生命周期](../archive/2026-11/11-09-dp-04-colima-adapter/implement.md) | DP-03 | G-02, G-09, G-10 |
| DP-05 | [Runner、tmux 所有权与 dsh 生命周期](../11-09-dp-05-tmux-dsh/implement.md) | DP-03, DP-06, DP-08 | G-02, G-03, G-04, G-05, G-09, G-10 |
| DP-06 | [TCP 监听识别与安全终止](../11-09-dp-06-ports-safety/implement.md) | DP-03 | G-04, G-06, G-07 |
| DP-07 | [原生菜单栏、设置与安全确认 UI](../11-09-dp-07-swiftui/implement.md) | DP-02, DP-04, DP-05, DP-06, DP-08 | G-10, G-11 |
| DP-08 | [配置存储、备份与安全热加载](../11-09-dp-08-config-repository/implement.md) | DP-02, DP-03 | G-03, G-08, G-10 |
| DP-09 | [隔离集成、故障注入与 P0 验收](../11-09-dp-09-acceptance/implement.md) | DP-04, DP-05, DP-06, DP-07, DP-08 | G-01, G-02, G-03, G-04, G-05, G-06, G-07, G-08, G-09, G-10, G-11, G-12 |
| DP-10 | [本地应用交付与条件发布](../11-09-dp-10-local-delivery/implement.md) | DP-09 | G-01, G-10, G-12 |

规范依赖在 `docs/mac-devpilot/planning/dag.json`，不是原始表格的数字顺序。合法顺序示例：00 → 01 → 02 → 03 → (04、06、08) → 05 → 07 → 09 → 10。
Trellis `children` 不强制 DAG；执行者在 start 前核验每个前置任务的验收证据。不能仅凭文件存在或 task status 推断功能通过。

## 可独立验收的切片

各任务 implement.md 包含三个 S/M 切片、具体 Given/When/Then 和拟执行命令。先执行该切片的负向/行为测试，再实现；超过一个单元则细分为子任务。所有验证记录源码行，不提前编造不存在的行号。
DP-04/06/08 可在接口冻结后并行。禁止并行修改 Xcode 项目、Package.swift/Package.resolved、共同协议和同一份基线 fixture；由一个主实施者集成。

## 检查点

- [x] C0：DP-00 基线、只读命令退出码、未知项与禁止动作边界。
- [ ] C1：DP-01～03 工程可编译，状态/schema/argv/timeout/IO/日志负向测试通过。
- [ ] C2：DP-04/06/08 契约测试通过，身份、原子配置和安全拒绝行为可复现。
- [ ] C3：DP-05 隔离生命周期通过；DP-07 界面、配置接线与安全确认完整。
- [ ] C4：DP-09 原始 18 个用例和补充用例，G-01～G-12 逐项 evidence；目标 Mac 资源/可访问性记录。
- [ ] C5：DP-10 本地 .app 与回滚指南；正式分发独立标记。

## 验证命令合同

unit/scaffold/build/bundle/smoke/native-ui 和 build-app 入口已建立；完整 contract/integration/ui/all 尚未完成，不能把拟执行命令当通过证据。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore
apps/mac-devpilot/scripts/verify.sh unit
apps/mac-devpilot/scripts/verify.sh contract
apps/mac-devpilot/scripts/verify.sh integration --suite tmux
apps/mac-devpilot/scripts/verify.sh integration --suite ports
apps/mac-devpilot/scripts/verify.sh ui
apps/mac-devpilot/scripts/verify.sh all
apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local
```

Xcode Scheme 固定 MacDevPilot；构建分别验证 Debug/Release × arm64/x86_64；测试不得把无用例/未包含在 Scheme 中当作通过。Swift 6 并发诊断启用，配合源码静态检查禁止 Shell/同步主线程 IO；不为此偷偷安装 lint 依赖。
UI/Integration 使用原生 macOS runner；其他系统结果只标有限测试。每条实际命令用参数数组或正确引用执行，保留真实 exitCode，不用 shell pipeline 吞掉构建失败。

## 证据合同

每个 Gate 保存 requirementIDs、caseIDs、codeRefs(path:line)、command+cwd、startedAtUTC、OS/arch/Xcode/Swift/CLI versions、exitCode、summary、artifact path/hash、PASS/FAIL/BLOCKED。
规划验证和产品测试分别汇总。只有全部必需 Gate 和实机项通过才给产品 PASS；任何 P0 FAIL 优先，缺失必要环境/授权/证据则 BLOCKED。

## 回滚及后续准入

每任务回滚方式见其 design.md。配置保留 last-known-good/备份，界面可退到只读，测试资源仅按创建记录清理。正式包回滚不删除用户 Application Support。
已按实施指令从 DP-00 开始，只读基线完成后归档（--no-commit），DP-01 原生交互独立补验；按 ADR-005 完成 DP-02；DP-05 当前仅做纯 Core 授权/只读切片；完整生命周期先等 DP-06、DP-08 验收。真实服务操作的明确授权与普通本地开发授权不同。

## 子任务与整体验收的区别

各子任务只对其 Given/When/Then 和本阶段可产生的 Gate 证据负责。DP-00 的工具发现证据支持 G-09，命令元数据支持 G-12，但不要求适配器或全产品 Gate 已通过才允许完成 DP-00。
DP-01～DP-08 同理：交付局部证据即可解除对应依赖；只有 DP-09 汇总完整 G-01～G-12，DP-10 对最终交付包重新核验受影响项。不得把尚未到期的整体验收项当早期任务失败，也不得把局部通过冒充完整 Gate PASS。
