# 06 · Pattern 05 只读批评与审查报告（Critic Review — Round 1）

> **审查角色**：`verifier`（Pattern 05 独立只读批评者）  
> **审查范围**：`docs/mac-devpilot/design/jarvis-cyber-companion/` 下全部 6 份文档（`01`–`05` + `PRD.md`），对照真实仓库源码（`GatewayContracts.swift`、`LocalInferenceGuard.swift`、`SettingsWindowController.swift`、`DevPilotAppearance.swift`）与 [ui-design-system.md](../../../../.trellis/spec/mac-devpilot/native/ui-design-system.md)  
> **文件权限**：对 `01`–`05`、`PRD.md` 及一切仓库源码严格只读；仅写入本报告  
> **审查结论**：**`APPROVED`（Round 2 / max 2 轮 — 全部 12 项 `CR-001`–`CR-012` 已独立复核闭环，0 未决 High/Med/Low）**。

---

## 1. 审查总览与评分

| 维度 | 评估 | 说明 |
| --- | --- | --- |
| **Jev `.publicCloud` 与 `EgressGate` 隔离** | ⚠️ 需修订 | 正确识别了 `GatewayContracts.swift:407–414` 与 `:526–533`，但**漏掉了 `EgressGate` 单飞（single-flight）与并发 Jev/LLM 的 `.busy` 碰撞**（`CR-005`），且 `04` 硬编码锁死单域名漏掉 `api.us.typesafe.ai`（`CR-002`） |
| **单调安全不变量（隐私 / 晋升 / R2–R3）** | ✅ 强 | 全部文档统一落实 `effectiveRisk = max(ruleRisk, jevRisk)`、第三方禁自动晋升、`taintedByL0` 零字节外发；仅需收口阈值与常量单一真相源（`CR-006`） |
| **多形态形象 `WKWebView` 离线与能耗** | ⚠️ 需修订 | `WKURLSchemeHandler` + `nonPersistent()` + 零外网 CSP 方案扎实，但 `enableSubtitleOverlay` 默认值在 `02`/`05` 冲突（`CR-001`），且 `02` 缺 `webViewWebContentProcessDidTerminate` 与严格解码细则（`CR-010`） |
| **`16 KiB` Prompt Packer 与 SQLite DDL** | ⚠️ 需修订 | `CHECK` 硬锁与 UTF-8 安全截断出色，但 `01` `'companion_chat'` 与 `03` DDL `CHECK` `'dialogue'` 撞车（`CR-011`），轨道 B 上限 `48 KiB` vs `40 KiB` 冲突（`CR-003`），`03` 使用浮动 `jev-latest`（`CR-004`） |
| **`ui-design-system.md` / 零耦合 / 行号准确性** | ⚠️ 需修订 | `05` 遵守了 4 Tab 胶囊栏与静态零定时器缩略图，但侧栏 `accessibilityIdentifier` 误写（`CR-007`）、`SettingsWindowController.swift:281` 误指（实为 `:301`，`CR-008`）、`05` 漏 Jev 区域与熔断统计 UI（`CR-009`） |

---

## 2. 审查发现清单（`CR-001`–`CR-012`）

### `High` 级（阻断编码，必须修复）

