# DP-02 执行计划

## 进入条件

- [x] 已核验 DP-01 Core/构建基线；菜单与设置验收按 ADR-005 独立补验。
- [x] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [x] 用户已通过 review and start / 继续授权实施，已执行 task.py start。

## 最小实施切片

- [x] **02.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：定义 ServiceDefinition、ServiceConfiguration、ProbeEvidence、OperationResult、错误域、Adapter/openWeb 协议与 LaunchAuthorization/OwnershipVerdict。
- [x] **02.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：先写完整状态表和 FakeClock 测试，再实现状态归约、同服务 actor single-flight 与 Reconciling。
- [x] **02.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：定义 schemaVersion=1、范围/唯一 ID/token/loopback 校验和信任摘要；核验 Yams 许可证与 Swift 6 兼容版本后精确锁定依赖。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

实际验证通过 verify.sh unit/build/smoke 与 build-app.sh；29 个 Swift Testing 用例，详见 apps/mac-devpilot/docs/evidence/DP-02/verification.json。以下过滤命令可用于定位，不能把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter Domain
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --filter ConfigSchema
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [x] Given/When/Then 全部有证据；检查 G-02, G-08, G-10 对应项。
- [x] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。子任务仅验收本阶段证据贡献；完整 Gate 由 DP-09 聚合，不能要求未来模块先通过。
- [x] 保持接口兼容或一并撤回尚未被依赖的协议与 fixture；不修改用户配置文件。
- [x] 只处理本任务改动；不得批量撤回或提交其他工作树内容。

## 实施结果

02.1～02.3 已完成。ServiceAdapter 返回原始 ProbeEvidence/OperationOutcome，由统一 reducer/coordinator 生成状态和带 ID 的 OperationResult，避免适配器自行把 CLI 退出码当状态。严格 YAML codec 从原 08.1 提前交付；DP-08 仍负责文件保留/存储/恢复。Xcode 与 SwiftPM 的 CYaml 模块可见性已验证。

独立审查发现并修复 ownership 查询失败误判 Stopped，新增回归。所有权 broker、实际执行/信号、持久化与完整 UI 仍在后续任务。DP-01 原生交互未通过，按 ADR-005 独立保留；未提交或发布，未操作用户服务。
