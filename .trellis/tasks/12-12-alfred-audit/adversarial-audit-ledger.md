# Alfred 两任务对抗审计台账

审计日期：2026-12-13。裁决员：Codex（独立复核）。范围：两份当前规划任务的 `prd.md`、`design.md`、`implement.md`、`implement.jsonl`、`check.jsonl`、`task.json`，Round 1/2 审计报告，以及现有 MacDevPilot 源码。仅执行只读检索和行号复核；未读取秘密、Keychain、用户文件、`.env` 或会话日志；未修改业务代码。

## 裁决规则与去重口径

- `valid`：当前 artifact 仍有可复核缺口或与已签署上游合同冲突。
- `needs-decision`：需要业主/协调方签署，签署前仍视为未闭环。
- `invalid`：旧 finding 的原始断言已被当前 artifact 充分改写，且不再作为独立风险计数。
- 同一风险跨 Blue、Red、MiniMax 报告只计一次。旧 High 按 Round 2 形成的五条主线逐条复核：B-02、B-04、B-05、B-06、B-07。

## 总结

**最终裁决：REVISE。** 五个旧 High 均仍 active（5 valid、0 invalid）；因此不能 APPROVE。Medium 去重后共 14 条：13 条 active（11 valid、2 needs-decision），1 条 invalid（R2-016）。

## 五个旧 High 的当前行号裁决

| 旧 ID | 当前状态 | 当前证据（以本次读取行号为准） | 裁决理由 |
|---|---|---|---|
| **B-02** Track B S3 范围与解锁 | **valid** | `WFG/design.md:7,20,27` 将定时器、事件和睡眠唤醒移出当前实现；但未写入已签署 S3 的时区/DST、租约、冲突 fail-closed、唤醒补跑及独立签署条件。`WFG/implement.md:16` 说定时器/事件不实现，`:19` 仍称睡眠唤醒保持单独门禁。 | 范围方向已修正，但实现者仍缺一组可签署的 S3 解锁合同，且 implement 文案有残余冲突。不能关闭。 |
| **B-04** A′ 单面板、热键、设置与跨任务协议 | **valid** | `FSP/design.md:4,21` 仅在文件搜索侧声明统一 QuickCommand 和 BLOCKED；`WFG/design.md:7,25` 仍列 keyword/menu/hotkey，但未冻结网关侧精确命令词、热键注册表归属或面板仲裁；`WFG/implement.md:4` 只写统一入口；`FSP/implement.md:11` 与 `WFG/implement.md:14` 各自要求设置 UI。源码现状：`SettingsWindowController.swift:124-131,182-187` 仍为五项 segmented Picker、`maxWidth: 400`；`MacDevPilotApp.swift:184-206` 仍由四路 CombineLatest4 控制现有面板优先级。 | 文件搜索侧的 BLOCKED 声明不能替代网关侧交付归属和全局仲裁合同；设置导航与现有优先级也未形成单一可执行前置。不能关闭。 |
| **B-05** 网关预算、ATS 与协议阶段 | **valid** | `WFG/design.md:12` 当前数值为请求 16 KiB、响应 16 MiB、单帧 64 KiB、4096 事件、30s/120s、一次重试且拒绝 3xx；但 `WFG/prd.md:9,12` 与 `WFG/design.md:12,20` 对 Responses 阶段仍有“已确认/P1/P2”冲突。发布源码 `apps/mac-devpilot/Apps/MacDevPilot/Info.plist:25-35` 只对 `127.0.0.1` 放行 HTTP。`ConfigurationValidation.swift:183-211` 接受 `localhost`、`::1` 和整个 127/8，未形成该任务三态 trust class 与发布 ATS 的统一合同。 | 预算回归已修正，但 Responses 阶段、localhost/::1 ATS、分类主体、endpoint revision 失效及发布策略仍未冻结。不能关闭。 |
| **B-06** 文件预览与硬排除安全链 | **valid** | `FSP/design.md:10,24,27,36` 同时存在正文读取预算（4 MiB/256 KiB）、P1 预览和“预览字节限制仅适用 P1/MVP 仅元数据”的范围张力；`:11,21,27` 对动作有重验，但未把预览读取固定为同一身份/描述符链并给出脱敏失败合同；`:18` 仍称一般排除清单可配置，`:38-39` 才固化不可移除硬排除。 | 硬排除名单已补齐，但预览语义、身份复核、脱敏和普通硬链接/TOCTOU 负面矩阵仍不可执行。不能关闭。 |
| **B-07** 性能与可执行验收 | **valid** | `FSP/design.md:32` 有 10 万文件、冷/热 `N>=30`、heartbeat、报告路径；但未冻结树深度、扇出、Unicode/链接比例、索引条数与字节上限、冷构建预算和 arm64/Intel 分别达标口径。`FSP/implement.md:16` 列出 `swift test`、`scripts/verify.sh`、`git diff --check`，但没有仓库可核验的 `swift-format` 环境前置/NOT_RUN 规则，也未覆盖 `R-01..R-07`。 | 样本量与报告路径已改善，fixture、资源上限、构建生命周期和命令级证据仍不足以证伪验收。不能关闭。 |