| 编号 | 归属文档 | 问题描述与精确证据 | 修复要求 |
| --- | --- | --- | --- |
| **`CR-005`** | `01` / `04` / `PRD` | **架构级缺陷：`EgressGate` 单飞租约导致 Jev 与云端 LLM 并发碰撞 `.busy`**：直读 `GatewayContracts.swift:517` 可见 `EgressGate.acquire` 强制 `guard flight == nil else { throw EgressGateError.busy }`（严格 single-flight）。若 Jev 客户端与 `OpenAICompatibleGateway` 共用同一个 `EgressGate` 实例，**在任意一次云端 LLM 流式回复（2–10s）或并行心跳/记忆重排期间，所有 Jev 调用都将因 `.busy` 瞬间失败并静默降级 `.localRule`**。`01` §5 `JEV-INT-02`（“50 并发 `decide` 压力测试：`EgressGate` 单飞租约正常”）也存在自相矛盾。 | 明确二选一并在 `01`/`04`/`PRD` 写死：**① 为 `CompanionDecisionEngine` 分配独立的 `jevEgressGate`（推荐，与 LLM 流完全解耦）；② 或扩展 `EgressGate` 按 destination 支持有界并发（LLM 流保持 `1`，无状态 Jev 短请求 `<= 4`）**；更新 `JEV-INT-02` 与 `PRD.md` §7 `MVP-02/03` 并发回归断言。 |
| **`CR-002`** | `04` | **跨文档域名白名单冲突：`04` 硬编码锁死单域名，导致美区节点 `api.us.typesafe.ai` 被误杀**：`01` §1.1/§2.1 与 `PRD.md` §4/§6 均支持 `globalDefault` (`https://api.typesafe.ai/v1`) 与 `usOnly` (`https://api.us.typesafe.ai/v1`, `1.1×`)；但 `04` §3.2 & §4.3 `EgressEndpointMode.jevSystemOne` 强制要求 `profile.baseURL == "https://api.typesafe.ai/v1"` 与 `url.absoluteString == "https://api.typesafe.ai/v1/systemone"`，用户切美区将直接抛 `.endpointChanged`。 | `@data-connectors` 在 `04` §3.2/§4.3/§5 `NEG-EGR-03` 中将白名单扩展为精确集合 **`{"https://api.typesafe.ai/v1", "https://api.us.typesafe.ai/v1"}`**（均要求 `POST /systemone` 与 `.publicCloud`）。 |
| **`CR-001`** | `02` / `05` | **跨文档默认值冲突：`enableSubtitleOverlay` 默认关 vs 默认开**：`02` §4 `AvatarAppearanceProfile` 定义 `public var enableSubtitleOverlay: Bool = false // 默认关`；而 `05` §1.2 分区 ① 写 `显示独立字幕浮层：Toggle .switch（默认开…）`。 | 统一为 **`false`（默认关）**以守住默认零额外浮层开销不变量；若用户希望随语音自动弹出，应在开启全双工语音时由用户显式打开。 |
| **`CR-003`** | `03` / `04` | **跨文档上限冲突：轨道 B `onDeviceExtended` 为 `48 KiB` 还是 `40 KiB`**：`03` §3.1 定义 `CompanionPromptBudget.onDeviceExtended.maxTotalBytes = 49_152`（`48 KiB`）；`04` §4.3 B #2 却写成 `<= 40 KiB`。 | `@memory-soul` 与 `@data-connectors` 统一为单一常量（推荐 **`48 KiB` / `49_152 B`**，匹配 16k 中文上下文 `[推导估算]`）。 |
| **`CR-004`** | `03` / `01` | **模型漂移与重复 DTO 分裂**：① `01` §1.1 明确要求生产 calibrated 阈值场景**固定具体版本号（如 `jev-1.14.0`）**而非浮动别名，但 `03` §5.2–§5.4 全部使用 `"model": "jev-latest"`，上游升级会令 `0.72`/`0.55`/`0.35` 阈值静默失准；② `03` §5.1 另造 `MemoryDecisionEngineKind`（`snake_case`）与 `MemoryDecisionReceipt.degradedReason: String?`，与 `01` §2.1 的 `DecisionEngineKind`（`camelCase`）及强类型 `DecisionDegradedReason` 枚举重复分裂。 | `@memory-soul` 在 `03` §5 中改为复用 `01` 的 `DecisionEngineKind` / `DecisionDegradedReason` / `DecisionReceipt`，并将 `"model"` 改为固定版本常量 `jev-1.14.0`（注释说明仅开发调试可用 `jev-latest`）。 |

### `Med` 级（影响实现正确性/合规一致性，应一并修复）

