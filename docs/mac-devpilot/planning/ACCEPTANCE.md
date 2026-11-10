# Mac DevPilot 验收账本（规划初始化）

2026-11-09 更新：**产品结论 BLOCKED（完整功能尚未实现）**。DP-00 已完成，DP-01 骨架已有构建/测试/启动证据，详见 ../../../apps/mac-devpilot/docs/ACCEPTANCE.md。规划检查记录仍保留在 PLAN-VALIDATION.md。
下表区分当前骨架的贡献与完整产品门禁；BLOCKED 表示完整要求的代码/环境/证据尚未建立，不代表已发现产品失败。

| Gate | 当前状态 | 原因 | 负责任务 |
| --- | --- | --- | --- |
| G-01 | PASS（当前骨架） | Debug/Release × arm64/x86_64 全部 exit 0；交付时须重验 | DP-01、DP-10 |
| G-02 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-02、DP-04、DP-05 |
| G-03 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-03、DP-05、DP-08 |
| G-04 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-05、DP-06 |
| G-05 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-02、DP-05 |
| G-06 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-06 |
| G-07 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-06 |
| G-08 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-02、DP-08 |
| G-09 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-03、DP-04、DP-05 |
| G-10 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-02、DP-05、DP-07 |
| G-11 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-07 |
| G-12 | BLOCKED | NOT_RUN：尚未实现和执行 | DP-00、DP-09 |

## 单条证据字段

```json
{
  "gate": "G-06",
  "requirementIDs": ["F-007"],
  "caseIDs": ["T-PORT-02"],
  "status": "BLOCKED",
  "reason": "NOT_RUN",
  "codeRefs": [],
  "command": null,
  "cwd": null,
  "startedAtUTC": null,
  "environment": {"os": null, "arch": null, "xcode": null, "swift": null, "toolVersions": {}},
  "exitCode": null,
  "summary": "未执行，不能填写退出码 0",
  "artifacts": []
}
```

运行后 artifacts 记录脱敏文件的路径和摘要/hash，codeRefs 记录真实 path:line。真实进程动作还需具体授权和操作前后状态记录；不得把 secret 写进命令或证据。

## 分层报告

| 层级 | 当前状态 | 完成条件 |
| --- | --- | --- |
| 领域/配置/执行单元及契约 | BLOCKED | 完整正负向用例，测试数大于零 |
| 隔离 macOS 集成 | BLOCKED | 临时目录、独立 socket、动态端口、所有权清理 |
| 目标 Mac 只读验证 | BLOCKED | WP0 与 Colima/lsof/tmux 版本相关探测 |
| 目标 Mac UI/性能/可访问性 | BLOCKED | 多屏、明暗、键盘/VoiceOver、资源与 p95 记录 |
| 真实 Colima/dsh 生命周期 | BLOCKED | 另行明确授权后验证，不借用真实 3080 做破坏测试 |
| 本地 .app 交付 | 骨架包已生成；MVP 仍 BLOCKED | 骨架构建/helper/启动通过，配置与完整生命周期待后续 |
| Developer ID/公证/DMG/外部分发 | BLOCKED（条件项） | 具备凭据与明确发布/上传授权；不作为本轮本地交付承诺 |

## 聚合规则

1. 任意必需 P0 FAIL → 最终 FAIL。
2. 无 FAIL，但必需 Gate/目标 Mac 验证缺证据 → 最终 BLOCKED。
3. 全部必需项通过 → 本地 MVP PASS。
4. 条件分发不影响“本地包”单独结论，但不能因此声称正式分发完成。
5. 规划校验、Linux 模拟、截图和单一退出码均不能替代目标 Mac 的完整验收。

## 最终报告合同

A 环境/代码审计；B ADR 与权衡；C 各阶段状态及已有本地 commit；D G-01～G-12；E 风险/未知/未完成；F 构建/运行/配置/诊断/回滚；G PASS/FAIL/BLOCKED。

DP-01 当前只有 2 个 Runner metadata 白名单用例，以及 bundle/启动/脚本合同检查；不计作原始18个业务用例已完成。菜单/Settings交互未自动验证，任务保持in_progress。