## Round 2 High 去重结果

| 去重主线 | 状态 | 当前判断 |
|---|---|---|
| 出站预算、单飞、AsyncBytes 反压、无 `[DONE]` typed failure（B-05/R2-001/R2-004） | valid | `WFG/design.md:12` 有数值，但 `WFG/implement.md:10-11` 未将单在途拒绝、pull 反压、无 DONE 超限和取消错误转成逐项合同与 negative tests。 |
| 三态 trust class、ATS、代理、endpoint revision（B-05/R2-002/H-04） | valid | `WFG/design.md:12,53-57` 虽描述策略，仍未把分类主体、变更失效、localhost/::1 发布 ATS 与现有 `Info.plist:25-35` 统一成可执行判定。 |
| A′ 单面板/全局热键/设置仲裁（B-04/R2-005/H-02） | valid | 见五个旧 High 的 B-04。 |
| P0 组件归属与共享 DTO（B-03/B-04/R2-006） | valid | `WFG/design.md:34-35,47,49-50` 已列组件名和 DTO，但 `WFG/implement.md:4,22,24-25` 未给每个组件的唯一 owner、阶段交付、依赖顺序和签署证据；FSP/WFG 对文件搜索协议的 P0/P1 仍冲突。 |
| 文件预览、硬链接、TOCTOU（B-06/R2-004/R2-010） | valid | 见五个旧 High 的 B-06；普通文件硬链接策略、判定顺序、预览身份链和 negative matrix 仍缺。 |

原 Round 2 中已 invalid 且不再重复计数的 High：B-01（bookmark/无沙箱）、R2-003（文件搜索敏感上下文已纳入 DTO 与双侧 fail-closed）、R2-007（manifest 默认拒绝/逐项批准）、R2-008（provenance/ProposalDTO）。

## Medium 重新统计（去重后）