| 编号 | 归属文档 | 问题描述与精确证据 | 修复要求 |
| --- | --- | --- | --- |
| **`CR-006`** | `01` / `03` | **Jev 阈值与重排条数不一致**：① 晋升阈值：`03` §5.3 为 `>= 0.72`，`01` 包 4 为 `>= 0.78`；② 隐私收紧阈值：`03` §5.3 为 `>= 0.35`，`01` 包 3 为 `>= 0.55`；③ 重排候选上限：`03` §5.2 为 `10` 条，`01` 包 4 为 `8` 条；④ 静态倒计时：`02` §2.1 光团为 `10s`、`05` §1.2 为 `15s`。 | 统一收口为单一配置常量表（建议：**隐私收紧 `>= 0.40`、重排上限 `Top-8`、晋升 `>= 0.75`、光团 `10s`/桌宠 `15s` 并写清各自周期**）。 |
| **`CR-007`** | `05` | **侧栏 `accessibilityIdentifier` 与仓库真实实现不符**：直读 `SettingsWindowController.swift:728` 为 `.accessibilityIdentifier("devpilot.settings.pane.\(pane)")`（Swift `enum` 插值输出 `devpilot.settings.pane.companion`），而 `05` §1.4 误写为 `devpilot.settings.nav.companion`。按 `05` 编写 UI harness 将找不到侧栏按钮。 | `@agent-automation` 修正 `05` §1.4 为 **`devpilot.settings.pane.companion`**。 |
| **`CR-008`** | `05` / `PRD` | **源码行号误引（差 20 行）**：直读 `SettingsWindowController.swift`：`contentMinSize = NSSize(width: 720, height: 520)` 实际位于 **`:301`**，而非 `05` §1.1 与 `PRD.md` 顶部所写的 **`:281`**（`:281` 是 `collectionBehavior.insert(.fullScreenPrimary)`）。另核实 `GatewayContracts.swift`：`enum GatewayConnectionPolicy` `:399`、`.localOnly` `:404–406`、非 `.userLiteral` `:407–409`、`.strict` `:410–414`、`EgressGate.acquire` `switch method` `:527–531`（`:526–533` 含声明与闭合括号）；`LocalInferenceGuard.swift`: `enum :51`、`maxPromptBytes :52`、`maxScanBytes :53`。 | `@agent-automation` 修正 `05` §1.1 与 `PRD.md` 中的 `:281` → **`:301`**。 |
| **`CR-009`** | `05` | **UI 缺项与徽章准确性**：① `05` §1.2 分区 ③ 漏掉了 `01` §6.4 要求的 **Jev 区域选择（全球默认 vs 美区 `1.1×`）** 与 **脱敏统计（估算 tokens/费用/降级分布）**；② 分区 ② 将 `SOUL.md`/`IDENTITY.md` 标为 `不含隐私`，建议补注“MVP/V1 仍锁本机处理，待 V2 `.personaContract` 白名单启用后才可随云端下发”，防误导用户。 | `@agent-automation` 在 `05` §1.2 分区 ②/③ 补齐对应控件与 `accessibilityIdentifier`（如 `.regionPicker` / `.usageSummaryRow`）及 V1 说明文案。 |
| **`CR-010`** | `02` | **`vrm3DCompanion` 缺崩溃回调与严格解码细则**：`02` §4.1 规定“WebKit 崩溃连续 ≥2 次降级 `sciFiBreathingOrb`”，但 §3.3 未明示绑定 **`WKNavigationDelegate.webViewWebContentProcessDidTerminate(_:)`** 与计数器重置窗口（如 60s 内连续 ≥2 次）；`AvatarAppearanceProfile` 未明示拒绝未知键/越界 `scale`/`opacity`（对齐 `window-management.md` 严格解码）。 | `@voice-companion` 在 `02` §3.3/§4.1 补充崩溃回调生命周期与严格解码边界。 |

### `Low` 级（工程整洁度与测试补齐）

| 编号 | 归属文档 | 问题描述 | 修复要求 |
| --- | --- | --- | --- |
| **`CR-011`** | `01` / `03` / `04` | **枚举值命名与 SQLite `CHECK` 撞车**：① `01` 包 4 JSON 使用 `sourceKind: "companion_chat"`，而 `03` DDL `memory_items.source_kind` `CHECK` 仅允许 `'dialogue'`（直接入库将触发 `CHECK constraint failed`！）；② `03` DDL `source_kind` 漏了 `04` 的 `'local_files'`；③ `04` `ConnectorTrustLevel` 用 `userAuthoredLocal` vs `03` DDL `user_explicit` / `trusted_local`。 | 统一 `sourceKind` 与 `trustLevel` 枚举值与 DDL `CHECK` 清单（在 `03` 补 `'local_files'` 与 `'user_authored_local'` 映射表，在 `01` 把 `"companion_chat"` 改为 `"dialogue"`）。 |
| **`CR-012`** | `PRD` | **验证矩阵漏项**：`PRD.md` §7 `MVP-02/03` 缺“Cloud LLM 长流 + Jev 短请求并发不触发 `.busy`”测试；`V1-03` 缺“模拟 WebContent 进程崩溃 2 次自动降级光团且语音不断流”断言。 | `@agent-automation` 同步补入 `PRD.md` §7。 |

