# WP11 TLS 与公有证书只读诊断

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.4
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

通过公开 Security/Network API 诊断公有证书、TLS握手、主机名与信任链。

## Evidence and source

- [08-TLS-PKI-Inspector.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块PRD-SDD/08-TLS-PKI-Inspector.md)
- [08-TLS-PKI-SDD.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/02-模块SDD/08-TLS-PKI-SDD.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

- [WP2 共用底座与原生主窗口](../11-14-v2-wp2-foundation/prd.md)

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- PEM/DER 公有证书解析与边界校验
- 用户输入目标的DNS/TCP/TLS有界探测
- SAN/expiry/trust/chain/协议报告与原生页面

## Acceptance criteria

- WP11-AC1: 有效/过期/域名错误/不可信/链不全结果分开
- WP11-AC2: DNS/TCP超时/取消与证书错误分开
- WP11-AC3: 不关闭系统TLS校验，不导出/读取私钥
- WP11-AC4: P0不支持P12私钥容器；仅合成CA与本地TLS测试服务

- 门禁：Q-003, Q-006, Q-010, Q-013, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-008, G-003, G-008, E2E-06
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。


## 2026-12-10 rescoping (desktop assistant plan v2.0, owner sign-off Q-04/Q-12)

**Cut from Track A.** TLS/certificate diagnostics are out of scope per DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md §1.2. Do not start without a new scope decision.