| ID | 状态 | 当前证据与结论 |
|---|---|---|
| R2-004 | valid | `FSP/design.md:10,11,24,27,36` 的预览读取、身份复核、脱敏和 MVP 范围仍未统一。 |
| R2-009 | needs-decision | `WFG/design.md:7,20,27` 未写 Track B S3 解锁签署条件；`WFG/implement.md:16,19` 有残余表述冲突。 |
| R2-010 | valid | `FSP/design.md:21,27` 有 fail-closed 方向，但普通硬链接、跨设备策略、判定顺序和预览负面矩阵未冻结。 |
| R2-011 | valid | `FSP/design.md:32-36` 有 N、heartbeat 和报告路径，但无 fixture 拓扑、索引/深度/字节上限、冷构建预算和双架构口径。 |
| R2-012 | valid | `WFG/design.md:17` 对 LiteLLM/nanobot 有部分记录，但 Flowise/n8n 与 REA 仍无同级 URL/commit/LICENSE hash、授权来源和禁装条款。 |
| R2-013 | valid | `FSP/research/codex-file-search.md:8,44,156,166` 与当前 design/source 存在 NSOpenPanel、entitlements、独立面板等矛盾；该 research 仍被 `implement.jsonl` 引用。 |
| R2-014 | valid | `FSP/prd.md:22`、`WFG/prd.md:21` 仍写死供应商且未定义 High/Medium 口径、闭环状态、轮次路径和缺失通道处理；两个 `check.jsonl` 未引用本审计产物。 |
| R2-015 | valid | `WFG/design.md:7,14,55` 未形成 `@bot` ≤20 轮、一键清空、退出清理、凭据 create/read/rotate/delete/export-deny/migrate 状态机，也未把 `EXP-01`、`CR-L2-006/007` 写入 design 门禁。 |
| R2-016 | **invalid** | `WFG/design.md:32,35` 已写 transient marker、ActionOrigin、生态白名单和 ProposalDTO；原“完全缺少这些约束”不再成立。 |
| R2-017 | valid | `FSP/design.md:33-37`、`FSP/implement.md:12` 未冻结 IME marked text、空格输入消歧、复制路径键、失败状态进出和焦点交还矩阵。 |
| R2-018 | valid | `WFG/prd.md:9`、`WFG/design.md:12,20` 的 Responses 阶段仍冲突；baseURL `/v1` 规范化、错误 taxonomy、usage、能力缓存失效和探测降级未冻结。 |
| R2-019 | needs-decision | `FSP/prd.md:17` 仅登记 `Outbound=0/Inbound=0/Subprocess=0`，未列新增本地读取信任面、触发条件、缓解、证据和签署人，也未与 WFG 出站账本合并。 |
| R2-020 | valid | `FSP/prd.md:8,11` 的 QuickCommand 现状表述仍有误导；两个 `task.json:10` 为 P2，而 `WFG/design.md:20` 自称 P0；check/jsonl 缺交叉审计引用和精确命令。 |
| R2-021 | valid | `WFG/design.md:37-47,59-60` 虽已有预算表，但 P2 能力、确认面、文件读取新增信任面和签署人尚未形成跨任务单一账本。 |

**Medium 计数：14 条总项 = 13 active（11 valid + 2 needs-decision）+ 1 invalid。** `needs-decision` 不得计为通过。

## 实现前 BLOCKED 门禁

在 High 清零并完成签署前保持 BLOCKED：

1. A′ `QuickCommandPanel`、`GlobalHotKeyRegistry`、单面板/单热键命令词、设置导航改造和现有 `CombineLatest4` 模态优先级。
2. `ConfirmationArbiter` 单槽 `{owner, proposal}`、400ms 冷却、显隐解耦、Return 不绕过确认，以及 `EgressGate` 单在途、AsyncBytes pull 反压、16 KiB 请求/64 KiB 帧/16 MiB 响应/4096 事件/无 DONE typed failure/取消合同。
3. 三态 `onDevice/privateGateway/publicCloud` 分类主体、endpoint revision 失效、proxy 清零、localhost/::1/127.0.0.1 ATS 发布策略和 100% Strict negative tests。
4. 文件预览同一身份快照/描述符链、脱敏失败退回元数据、硬排除与普通硬链接/TOCTOU 负面矩阵。
5. Track B S3 时区/DST/租约/冲突 fail-closed/唤醒补跑及独立签署；新增本地读取信任面和跨任务 Outbound/Inbound/Subprocess/确认面账本。
6. `EXP-01` 生产 Keychain ACL、`CR-L2-006/007` SecretScanner 残余门禁，以及共享 FileSearch DTO、优先级来源和可执行验收命令。

规划审计结论不代表任何业务实现、静态检查或运行验收已经完成。