---

## 3. Round 1 已核实通过的亮点（无需改动）

- **`GatewayContracts.swift:407–414` & `LocalInferenceGuard.swift:52–53`** 边界被全部 6 份文档准确遵守，零绕过 `EgressGate` 直连 `URLSession` 的野路径。
- **`03` SQLite `reflection_proposals` DB 级 `CHECK`** 与 **`04` `allowsNightlyAutoPromotion`** 双重硬锁 `wechat`/`wecom`/`email`/`untrusted_external`。
- **`02` `WKWebView` 离线零外网 CSP** 与禁用私有 `allowFileAccessFromFileURLs`，全 MIT 协议洁净、零内置未授权 VRoid 资产。
- **`05` 避开 4 项 `.segmented`、使用静态零定时器缩略图、零 `Pet*.swift` TCC 污染**，完美守住 `ui-design-system.md` 与 `HANDOFF.md` `~0.1%` idle CPU 基线。
- **Jev 原语精度**：`01` / `03` / `PRD` 均正确区分 `noul` 无独立 `confidence` 字段，绝不伪造 API 返回值。

---

## 4. Round 2 复审关闭矩阵（`APPROVED`）

| 发现编号 | 等级 | 责任文档与关闭消息 | 复核验证结论 |
| --- | --- | --- | --- |
| **`CR-001`** | High | `02` (#33) / `05` (#35) / `PRD` (#35) | 已统一 `enableSubtitleOverlay = false` 默认关，复核通过 |
| **`CR-002`** | High | `04` (#32) / `01` (#34) / `PRD` (#35) | 已统一精确双域名集合 `{"https://api.typesafe.ai/v1", "https://api.us.typesafe.ai/v1"}`，复核通过 |
| **`CR-003`** | High | `03` (#36) / `04` (#32) / `PRD` (#35) | 已统一轨道 B `onDeviceExtended` 为 `48 KiB`（`49_152 B`），不改 `LocalInferenceGuard.swift:52` |
| **`CR-004`** | High | `03` (#36) / `PRD` (#35) | 已改为固定版本 `jev-1.14.0` 并复用 `01` `DecisionEngineKind` / `DecisionDegradedReason` / `DecisionReceipt` |
| **`CR-005`** | High | `01` (#34) / `04` (#32) / `PRD` (#35) | 已分配独立 `jevEgressGate`（LLM=1 / Jev 有界并发 `<= 4`）消除 `.busy` 碰撞，复核通过 |
| **`CR-006`** | Med | `01` (#34) / `02` (#33) / `03` (#36) / `05` (#35) / `PRD` (#35) | 已统一隐私收紧 `>= 0.40`、重排 `Top-8`、晋升 `>= 0.75` 及静止周期（光团 `10s`/桌宠 `15s`） |
| **`CR-007`** | Med | `05` (#35) | 已修正侧栏 ID 为 `devpilot.settings.pane.companion`（匹配 `SettingsWindowController.swift:728`） |
| **`CR-008`** | Med | `05` (#35) / `PRD` (#35) | 已修正 `SettingsWindowController.swift` `contentMinSize` 行号 `:281` → **`:301`** |
| **`CR-009`** | Med | `05` (#35) / `PRD` (#35) | 已补齐 Jev 区域选择、脱敏统计行与 MVP/V1 `SOUL.md`/`IDENTITY.md` 锁本机说明 |
| **`CR-010`** | Med | `02` (#33) | 已补 `webViewWebContentProcessDidTerminate`（60s 内连续 `>= 2` 次降级光团且不断语音）与严格解码边界 |
| **`CR-011`** | Low | `01` (#34) / `03` (#36) | 已改 `"dialogue"` 并在 DDL `CHECK` 补 `'local_files'` 与 `ConnectorTrustLevel` 映射注释 |
| **`CR-012`** | Low | `PRD` (#35) | 已补 `MVP-02/03` 并发无 `.busy` 与 `V1-03` WebContent 崩溃降级断言 |

**最终准入状态**：设计包 `docs/mac-devpilot/design/jarvis-cyber-companion/`（`01`–`06` + `PRD.md`）**达到可进入 `MVP-01` 编码实现的就绪标准（`APPROVED`）**。
