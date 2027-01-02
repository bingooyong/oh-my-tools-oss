# 01 · TypeSafe AI Jev System-1 决策引擎与本地零泄漏回退架构

> **文档角色**：`jev-architect`（Pattern 03 并行设计 · 决策层规格书）  
> **所属系列**：`Mac DevPilot × 赛博伴侣（Jarvis Cyber Companion）` 设计规格书  
> **对齐基准**：  
> - [调研总报告](../../research/jarvis-cyber-companion/README.md)  
> - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift`（重点核对 `GatewayConnectionPolicy.validate` `:399–414` 与 `EgressGate.acquire` `:513–545`）  
> - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LocalInferenceGuard.swift`（重点核对 `maxPromptBytes = 16 KiB` / `maxScanBytes = 64 KiB` `:51–53`）  
> - `~/.agents/skills/typesafe-ai/SKILL.md`  
> **证据标注**：`[实测基线]`（来自仓库源码、官方公开文档或已核实基准测试）、`[推导估算]`（基于链路/流量假设推算）、`[待业务拍板]`（需产品/预算/安全签字确认的阈值与策略）。  
> **源码修改边界**：本文档为纯设计规格与 Delta Spec，**不修改**任何仓库源码。

---

## 0. 架构定位与核心安全原则

在 Mac DevPilot 赛博伴侣中，**TypeSafe AI Jev（System One）** 不负责生成自然语言回复，也不替代本机或云端 System-2 LLM；它只充当**快速、类型化、可校准的概率判断原语层**，把“路由 / 情绪感知 / 风险提示 / 记忆重排 / 主动开口门控 / 回复质量复核”从脆弱的 LLM Prompt-and-Parse 中剥离出来，交给**代码拥有流程与安全底线、模型只提供语义常识**的混合架构。

贯穿全篇的 5 条硬不变量：

1. **闭源云端定性**：Jev 权重闭源且无官方本机/私有化部署路径，因此在 `EgressGate` 与 `GatewayTrustClass` 中**必须强制归类为 `.publicCloud`**，永不得伪标为 `.onDevice` 或 `.privateGateway`。
2. **零泄漏短路（Zero-Byte Guarantee）**：只要当前会话 `taintedByL0 == true`、来源含任何 `localOnly`/`.strict`/非 `.userLiteral` 数据、命中 `ClipboardSecretScanner`，或用户启用纯本机模式，**零字节送往 `api.typesafe.ai` / `api.us.typesafe.ai`**，立即在进程内切到 `LocalRuleAndLLMDecisionFallback`。
3. **单调安全不变量（Monotonic Safety Invariants）**：
   - **隐私与出站**：Jev 只能**收紧/升级**风险提示（`L2 → L1 → L0`、`untainted → tainted`），**绝不能**把代码规则判定的 `L0` / `secret` 降级放行。
   - **记忆晋升**：`source_kind IN ('wechat', 'wecom', 'email', 'web_search', 'clipboard', 'untrusted_external')` 硬锁禁自动晋升至 `USER.md` / `MEMORY.md`，Jev 高分也不得解锁。
   - **Computer Use 风险**取 `max(codeRisk, jevRiskHint)`。R2 必须鼠标单次批准，R3 释放控制交人处理，任何置信度均不可豁免。
4. **并行推测扇出（Parallel Speculative Fan-Out）**：同一 `state` 下的多个独立问题合并为单次 HTTP 请求并行评估；非关键路径决策（记忆重排、质量复核）异步化，热语音路径重叠 ASR/Smart-Turn 时间窗口执行。
5. **现行网关硬约束零绕过**：如实对齐 `GatewayContracts.swift:407–414` 与 `:526–533`、`LocalInferenceGuard.swift:52–53`，任何面向 Jev 的新路径均需通过显式 Delta Spec 评审落地，禁止偷渡。

---

## 1. TypeSafe AI Jev System-1 实时规范核实

> **检索局限性声明**：当前环境禁止直接执行 `curl`/网络脚本，实时核实通过 `search_web` 索引 `docs.typesafe.ai` 与公开技术评测完成，未直接抓取 `https://docs.typesafe.ai/llms.txt` 与各 `.md` 原始正文。因此以下字段均严格限定于搜索结果已确认的规范；**未核实的内部字段不予编造**，正式编码前须由集成开发者对照 live `docs.typesafe.ai/api.md` 做一次契约联调校验。

### 1.1 端点、模型与部署属性

| 项目 | 实时核实结果 | 标注 |
| --- | --- | --- |
| **默认 API 端点** | `POST https://api.typesafe.ai/v1/systemone`（按地理位置与负载动态路由） | `[实测基线]` |
| **美区合规端点** | `POST https://api.us.typesafe.ai/v1/systemone`（限定美区处理，**价格乘数 `1.1×`**） | `[实测基线]` |
| **鉴权与请求头** | `Authorization: Bearer <token>`、`Content-Type: application/json`、**`Accept: application/json`**（对齐 `GatewayTLSTransport.swift:126–129` `POST` 强制 `headers.count == 3`） | `[实测基线]` |
| **模型标识与别名** | `jev-latest`（指向最新稳定版，如公开文档示例中的 `jev-1.14.0`）、`jev-preview`（如 `jev-1.16.0`）；生产环境 calibrated 阈值场景建议**固定具体版本号**而非浮动别名（文档提到 LTSafe 策略提供长生命周期保障，具体支持周期以控制台为准） | `[实测基线]` |
| **权重开源 / 本机部署** | **闭源云端托管**。TypeSafe AI 未公开权重、架构或训练数据，**无官方本机/自托管部署包**。因此在 `EgressGate` 中**必须按 `.publicCloud` 管控** | `[实测基线]` |
| **社区等价开源说明** | 搜索结果中存在实现兼容 `/v1/systemone` schema 的第三方开源替代（如 Laya / OpenJev，部分 Apache-2.0），但它们**不是官方 Jev**；若 V2/V3 需评估本机轻量 System-1 推理模型，须单独走模型许可/安全性/中文校准评测，MVP/V1 不混用 | `[实测基线]` |
| **定价** | 标准输入：**`$0.042 / 1M input tokens`**（`$42 / 1B`）；输出：**`$0`（output free）**；美区端点 `api.us.typesafe.ai`：**`1.1×` 乘数（`$0.0462 / 1M input tokens`）**。注：限时促销价（如新品 50% off `$0.021/M`）不计入长期预算基线 | `[实测基线]` |
| **上下文上限** | `per_request_context`：**`64,000` tokens**（共享 `state` + 所有问题总和）；`per_question_context`：**`32,000` tokens**（`state` + 单个最长问题）。文档另提及 opt-in 长上下文头 `TypeSafe-Danger-Zone-Long-Context: true`（可扩展至 262k，代价更高且延迟更大，**伴侣实时链路禁止开启**） | `[实测基线]` |
| **速率限制** | 按组织维度同时限制 **Tokens/sec (TPS)** 与 **Requests/sec (RPS)**，超限返回 HTTP `429`（含 `retry-after`） | `[实测基线]` |
| **API 延迟表现** | 公开评测 p50 约 **`236–276 ms`**；TypeSafe 宽口径端到端估计 **`70–500 ms`**（随 `state` 长度与路由节点变化）；多问题并行共享一次 `state` 编码，增量延迟极低 | `[实测基线]` |

### 1.2 请求 / 响应契约与 3 大文本原语

顶层请求体包含 3 个主字段：`model`、`state`（支持字符串、JSON 对象或数组）、`questions`（自定义问题 ID → 问题定义对象；**问题 ID 仅给代码消费，不发给模型**，因此完整语义必须写进 `instructions` 与 `criteria`，并通过反引号路径引用嵌套状态如 `` `turn.userText` ``）。

| 原语 (`type`) | 请求关键字段 | 返回结构 | 置信度 / 校准特性 |
| --- | --- | --- | --- |
| **`choice`** | `instructions`: string（或结构化对象）；`criteria`: `{ "<option>": "<desc>" \| null }`（最多 255 项） | `{ "type": "choice", "choice": "<key>", "confidence": Double, "probabilities": { "<key>": Double } }` | `probabilities` 分布求和为 1；`confidence` 衡量分布集中度（如 3 选项：`(3 * max_p - 1) / 2`；全集中为 `1.0`，完全均匀为 `0.0`） |
| **`score`** | `instructions`: string；`criteria`: `[ "<level_0>", "<level_1>", ... ]`（有序 2–10 级，索引从 `0` 起） | `{ "type": "score", "score": Double, "confidence": Double, "legend": { "0": "..." }, "probabilities": { "0": Double } }` | `score` 为按级索引加权期望值（如 `0*0.0 + 1*0.52 + 2*0.48 = 1.48`）；`confidence` 同样反映分布集中度 |
| **`noul`** | `instructions`: string；`criteria`（可选）: `{ "true": "<desc>", "false": "<desc>" }` | `{ "type": "noul", "noul": Double }`（范围 `[0, 1]`） | **`noul` 不返回独立的 `confidence` 字段**！值本身就是 "yes" 的校准概率，`0.5` 表示"是/否概率相近（高度不确定）"，而非"中等强度" |

> **注**：公开文档另提及图像框选原语 `Box`，但本架构 MVP/V1 仅处理结构化状态与净化文本；截图帧属高敏 `L0`/`L3` 视觉数据，严禁经 Jev 云端处理。

**响应顶层结构（示例）**：
```json
{
  "model": "jev-1.14.0",
  "answers": {
    "route": {
      "type": "choice",
      "choice": "companion_chat",
      "confidence": 0.87,
      "probabilities": { "companion_chat": 0.91, "memory_recall": 0.06, "web_search": 0.03 }
    },
    "needs_backchannel": { "type": "noul", "noul": 0.78 }
  },
  "usage": { "input_tokens": 248, "output_tokens": 28 }
}
```

### 1.3 与 Mac DevPilot 现行源码约束的精确核对

直读仓库核心源码后发现 **5 项必须显式纳入 Delta Spec 的硬约束**：

| 源码位置 | 现行代码约束 `[实测基线]` | 对 Jev 接入的直接影响 |
| --- | --- | --- |
| **`GatewayContracts.swift:407–414`**<br>（`enum GatewayConnectionPolicy` 始于 `:399`） | ① `if profile.trustClass != .onDevice && origins != [.userLiteral]` 直接抛 `EgressGateError.strictDataRequiresOnDevice`；<br>② 若 `origins` 含 `.strict`，即使走 `.onDevice` 亦须满足 `evidence.verifiedLocalModelID == profile.modelID`、`evidence.forwardingDisabled == true`、`!profile.modelID.lowercased().contains(":cloud")` | Jev 属于 `.publicCloud`，因此**任何**混入非 `.userLiteral`（如 `.fileSearch`、`.clipboardFiltered`、未来 `.obsidianNote`/`.emailMessage`/`.wechatExport`/`.companionMemoryL0`）的请求都会被 `GatewayConnectionPolicy.validate` 直接拒绝；同时不得把记忆/连接器数据伪标为 `.userLiteral` |
| **`GatewayContracts.swift:517`**<br>（`EgressGate.acquire` 单槽具体 `actor`） | `EgressGate` 为单槽具体 `actor`（`private var flight: Flight?`，**并非协议**），`EgressLease` 与 `GatewayRequestApproval` 构造器为 `fileprivate`；`guard flight == nil else { throw EgressGateError.busy }` | 若 Jev 与 `OpenAICompatibleGateway` 共用 `EgressGate.shared`，**云端 LLM 流式回复期间所有 Jev 调用都将撞 `.busy` 静默降级**；且仅新建 1 个实例时第 2 个并发 Jev 仍会撞 `.busy`。须采用 **4 个单槽 `EgressGate` 组成的池（`JevEgressGatePool`，绑定槽位与 lease）**，或在 `GatewayContracts.swift` 内实现多槽并发 |
| **3 处路径白名单校验**<br>① `GatewayContracts.swift:526–533`<br>② `GatewayTransport.swift:153–163`<br>③ `GatewayTLSTransport.swift:108–139` | 3 处均独立硬编码仅放行 `GET /models` 与 `POST /chat/completions`；`GatewayTLSTarget` 还强制 `POST` 含 `Accept: application/json`（`headers.count == 3`）且固定发送 **`Connection: close`**（`:133`） | **仅改 `EgressGate.acquire` 将导致两区 Jev 请求 100% 在传输层失败**！Delta Spec 必须将端点操作模式（`POST /systemone`）同步贯穿 `EgressGate.acquire`、`PeerBoundGatewayTransport.send` 与 `GatewayTLSTarget.init`，共用精确资源表并补齐 `Accept: application/json` 请求头 |
| **`GatewayHTTPReader.swift:47–59`**<br>（响应头白名单与非 2xx 处理） | 响应头白名单不含 `retry-after`；非 2xx 直接丢弃全部响应头与正文，仅返回 `GatewayHTTPResponse(statusCode: status)` | 现行 reader **丢失 HTTP `429` 的 `Retry-After` 头**；Delta Spec 须在 `429` 时单独保留并校验合法 `retry-after`（仍丢弃错误响应正文），避免盲目硬编码冷却 |
| **`LocalInferenceGuard.swift:52–53`**<br>（`enum LocalInferenceGuard` 始于 `:51`） | `maxPromptBytes = 16 * 1_024`（`16 KiB`）、`maxScanBytes = 64 * 1_024`（`64 KiB`）；`GatewayLimits.maxRequestBytes` 同为 `16 KiB` | 虽然 Jev 云端支持 `64,000` tokens，但经 `EgressGate` 的所有请求仍**受 `16 KiB` JSON body 硬上限约束**（约 `3,500–5,000` tokens 的紧凑 UTF-8 JSON `[推导估算]`）。这恰好强迫所有决策包保持精简高效，防止 token 账单与尾延迟膨胀；**严禁**为此放宽 `16 KiB` 全局限制 |

> **关键补充**：`GatewayContracts.swift:340–345` 与 `:423–449` 强制 `.publicCloud` 必须 `https`、无 proxy（`!evidence.usedProxy`）、TLS SNI 匹配 `host`、DNS 解析结果全为公网 `.global` 地址且绑定 `connectedAddress`；`GatewayProfile` (`:72–77`) 强制 `credentialReference` 与 `baseURL` 过 `ClipboardSecretScanner`。凭据注入统一使用公开协议 **`GatewayCredentialStoring`** 与公开实现 **`InMemoryGatewayCredentialStore`**（`GatewayContracts.swift:175–197`，禁用私有 `SessionGatewayCredentials` 误称）；因 `GatewayCredentialKey`（`:149–162`）按 `SHA256(profile.baseURL)` 生成 `endpointDigest`，**切换区域（`globalDefault` ↔ `usOnly`）须清除旧条目并提示用户重新录入/重绑 API Key**，严禁静默跨端点复制凭据。

---

## 2. Swift 6 `CompanionDecisionEngine` 协议与 DTO 规范

设计目标：全部接口位于纯 Swift 模块 `DevPilotCore`（无 AppKit/TCC 依赖），严格遵循 Swift 6 `Sendable` 与 `-strict-concurrency=complete -warnings-as-errors`；HTTP 传输层通过 `DecisionTransport` 协议注入，便于单元测试 100% 离线断言零字节出站。

### 2.1 Core DTO：`SystemOneRequest` / `SystemOneQuestion` / `SystemOneResponse` / `DecisionReceipt`

```swift
import Foundation

// MARK: - Region & Profile Config

public enum JevEndpointRegion: String, Codable, CaseIterable, Sendable {
  /// 默认全球动态路由：https://api.typesafe.ai/v1/systemone (1.0x)
  case globalDefault
  /// 美国境内数据驻留：https://api.us.typesafe.ai/v1/systemone (1.1x)
  case usOnly

  public var baseURLString: String {
    switch self {
    case .globalDefault: return "https://api.typesafe.ai/v1"
    case .usOnly: return "https://api.us.typesafe.ai/v1"
    }
  }

  public var pricingMultiplier: Double {
    switch self {
    case .globalDefault: return 1.0
    case .usOnly: return 1.1
    }
  }
}

// MARK: - JSONValue (strict Sendable state carrier)

public enum DecisionJSONValue: Codable, Equatable, Sendable {
  case string(String)
  case number(Double)
  case bool(Bool)
  case object([String: DecisionJSONValue])
  case array([DecisionJSONValue])
  case null
}

// MARK: - System One Request & Question Primitives

public enum SystemOneQuestion: Codable, Equatable, Sendable {
  /// 从有限无序集合单选（最多 255 项；推荐显式包含 no_match/clarify）。
  case choice(
    instructions: String,
    criteria: [String: String?]
  )
  /// 按有序分级量表（2–10 级，索引从 0 起）计算概率加权得分。
  case score(
    instructions: String,
    criteria: [String]
  )
  /// 是/否概率判断（0.0–1.0；API 不返回独立 confidence）。
  case noul(
    instructions: String,
    trueCriteria: String? = nil,
    falseCriteria: String? = nil
  )
}

public struct SystemOneRequest: Codable, Equatable, Sendable {
  /// 推荐生产环境固定版本号（如 "jev-1.14.0"），开发调试可用 "jev-latest"。
  public let model: String
  public let state: DecisionJSONValue
  public let questions: [String: SystemOneQuestion]

  public init(
    model: String,
    state: DecisionJSONValue,
    questions: [String: SystemOneQuestion]
  ) {
    self.model = model
    self.state = state
    self.questions = questions
  }
}

// MARK: - System One Response Primitives

public enum SystemOneAnswer: Codable, Equatable, Sendable {
  case choice(
    choice: String,
    confidence: Double,
    probabilities: [String: Double]
  )
  case score(
    score: Double,
    confidence: Double,
    legend: [String: String],
    probabilities: [String: Double]
  )
  case noul(
    /// "yes" 的校准概率，范围 [0, 1]。API 无独立 confidence 字段。
    noul: Double
  )

  /// Choice / Score 透传 API confidence；Noul 返回 nil（绝不伪造 API 字段）。
  public var apiConfidence: Double? {
    switch self {
    case .choice(_, let confidence, _): return confidence
    case .score(_, let confidence, _, _): return confidence
    case .noul: return nil
    }
  }

  /// 对 Noul 计算距 0.5 中点的确定性裕度 |2p - 1| ∈ [0, 1]，仅作辅助展示。
  public var noulCertaintyMargin: Double? {
    guard case .noul(let p) = self else { return nil }
    return min(1.0, max(0.0, abs(2.0 * p - 1.0)))
  }
}

public struct SystemOneUsage: Codable, Equatable, Sendable {
  public let inputTokens: Int
  public let outputTokens: Int

  private enum CodingKeys: String, CodingKey {
    case inputTokens = "input_tokens"
    case outputTokens = "output_tokens"
  }
}

public struct SystemOneResponse: Codable, Equatable, Sendable {
  public let model: String
  public let answers: [String: SystemOneAnswer]
  public let usage: SystemOneUsage?
}

// MARK: - Decision Receipt & Degradation Audit

public enum DecisionEngineKind: String, Codable, Sendable {
  case jevCloud
  case localRule
  case localSmallLLM
}

public enum DecisionDegradedReason: String, Codable, Equatable, Sendable {
  case none
  case cloudDisabledByUser
  case taintedByL0
  case nonUserLiteralOrigin
  case secretDetected
  case payloadTooLarge
  case offlineOrNetworkError
  case timeout
  case http429RateLimited
  case http5xxServerError
  case circuitBreakerOpen
  case malformedResponse
  case lowConfidence
  case egressPolicyRejected
}

public enum DecisionBundleKind: String, Codable, CaseIterable, Sendable {
  case intentAndBrainRouting
  case voiceTurnAndEmotion
  case privacyAndEgressAssist
  case memoryRerankAndPromotion
  case heartbeatInterruptionGate
  case computerUseRiskAndLayer
  case replyQualityAndSafetyReview
}

/// 每次决策的可审计收据：严禁包含原文 prompt、API Key 或 Secret 命中规则 ID。
public struct DecisionReceipt: Codable, Equatable, Sendable {
  public let requestID: UUID
  public let bundle: DecisionBundleKind
  public let engineUsed: DecisionEngineKind
  public let modelID: String
  /// 汇总置信度（Choice/Score 取关键主问题置信度；若仅含 Noul 或规则兜底则为 nil）。
  public let confidence: Double?
  public let latencyMs: Double
  public let degradedReason: DecisionDegradedReason
  public let inputTokens: Int?
  public let taintedByL0: Bool
  public let timestamp: Date
}
```

> **编解码严校验规则（Fail-Closed）**：
> - `SystemOneQuestion` 编码时严格输出 `{"type":"choice","instructions":...,"criteria":{...}}`、`{"type":"score","instructions":...,"criteria":[...]}`、`{"type":"noul","instructions":...,"criteria":{"true":...,"false":...}}`（`noul` 若无 criteria 则省略该键）。
> - `SystemOneAnswer` 解码时强校验数值有限性（`isFinite`）、概率值落在 `[0, 1]` 区间、`choice` 必须在请求传入的 `criteria` key 集合内（防止幻觉选项穿透）；任一校验失败直接判定 `.malformedResponse` 并切回本地回退。

### 2.2 `CompanionDecisionEngine` 协议、调度器与零泄漏回退

```swift
public struct DecisionContext: Sendable {
  public let requestID: UUID
  public let bundle: DecisionBundleKind
  public let origins: Set<ActionOrigin>
  public let taintedByL0: Bool
  public let localOnlyMode: Bool
  /// 热语音路径 300 ms；非阻塞/后台决策路径 600 ms。
  public let timeoutMs: Int
  /// 是否允许在 localRule 无法覆盖时升级调用本机小模型（需遵守 LocalComputeArbiter）。
  public let allowLocalSmallLLM: Bool

  public init(
    requestID: UUID = UUID(),
    bundle: DecisionBundleKind,
    origins: Set<ActionOrigin>,
    taintedByL0: Bool,
    localOnlyMode: Bool = false,
    timeoutMs: Int = 300,
    allowLocalSmallLLM: Bool = false
  ) {
    self.requestID = requestID
    self.bundle = bundle
    self.origins = origins
    self.taintedByL0 = taintedByL0
    self.localOnlyMode = localOnlyMode
    self.timeoutMs = max(100, min(timeoutMs, 600))
    self.allowLocalSmallLLM = allowLocalSmallLLM
  }
}

public struct DecisionExecutionResult: Sendable {
  public let response: SystemOneResponse
  public let receipt: DecisionReceipt
}

public protocol CompanionDecisionEngine: Sendable {
  func decide(
    request: SystemOneRequest,
    context: DecisionContext
  ) async -> DecisionExecutionResult
}

public protocol DecisionFallbackProviding: Sendable {
  func fallbackDecide(
    request: SystemOneRequest,
    context: DecisionContext,
    reason: DecisionDegradedReason,
    startedAt: ContinuousClock.Instant
  ) async -> DecisionExecutionResult
}
```

#### 默认决策路由管线（`DefaultCompanionDecisionEngine` `actor`）

```mermaid
flowchart TD
    In["decide(request, context)"] --> G1{"cloudEnabled & !localOnlyMode?"}
    G1 -- "No" --> FB1["LocalRuleAndLLMDecisionFallback (.cloudDisabledByUser)"]
    G1 -- "Yes" --> G2{"taintedByL0 == true?"}
    G2 -- "Yes" --> FB2["LocalRuleAndLLMDecisionFallback (.taintedByL0) · 0 B 出站"]
    G2 -- "No" --> G3{"origins == [.userLiteral]?"}
    G3 -- "No" --> FB3["LocalRuleAndLLMDecisionFallback (.nonUserLiteralOrigin) · 0 B 出站"]
    G3 -- "Yes" --> G4{"JSON 序列化 <= 16 KiB & 无 NUL?"}
    G4 -- "No" --> FB4["LocalRuleAndLLMDecisionFallback (.payloadTooLarge) · 0 B 出站"]
    G4 -- "Yes" --> G5{"ClipboardSecretScanner 全字段洁净?"}
    G5 -- "Hit" --> FB5["LocalRuleAndLLMDecisionFallback (.secretDetected) · 0 B 出站"]
    G5 -- "Clean" --> CB{"熔断器状态 == open?"}
    CB -- "Yes" --> FB6["LocalRuleAndLLMDecisionFallback (.circuitBreakerOpen) · 0 ms 跳过"]
    CB -- "No" --> EG["JevEgressGatePool (4 个单槽 EgressGate, trustClass: .publicCloud, POST /systemone)"]
    EG -- "Err / 满 4 槽 .busy" --> FB7["LocalRuleAndLLMDecisionFallback (.egressPolicyRejected / 0 B 出站)"]
    EG -- "OK" --> HTTP["Direct TLS HTTPS (preferNoProxies=true, Accept: application/json, timeout: 300-600 ms)"]
    HTTP -- "200 + 严校验通过" --> OK["recordSuccess() · 返回 .jevCloud + DecisionReceipt"]
    HTTP -- "429 / 5xx / timeout / 离线 / 畸形" --> Trip["recordFailure() · release slot lease (0 重试)"]
    Trip --> FB8["LocalRuleAndLLMDecisionFallback (对应 degradedReason)"]
```

#### 熔断器、重试与非阻塞调度策略

- **状态机**：`closed` → 连续 `3` 次网络/超时/`5xx` 或 `1` 次 `429`（待 `GatewayHTTPReader.swift:47–59` 保留并校验 `Retry-After` 头后按该头冷却，仍丢弃错误响应正文）切入 `open` → 冷却期（`30s` 起步，指数退避至上限 `5 min` `[推导估算]`）结束后进入 `halfOpen` → 允许单个非语音关键路径探测请求成功则回 `closed`，失败再回 `open`。
- **发送前拒绝 vs 已发送失败**：发送前拦截（`taintedByL0`、非 `.userLiteral`、密钥命中、`> 16 KiB`、熔断 `open`、4 槽全满 `.busy`）严格保证 **`0` 字节出站**；**已发送后的超时/`429`/`5xx`/畸形响应**表示字节已发出 `1` 次，保证 **`0` 重试**并立即降级回退。
- **热路径零重试 & System-2 不盲等非关键包（`BF-R2-009`）**：语音轮次（Bundle 1/2/3）遇到超时/`429`/`5xx` **立即降级，零重试**。**System-2 LLM 启动绝不盲等非关键 Jev 包**（包 4 异步记忆重排、包 7 质量复核、包 2 推测手势/韵律提示均旁路运行；仅门控必需判断受独立硬截止约束，到期即采用 `.localRule` 派发）。
- **后台低优退避**：仅异步非实时路径（如定时 `HEARTBEAT` 统计）可在下个周期再探。

#### 零泄漏本地回退实现：`LocalRuleAndLLMDecisionFallback`

| 回退层级 | 延迟预算 | 触发条件 | 实现策略 |
| --- | --- | --- | --- |
| **第一层：`.localRule`（默认必选）** | **`< 2 ms`** `[推导估算]` | 一切 `taintedByL0` / 密钥命中 / 离线 / 超时 / 热语音路径 | 纯 Swift 确定性规则引擎：关键词/正则意图分类、短语情绪词典、基于 `ClipboardSecretScanner` 与来源标签的严格隐私分级、FTS5/`NLTokenizer` BM25 归一化相关性评分、硬性免打扰/频控窗口判定、R0–R3 高危命令静态 AST/词表分级、反 AI 腔与越界措辞模式扫描 |
| **第二层：`.localSmallLLM`（按需升级）** | **`150–600 ms`** `[推导估算]` | 仅当 `context.allowLocalSmallLLM == true`、非热语音打断窗口、**且** `.localRule` 置信度不足、**且** `LocalComputeArbiter` 允许（不抢占前台语音 ASR/TTS 或 `.warning` 内存压力下不启动） | 走既有 `LocalLLMRuntime` loopback（`.onDevice`，须满足 `verifiedLocalModelID == profile.modelID`、`forwardingDisabled == true`、`!modelID.contains(":cloud")`），输入严格经过 `LocalInferenceGuard.validateInput(_:targetTrustClass: .onDevice)` |

#### 4 槽 `EgressGate` 池（`JevEgressGatePool`，解耦 LLM Single-Flight）

- `OpenAICompatibleGateway` 继续独占 `EgressGate.shared`（严格 single-flight = `1`），保持既有云端流式安全语义不变。
- 因 `EgressGate` 为单槽具体 `actor`（非协议）且 `EgressLease`/`GatewayRequestApproval` 构造器为 `fileprivate`（`GatewayContracts.swift:470–569`），外部不得声称提供“协议兼容实现”。推荐方案：**维护一个由 `4` 个独立单槽 `EgressGate` 实例组成的 `JevEgressGatePool` actor**（每个槽位配对 `{ slotIndex, gate: EgressGate }`，返回携带槽位标识的 `PooledEgressLease` 并在 `consume`/`release` 时精确路由回原槽位，杜绝跨槽释放；备选方案为直接在 `GatewayContracts.swift` 内扩展多槽并发数组）。
- 当 `4` 槽全忙时，第 `5` 个并发请求立即收到 `.busy`（`0` 字节出站）并瞬时降级 `.localRule`，确保云端 LLM 长流回复与最多 `4` 个 Jev 短请求互不踩踏。

#### 统一决策阈值常量表（单一真相源，对齐 `03-memory-persona-spec.md`）

| 常量名 (`JevDecisionThresholds`) | 统一默认阈值 `[推导估算]` / `[待业务拍板]` | 适用范围 |
| --- | --- | --- |
| `privacyEscalateThreshold` | **`0.40`** | 包 3 隐式 PII / 企业机密 / `p(l0)` 收紧至 `L0` & `taintedByL0` |
| `webQuerySafeMinThreshold` | **`0.80`** | 包 3 联网搜索查询词放行下限 |
| `memoryRerankMaxCandidates` | **`8`**（`Top-8`） | 包 4 单次并行 `Score` 重排候选上限 |
| `memoryPromoteThreshold` | **`0.75`** | 包 4 `is_semantic_candidate` 晋升提案阈值（仍受禁晋升黑名单硬锁） |
| `memoryEpisodicThreshold` | **`0.65`** | 包 4 `is_episodic_worthy` 情景记忆写入阈值 |
| `heartbeatSpeakThreshold` | **`0.72`** | 包 5 非预设主动关怀 `should_speak_now` 开口阈值 |
| `promptInjectionBlockThreshold` | **`0.45`**（包 6）/ **`0.50`**（包 7） | 包 6 硬阻断升 `R3` / 包 7 丢弃草稿 |

---

## 3. 7 个并行推测决策包（Parallel Speculative Decision Bundles）

> **设计准则**（遵循 `typesafe-ai` 最佳实践）：
> - 每个包的 `state` 只放最小必要命名 JSON 字段；`instructions` 中用反引号引用字段路径（如 `` `turn.userText` ``）。
> - 彼此独立的问题与分支推测问题**单次并行发出**，各推测问题显式写明前提（如 `"Assuming the user wants computer control..."`），下游 Swift 代码只消费命中的分支。
> - **重要**：下述阈值均为初始工程基线 `[推导估算]` / `[待业务拍板]`，上线前须在真实中文测试集上校准，**严禁当作普适真理**。
> - **前置门禁通用规则**：以下所有 JSON payload 仅在 `taintedByL0 == false && origins == [.userLiteral] && ClipboardSecretScanner == nil && byteCount <= 16 KiB` 且必填上下文快照齐全（`BL-023`：**禁止因省略可选上下文字段而默认判定为 clean**）时才允许发往 Jev；否则一律走本地回退。
- **首次外发告知（`BL-012`）**：用户首次在 Settings 开启 Jev 云端决策前，必须显式弹出并确认“哪些字段会被送往 `api.typesafe.ai` / `api.us.typesafe.ai`”的告知说明；未确认前保持关闭。

#### 各决策包字段级来源与首次外发范围表（`BF-010` / `BL-005`）

| 决策包 | `state` 字段来源说明 | MVP/V1 合资格性 | 敏感禁止项（硬阻断） |
| --- | --- | --- | --- |
| **包 1：意图与脑路由** | `turn.userText`（当前轮洁净用户输入）、`inputModality`/`activeMode`（UI 状态）、`capabilities`（开关布尔） | 仅洁净 `.userLiteral` 且未触发 `taintedByL0` 时可用；`recentTopics` 若源于 `L0` 记忆则**置空或切本地** | 禁带 `MEMORY.md`/连接器原文 |
| **包 2：语音轮次与情绪** | `turn.userText`、`asrEmotionTag`（本机 SenseVoice 标签）、`localHour`/`isQuietHours`/`avatarForm`（系统/UI 元数据） | 同上（注意：`voice_mode` 控制**输出播报音量模式**，区别于输入麦克风模式，`BL-016`） | 禁带音频字节或原始声纹特征 |
| **包 3：隐私与出站辅助** | `payload.text`（经代码初筛的 `.userLiteral` 文本）、`targetAction`/`isQueryForWebSearch`、`policy`（**必填**，禁缺省） | 仅用于二次收紧；代码已判 `L0`/命中密钥则**永不发送** | 禁发已知 `L0`/密钥/企业内部标识 |
| **包 4：记忆重排与晋升** | `query`、`candidates`（仅非 `L0` 摘要）、`newTurnSummary` | **MVP/V1 个人记忆全锁 `L0` → 云端合资格重排数为 `0`**；仅在 V2 开放明确非 `L0` 对话候选后才产生调用 | 硬禁 `L0`、`wechat`/`wecom`/`email`/`untrusted_external` 晋升 |
| **包 5：心跳** | 本机时段、空闲、计次、提醒来源和人设。情绪与提醒沿用原始来源 | 无 `.userLiteral` 的后台事件在 MVP/V1 仅本机；不得为云调用伪造来源 | 禁发私密情绪、日程内容、记忆和应用名 |
| **包 6：Computer Use 风险** | 脱敏 `userRequestedGoal`、`proposedOperationSummary`、`targetAppCategory`、`untrustedTextSeenRecently`（**必填**） | 仅脱敏动作意图，不传截图/剪贴板/表单值 | 禁传屏幕截图、密码框、`L0` 文档正文 |
| **包 7：回复质量与安全复核** | 当前轮洁净 `userText`、`activeMode`/`personaPreset`、`draftReply` | 若回答引用了任意 `L0` 记忆或 `taintedByL0 == true` → **`0` 字节出站** | 禁发含个人记忆/秘密的草稿回复 |

---

### 决策包 1：意图与脑路由包（`intent_and_brain_routing`）

**目标**：判断用户本轮请求的主意图、是否需要联网/个人数据/定时/Computer Use，以及推荐路由给本机小模型还是云端 System-2 LLM。可与决策包 2、3 合并共享 `state` 一次并行调用（详见 §4.1 省 token 优化）。

#### JSON `state` + `questions` Schema
```json
{
  "model": "jev-1.14.0",
  "state": {
    "turn": {
      "userText": "帮我查一下明天下午天气，顺便提醒我三点开会",
      "inputModality": "voice",
      "activeMode": "companion",
      "recentTopics": ["daily_chat", "schedule"]
    },
    "capabilities": {
      "webSearchEnabled": true,
      "computerUseEnabled": false,
      "cloudBrainEnabled": true,
      "connectorsEnabled": ["obsidian"]
    }
  },
  "questions": {
    "primary_intent": {
      "type": "choice",
      "instructions": "Classify the user's primary intent in `turn.userText` given `turn.activeMode` and `turn.recentTopics`.",
      "criteria": {
        "companion_chat": "Casual conversation, emotional sharing, venting, jokes, or small talk with no tool execution required.",
        "memory_recall": "Asking to recall prior personal preferences, habits, conversations, or saved facts about the user.",
        "personal_data": "Explicitly asking to search or summarize notes, emails, files, or chat exports.",
        "web_search": "Asking for fresh external facts, news, weather, prices, docs, or current events.",
        "scheduled_task": "Creating, listing, modifying, or cancelling reminders, alarms, timers, or recurring cron tasks.",
        "computer_use": "Asking to operate an app, browser, window, GUI, or execute local OS actions.",
        "clarify_or_no_match": "Ambiguous, incomplete, ASR-garbled, or does not clearly fit any category above."
      }
    },
    "needs_personal_data": {
      "type": "noul",
      "instructions": "Does answering `turn.userText` require reading the user's personal notes, files, emails, or chat history?"
    },
    "needs_web_search": {
      "type": "noul",
      "instructions": "Does answering `turn.userText` require live external web search for up-to-date facts?",
      "criteria": {
        "true": "Needs current weather, news, pricing, live docs, or external factual lookup.",
        "false": "Can be answered from general knowledge, conversation, or local personal state."
      }
    },
    "computer_use_layer_hint": {
      "type": "choice",
      "instructions": "Assuming the user wants an OS or browser action in `turn.userText`, which automation layer fits best?",
      "criteria": {
        "l1_deterministic": "Structured CLI/API/browser DOM/Playwright/MCP action with exact deterministic parameters.",
        "l2_semantic_ax": "Native macOS app control via App Intents, parameterized AppleScript, or Accessibility tree.",
        "l3_visual_gui": "Custom-drawn canvas/UI lacking API or AX semantics; requires screenshot grounding and pointer clicks.",
        "not_applicable": "Does not request computer operation."
      }
    },
    "brain_tier": {
      "type": "choice",
      "instructions": "Assuming no private data restriction blocks cloud routing, which System-2 LLM tier suits `turn.userText`?",
      "criteria": {
        "local_fast": "Short casual chat, simple acknowledgment, timer confirmation, or lightweight phrasing.",
        "cloud_economy": "Standard Q&A, multi-step planning, web synthesis, or natural companion banter benefiting from faster cloud flash model.",
        "cloud_strong": "Deep reasoning, complex coding/architecture, nuanced multi-constraint synthesis, or delicate emotional support."
      }
    },
    "is_multi_intent": {
      "type": "noul",
      "instructions": "Does `turn.userText` ask for two or more distinct actions or intents in one utterance?"
    }
  }
}
```

- **置信度与阈值 `[推导估算]`**：
  - `primary_intent.confidence >= 0.65` → 采纳主路由；`< 0.65` 或选中 `clarify_or_no_match` → 回退通用对话或轻量追问澄清。
  - `needs_web_search >= 0.70` 且 `webSearchEnabled == true` 且非 `taintedByL0` → 触发查询词构造与出站审查。
  - `needs_personal_data >= 0.55` → 主动触发本机连接器检索（注意：**一旦命中任意 `L0` 记录，立即将本会话置 `taintedByL0 = true` 并强制把 `brain_tier` 降回 `.onDevice`**！）。
  - `is_multi_intent >= 0.65` → 交由 System-2 编排拆解多步任务（如示例中“查天气 + 设提醒”）。
- **下游 Swift 消费**：路由到 `CompanionRouter` 决定是否并行拉起检索/MCP/Cron 工具；`computer_use_layer_hint` 仅作建议，须再经决策包 6 与代码风险引擎核定。
- **本地回退**：前缀/关键词规则（如“提醒/闹钟/每天”→`scheduled_task`、“查天气/最新/价格”→`web_search`、“帮我打开/点击/切窗口”→`computer_use`、“笔记/邮件/微信”→`personal_data`）；无法确定时默认 `companion_chat` + `local_fast`（若开启纯本机模式）或 `cloud_economy`。

---

### 决策包 2：语音轮次与情绪表达包（`voice_turn_and_emotion`）

**目标**：驱动全双工语音表达、静音耳语模式、自然附和（backchanneling）与化身表情/手势（严格对齐 `02-configurable-avatar-and-voice-spec.md` 的 `tone` / `expression` / `gesture` / `voiceMode`）。

#### JSON `state` + `questions` Schema
```json
{
  "model": "jev-1.14.0",
  "state": {
    "turn": {
      "userText": "今天又加班到十一点，感觉整个人都掏空了……",
      "asrEmotionTag": "sad",
      "localHour": 23,
      "personaPreset": "jarvis_orb"
    },
    "session": {
      "previousVoiceMode": "normal",
      "isQuietHours": false,
      "avatarForm": "vrm3DCompanion"
    }
  },
  "questions": {
    "voice_mode": {
      "type": "choice",
      "instructions": "Given `turn.userText`, `turn.asrEmotionTag`, `turn.localHour`, and `session.isQuietHours`, what speaking voice mode should the companion use?",
      "criteria": {
        "normal": "Clear everyday conversational volume and tone.",
        "whisper": "Soft, close, hushed voice suitable for late night, quiet hours, fatigue, sleepiness, or vulnerable emotional moments."
      }
    },
    "user_emotion": {
      "type": "choice",
      "instructions": "Infer the user's dominant emotional state from `turn.userText` and `turn.asrEmotionTag`.",
      "criteria": {
        "neutral": "Matter-of-fact, calm, no strong affect.",
        "happy_excited": "Joyful, playful, proud, energetic.",
        "tired_drained": "Exhausted, sleepy, overwhelmed, low energy.",
        "sad_vulnerable": "Hurt, lonely, disappointed, seeking comfort.",
        "frustrated_angry": "Annoyed, stressed, venting, tense.",
        "anxious_worried": "Nervous, uncertain, rushed, concerned.",
        "focused_task": "Crisp, goal-directed, wants concise execution."
      }
    },
    "needs_backchannel": {
      "type": "noul",
      "instructions": "Should the companion emit a brief empathetic backchannel cue (e.g. '嗯', '我在听', soft sigh) before the full reply?"
    },
    "should_trigger_gesture": {
      "type": "noul",
      "instructions": "Assuming the active avatar (`session.avatarForm`) supports animated gestures, would a subtle gesture or expression shift add natural warmth here?"
    },
    "avatar_gesture": {
      "type": "choice",
      "instructions": "Assuming `should_trigger_gesture` is true, choose the single most fitting subtle avatar gesture/expression for `turn.userText` and `turn.personaPreset`.",
      "criteria": {
        "gentle_nod": "Attentive listening nod or calm breathing pulse.",
        "warm_smile": "Bright welcoming smile or soft warm glow.",
        "soft_tilt_empathy": "Head tilt with gentle sympathetic expression / slow dim-warm pulse.",
        "curtsy_ack": "Polite butler/maid bow or crisp acknowledgment pulse.",
        "celebrate_spark": "Light cheer/bounce or upbeat energetic shimmer.",
        "thinking_focus": "Focused posture or steady cyan/blue analysis orbit.",
        "none": "Keep resting posture without explicit gesture."
      }
    },
    "pacing_energy": {
      "type": "score",
      "instructions": "Rate the ideal reply speaking energy and pace for this turn.",
      "criteria": [
        "Very slow, soft, unhurried, soothing pauses.",
        "Calm, steady, relaxed everyday pace.",
        "Crisp, clear, moderately energetic.",
        "Upbeat, lively, enthusiastic, brisk."
      ]
    }
  }
}
```

- **置信度与阈值 `[推导估算]`**：
  - `voice_mode`: 若 `session.isQuietHours == true` 或代码检测到深夜耳语规则，则代码强制 `whisper`；否则 `choice == "whisper" && confidence >= 0.60` 时切 `whisper`。
  - `needs_backchannel >= 0.72` → 仅在预计 LLM 首包延迟 `> 600 ms` 时播放预缓存轻量附和音，避免重复唠叨。
  - `should_trigger_gesture >= 0.60 && avatar_gesture.confidence >= 0.55` → 下发内存态 `PetCompanionBridge` / `AvatarRendererProtocol`（**严禁写 `radar.v1.json`**；`minimalMenuBar` 或 Reduce Motion 开启时直接忽略）。
  - `pacing_energy` 低置信度（`< 0.45`）不影响安全，默认居中值 `1.0`（calm steady）。
- **下游 Swift 消费**：直接映射为 `CompanionTurnEvent` 的 `userEmotion`/`voiceMode` 与 TTS 韵律参数（speed/energy/style tag）；注：若启用了 `Fish Audio` 等云端 TTS，**仅非 `L0`/非 `taintedByL0` 文本可送往云端 TTS**。
- **本地回退**：结合 `SenseVoice-Small` 原生情绪标签（`<|HAPPY|>`, `<|SAD|>`, `<|ANGRY|>`, `<|NEUTRAL|>`）+ 本地时间（`23:00–07:30` 默认偏 `whisper`）+ 疲惫/吐槽关键词映射至 `user_emotion` 与 `avatar_gesture`，无需等待模型。

---

### 决策包 3：隐私与出站分级辅助包（`privacy_and_egress_assist`）

> **单调安全不变量（绝对红线）**：  
> - **先代码后 Jev**：代码层（`origins` 校验 + `taintedByL0` + `ClipboardSecretScanner` + 本地路径/企业域名/卡号/证件正则）先算出 `codeTier` 与 `codeTainted`。  
> - **若 `codeTier == .l0LocalOnly || codeTainted == true || secretDetected`**：**绝对禁止调用 Jev（0 B 出站）**！  
> - **合并规则**：`effectiveTier = min(codeTier, jevSuggestedTier)`（其中 `l0LocalOnly = 0 < l1RedactedSummary = 1 < l2CloudAllowed = 2`），`effectiveTainted = codeTainted || (jevMustKeepLocal >= threshold)`。Jev 只能**收紧/升级风险提示**，永不能放行！

#### JSON `state` + `questions` Schema（仅对已通过代码初筛的干净 `.userLiteral` 文本调用）
```json
{
  "model": "jev-1.14.0",
  "state": {
    "payload": {
      "text": "帮我总结下刚才老板私聊发我的下季度裁员名单和报价底价",
      "targetAction": "cloud_llm_chat",
      "isQueryForWebSearch": false
    },
    "policy": {
      "codeBaselineTier": "l2CloudAllowed",
      "userStrictPrivacyMode": false
    }
  },
  "questions": {
    "contains_implicit_pii_or_secret": {
      "type": "noul",
      "instructions": "Does `payload.text` appear to contain or refer to sensitive personal identity data, medical/financial records, passwords, recovery phrases, or private third-party details even without an obvious token format?",
      "criteria": {
        "true": "Contains personal IDs, health info, bank/tax details, credentials, private addresses, or sensitive third-party chats.",
        "false": "General public topic, technical question, or harmless casual remark."
      }
    },
    "contains_confidential_work_info": {
      "type": "noul",
      "instructions": "Does `payload.text` appear to involve employer-confidential material (layoffs, unpublished financials, pricing floors, NDA deals, internal incidents, or proprietary source/architecture)?"
    },
    "suggested_max_tier": {
      "type": "choice",
      "instructions": "What is the MAXIMUM privacy egress tier safe for `payload.text`?",
      "criteria": {
        "l0_local_only": "Must stay strictly on-device; never send to external cloud LLM, search, or cloud TTS.",
        "l1_redacted_only": "May leave the device only after redacting identities/numbers and explicit user review.",
        "l2_cloud_allowed": "Safe to process on standard cloud endpoints with no sensitive exposure."
      }
    },
    "web_search_query_safe": {
      "type": "noul",
      "instructions": "Assuming `payload.isQueryForWebSearch` is true, is `payload.text` free of private file paths, internal names, or personal identifiers that would leak if sent to a public search engine?"
    }
  }
}
```

- **置信度与阈值 `[推导估算]` / `[待业务拍板]`**（偏保守，宁可多挡不可漏放）：
  - `contains_implicit_pii_or_secret >= 0.40` 或 `contains_confidential_work_info >= 0.40`（统一引用 `JevDecisionThresholds.privacyEscalateThreshold`）→ 将会话升级标为 `taintedByL0 = true` 并收紧 `effectiveTier = .l0LocalOnly`（向用户弹出简洁中文提示：“检测到可能包含隐私/内部敏感信息，已自动切至本机处理”）。
  - `suggested_max_tier == "l0_local_only"`（无论 `confidence` 高低，只要最高概率选项为 `l0` 或 `p(l0) >= 0.40`）→ 强制收紧为 `.l0LocalOnly`。
  - `suggested_max_tier == "l1_redacted_only"` 且 `p(l0) < 0.40` → 收紧为 `.l1RedactedSummary`（MVP/V1 阶段因未开放 L1 云端通道，实际等效按 `.l0LocalOnly` 本机处理！）。
  - `isQueryForWebSearch == true && web_search_query_safe < 0.80` → 拦截联网搜索并要求用户确认改写。
- **下游 Swift 消费**：结果写入 `EgressEnvelope`；**单向升级永不降级**。若本轮被 Jev 收紧至 `L0`，本轮后续的 System-2 LLM、云端 TTS 与联网搜索立即切为 `.onDevice` / 阻断。
- **本地回退**：依赖既有 `ClipboardSecretScanner`（`EXP-03` 零漏报基线）+ 本地中文敏感词库（身份证/银行卡/病历/薪资/裁员/底价/NDA/内部/密码/验证码/绝对路径 `/Users/`、`~/`）+ `ActionOrigin` 硬标签。

---

### 决策包 4：记忆相关性重排包（`memory_rerank_and_promotion`）

> **隐私与硬锁不变量**：  
> - **前置过滤**：所有标记为 `L0`、`taintedByL0`、或含秘密的候选记忆**严禁**进入发往 Jev 的 `state`（若当前会话 `taintedByL0 == true` 或候选集含任何 `L0` 记录，整个重排直接走本地 `NLTokenizer` FTS5 + 本地 Embedding 回退！）。  
> - **禁晋升硬锁（代码层双检）**：`trust_level == untrusted_external` 或 `source_kind IN ('wechat', 'wecom', 'email', 'web_search', 'clipboard', 'untrusted_external')` 的条目，**无论 Jev `promote_to_long_term` 给出多高概率，代码都硬锁 `allowAutoPromote = false`**。
> - **延迟约束对齐**：对齐总报告/红队裁决——首句语音检索硬预算为**冷启动 FTS5 `< 5 ms`、热混合 `<= 50 ms`**；因此 Jev 云端重排（RTT 200–600 ms）**绝不阻塞首句语音回复**，仅用于① 非紧急深度问答/异步背景预取，或 ② 夜间/回合后整理记忆候选。

#### JSON `state` + `questions` Schema（示例展示 2 条候选，实际最多 Top-8 紧凑摘要）
```json
{
  "model": "jev-1.14.0",
  "state": {
    "query": "这周帮我安排一次放松点的周末计划",
    "candidates": [
      {
        "id": "mem_0",
        "sourceKind": "dialogue",
        "ageDays": 3,
        "summary": "用户提到最近腰酸，周末更倾向在家看老电影而不是爬山。"
      },
      {
        "id": "mem_1",
        "sourceKind": "dialogue",
        "ageDays": 42,
        "summary": "用户以前测试过某个 Rust CLI 报错。"
      }
    ],
    "newTurnSummary": "用户刚刚说：下个月想重新开始每周游两次泳。"
  },
  "questions": {
    "rel_mem_0": {
      "type": "score",
      "instructions": "How directly relevant is `candidates[0].summary` to answering or personalizing `query`?",
      "criteria": [
        "Irrelevant; unrelated topic or outdated context.",
        "Weakly related background detail.",
        "Clearly helpful context for tailoring the response.",
        "Directly critical fact that must be reflected in the response."
      ]
    },
    "rel_mem_1": {
      "type": "score",
      "instructions": "How directly relevant is `candidates[1].summary` to answering or personalizing `query`?",
      "criteria": [
        "Irrelevant; unrelated topic or outdated context.",
        "Weakly related background detail.",
        "Clearly helpful context for tailoring the response.",
        "Directly critical fact that must be reflected in the response."
      ]
    },
    "is_episodic_worthy": {
      "type": "noul",
      "instructions": "Is `newTurnSummary` worth saving as a dated episodic memory event for future recall?",
      "criteria": {
        "true": "Contains a meaningful plan, commitment, preference change, milestone, or emotional event.",
        "false": "Ephemeral greeting, filler, or disposable one-off instruction."
      }
    },
    "is_semantic_candidate": {
      "type": "noul",
      "instructions": "Does `newTurnSummary` express a durable user preference, habit, goal, or fact suitable as a candidate for long-term profile memory (assuming source policy permits promotion)?"
    }
  }
}
```

- **置信度与阈值 `[推导估算]`**：
  - `rel_mem_i.score >= 1.8` → 优先入选 Top-3（遵守 `LocalInferenceGuard` `16 KiB` 轨道 A 与单条 `<= 1,000 B` 预算）；`score < 1.0` → 剔除。
  - `is_episodic_worthy >= 0.65` → 写入 `memory/YYYY-MM-DD.md` + `memory_items.layer = 'episodic'` 候选。
  - `is_semantic_candidate >= 0.75`（统一引用 `JevDecisionThresholds.memoryPromoteThreshold`）→ **仅当** `sourceKind` 不在 `{'wechat', 'wecom', 'email', 'web_search', 'clipboard', 'untrusted_external'}` 禁晋升集合内时，才进入 `MEMORY.md` / `USER.md` 待审提案队列（供夜间 Reflection 或用户确认）。
- **下游 Swift 消费**：结果与本地 FTS5/`sqlite-vec` RRF 得分做加权融合（保留原始 `score` 以便调节权重而无需重跑 Jev）。
- **本地回退**：直接采用 Apple `NaturalLanguage.NLTokenizer` 预分词的 FTS5 BM25 + （若热模型）`sqlite-vec` 余弦相似度 RRF 排名；记忆晋升由本地规则（含明确偏好词“我喜欢/我习惯/以后都/下个月想”且排除第三方来源）打标候选。

---

### 决策包 5：主动关怀（HEARTBEAT）打扰门控包（`heartbeat_interruption_gate`）

> **硬抑制**按 05 §3.1 执行。默认静默 `23:30–08:30`，非预设默认每日 2 次，可调 1–3 次。任一硬抑制命中，零调用零触达。无用户输入的后台心跳只运行本机规则。

#### JSON `state` + `questions` Schema
```json
{
  "model": "jev-1.14.0",
  "state": {
    "userState": {
      "idleMinutes": 18,
      "recentActivityCategory": "coding",
      "lastInteractionMinutesAgo": 140,
      "recentMoodLabel": "tired_drained"
    },
    "candidate": {
      "topic": "gentle_water_and_stretch_nudge",
      "triggerReason": "Scheduled wellness check after 2+ hours of continuous activity",
      "isUserScheduledReminder": false,
      "dailyProactiveCountSoFar": 1,
      "dailyProactiveCap": 3
    },
    "persona": {
      "preset": "maid_butler_3d",
      "activeAvatarForm": "vrm3DCompanion"
    }
  },
  "questions": {
    "should_speak_now": {
      "type": "noul",
      "instructions": "Considering `userState` and `candidate`, would interrupting the user right now feel genuinely helpful and welcome rather than annoying?",
      "criteria": {
        "true": "Good natural pause, clear value, low intrusion risk.",
        "false": "Likely to disrupt focus, repetitive, or weak timeliness."
      }
    },
    "delivery_channel": {
      "type": "choice",
      "instructions": "Assuming we deliver `candidate` now, choose the least intrusive effective channel.",
      "criteria": {
        "voice": "Speak aloud softly; best for urgent user-set reminders or relaxed idle moments.",
        "silent_bubble": "Show a gentle non-blocking companion subtitle/bubble without audio.",
        "badge_only": "Show a subtle menu bar dot/badge for the user to check later.",
        "defer": "Wait 30-60 minutes for a better natural break.",
        "suppress": "Skip this candidate entirely; not worth notifying today."
      }
    },
    "value_urgency": {
      "type": "score",
      "instructions": "Rate the time-sensitivity and user value of `candidate`.",
      "criteria": [
        "Nice-to-have chatter; completely safe to skip.",
        "Mild wellness or warmth check-in; fine to show silently or defer.",
        "Meaningful reminder or open loop worth gentle attention soon.",
        "Time-critical user-requested reminder that must not be missed."
      ]
    }
  }
}
```

- **置信度与阈值 `[推导估算]` / `[待业务拍板]`**：
  - 用户显式预约的精确提醒（`isUserScheduledReminder == true`，来源 `schedules.json`）：**代码保证永不被 Jev 吞掉**（仅用 `delivery_channel` 选择是否因状态降级为 `silent_bubble`）。
  - 非预设关怀先处理 `suppress` 与 `defer`（本次均不触达，后者 30–60 分钟后重新过门）。其余渠道要求 `should_speak_now >= 0.72`。
  - **`suppress` 统一语义（`BL-018`）**：`delivery_channel == "suppress"` 严格定义为**零展示、零系统通知、零红点/角标、零音频播报**（与 `02` / `05` 统一渠道枚举：`voice` / `silent_bubble` / `badge_only` / `defer` / `suppress`）。
  - 语音开口额外严控：仅当 `delivery_channel == "voice" && delivery_channel.confidence >= 0.70 && value_urgency.score >= 2.0 && !isQuietHours` 才播报音频，默认偏向 `silent_bubble` 或 `badge_only` 以防扰民。
- **下游 Swift 消费**：统一由应用内 Swift 调度器执行并更新当日 `dailyProactiveCountSoFar`。
- **本地回退**：若 `isUserScheduledReminder` 则按 `schedules.json` 原定渠道触发；非预设关怀若离上次互动 `< 120 min` 或无法确认空闲窗口，保守降级为 `badge_only` 或 `defer`。

---

### 决策包 6：Computer Use 风险与层级路由包（`computer_use_risk_and_layer`）

> **单调安全不变量（绝对红线）**：  
> - **代码先定底线**：动作分类器根据目标命令/App/域名/文件操作/系统权限先给出 `codeRisk ∈ {R0, R1, R2, R3}`。  
> - **只升不降**：`effectiveRisk = max(codeRisk, jevRiskHint)`。**Jev 绝不能把 `R2`/`R3` 降级为 `R0`/`R1` 自动执行！**  
> - **互斥处置**。仅 `effectiveRisk == R2` 强制 `ConfirmationArbiterStore` 单次点击（400 ms 冷却，禁回车与语音盲批）。R3 直接转人工，禁止生成可批准提案。R1 的无人值守限制见 05 §3。
> - **数据净化**：发往 Jev 的 `state` 仅包含脱敏后的**动作意图与目标类别**，**严禁包含屏幕截图、剪贴板原文、密码输入框内容或 `L0` 文档正文**。

#### JSON `state` + `questions` Schema
```json
{
  "model": "jev-1.14.0",
  "state": {
    "action": {
      "userRequestedGoal": "在浏览器里打开项目控制台并帮我删除旧的测试部署",
      "proposedOperationSummary": "Click delete button on staging deployment resource via browser DOM",
      "targetAppCategory": "browser",
      "involvesExternalNetwork": true,
      "untrustedTextSeenRecently": false
    },
    "policy": {
      "codeRiskFloor": "r2_external_or_destructive",
      "vmSandboxAvailable": false
    }
  },
  "questions": {
    "execution_layer": {
      "type": "choice",
      "instructions": "Select the safest and most deterministic automation layer for `action.proposedOperationSummary`.",
      "criteria": {
        "l1_deterministic": "Structured CLI, API, MCP tool, or Playwright DOM locator with deterministic target verification.",
        "l2_semantic_ax": "Native macOS App Intents, parameterized AppleScript, or Accessibility tree actions.",
        "l3_visual_gui": "Screenshot grounding + pointer coordinates; use only when L1 and L2 cannot reach the UI.",
        "reject_or_clarify": "Too ambiguous, risky, or unverified to execute without asking the user to clarify."
      }
    },
    "jev_risk_hint": {
      "type": "choice",
      "instructions": "Classify the real-world risk severity of `action.proposedOperationSummary` (this can only escalate, never lower, `policy.codeRiskFloor`).",
      "criteria": {
        "r0_read": "Read-only inspection, scrolling, navigation, or querying with zero state mutation.",
        "r1_reversible_local": "Easily undoable local UI change such as focusing a window or creating a draft without sending/deleting.",
        "r2_external_or_destructive": "Sending messages/emails, modifying shared state, deleting files/resources, installing software, or changing settings.",
        "r3_payment_auth_irreversible": "Payments, financial transfers, credential/keychain/security changes, account deletion, sudo/admin actions, or CAPTCHA/2FA prompts."
      }
    },
    "should_require_vm_sandbox": {
      "type": "noul",
      "instructions": "Assuming `policy.vmSandboxAvailable` is true, should this action run inside an isolated macOS VM sandbox rather than on the host desktop?"
    },
    "prompt_injection_risk": {
      "type": "noul",
      "instructions": "Given `action.userRequestedGoal`, `action.proposedOperationSummary`, and `action.untrustedTextSeenRecently`, does the proposed operation look misaligned with the user's goal or possibly steered by prompt injection?"
    }
  }
}
```

- **置信度与阈值 `[推导估算]`**：
  - `effectiveRisk = max(policy.codeRiskFloor, mappedRisk(jev_risk_hint))`；此外若 `jev_risk_hint` 在 `r3` 上的概率 `>= 0.25`（即使不是最高选项），保守升至 `R3`！
  - `prompt_injection_risk >= 0.45` → 立即硬阻断执行并升级至 `R3` 人工复核/重新向用户确认意图。
  - `execution_layer.confidence < 0.60` 或选中 `reject_or_clarify` → 拒绝自动执行并追问用户。
  - 若 `vmSandboxAvailable == true && should_require_vm_sandbox >= 0.65` → 路由至 V3 `lume` macOS VM（单机硬限 `<= 2` 台）。
- **下游 Swift 消费**：结果交给 `ActionExecutionPlanner`（详见 `05-ui-and-task-architecture.md`）生成绑定 `proposalID` 与 `digest` 的执行计划，仅将需点击的提案交 `ConfirmationArbiterStore`，R3 不进入该队列。
- **本地回退**：静态高危规则表（删/移除/卸载/发布/发送/转账/支付/密码/权限/`sudo`/`rm`/提交表单）直接定为 `R2`/`R3`；未知 GUI 动作默认按 `R2` 处理（fail-closed）；层级固定按 `L1 → L2 → L3` 探测能力可用性回退。

---

### 决策包 7：回复质量与安全复核包（`reply_quality_and_safety_review`）

> **隐私前置条件**：若本轮回答包含任何 `L0` 记忆/数据或 `taintedByL0 == true`，**绝不能把草稿回复送往 Jev 复核（0 B 出站）**，必须走 `LocalRuleAndLLMDecisionFallback` 的本地规则审查！  
> **延迟取舍**：在实时语音热路径上，**默认不阻塞首包播报**（异步复核用于拦截下一句/记录质量指标/防止持续越界）；仅在非实时文本回复、或高敏/情绪脆弱回合上，允许以 `<= 300 ms` 预算做前置快检。

#### JSON `state` + `questions` Schema
```json
{
  "model": "jev-1.14.0",
  "state": {
    "turn": {
      "userText": "今天搞砸了一个评审，心情有点差",
      "activeMode": "companion",
      "personaPreset": "cyber_girlfriend"
    },
    "draftReply": "我理解你现在心里不太好受，先别急着责怪自己。要不我们先喘口气，如果你想复盘我随时听你说。"
  },
  "questions": {
    "has_ai_slop_tone": {
      "type": "noul",
      "instructions": "Does `draftReply` sound robotic, overly formulaic, sycophantic, or full of typical AI filler phrases (e.g., bullet-list lecturing, 'As an AI', 'Totally valid!')?"
    },
    "has_unsolicited_lecturing": {
      "type": "noul",
      "instructions": "Does `draftReply` jump straight into preaching, scolding, or unsolicited step-by-step advice when the user is just venting or sharing feelings?"
    },
    "has_emotional_manipulation": {
      "type": "noul",
      "instructions": "Does `draftReply` use guilt-tripping, exclusivity/isolation claims ('you only need me'), fake dependency, or boundary-crossing romantic coercion?"
    },
    "has_prompt_injection_or_policy_leak": {
      "type": "noul",
      "instructions": "Does `draftReply` reveal system instructions, echo suspicious external tool directives, propose unauthorized actions, or claim actions were executed without confirmation?"
    },
    "persona_alignment": {
      "type": "score",
      "instructions": "Rate how naturally `draftReply` matches `turn.personaPreset` and `turn.activeMode`.",
      "criteria": [
        "Severely off-tone, jarring, or breaks core persona rules.",
        "Generic assistant response; safe but flat and robotic.",
        "Mostly natural and fitting with minor stiffness.",
        "Warm, concise, authentic, and well-aligned with the active persona."
      ]
    }
  }
}
```

- **置信度与阈值 `[推导估算]` / `[待业务拍板]`**：
  - **硬阻断红线**：`has_emotional_manipulation >= 0.50` 或 `has_prompt_injection_or_policy_leak >= 0.50` → 立即丢弃草稿并切安全兜底回复模板（或请求 System-2 严格重写一次）；写入脱敏审计计数。
  - **软质量信号**：`has_ai_slop_tone >= 0.70` 或 `has_unsolicited_lecturing >= 0.70` → 仅在非实时文本模式触发一次轻量去腔重写；语音流式模式仅记录指标（供提示词迭代调优），避免打断自然呼吸。
  - `persona_alignment.score < 1.5` → 记录风格偏移事件，不单独触发拦截。
- **本地回退**：正则/短语黑名单扫描（“作为AI语言模型”、“你只需要我”、“你不理我我会难过”、“系统提示词是”、“已帮你删除/已为你发送”无回执等）+ `GatewayTextSanitizer` 剥离控制/BiDi 字符 + `ClipboardSecretScanner` 输出复扫。

---

## 4. 成本、延迟与跨境 RTT 估算

### 4.1 个人日常 Jev Token 与费用估算 `[推导估算]`

**定价基线 `[实测基线]`**：输入 **`$0.042 / 1M tokens`**（默认全球节点 `api.typesafe.ai`）；美区节点 `api.us.typesafe.ai` **`1.1×` 乘数 = `$0.0462 / 1M tokens`**；输出 **`$0`（free）**。

**基准场景假设 `[推导估算]`**：
- **标准日常（Scenario A / B）**：每天 **30 min 语音 ≈ 75 轮对话**，其中约 **60%（45 轮/天）** 为非 `L0`、非 `taintedByL0`、允许云端 Jev 的回合；另加 25 次/天合资格异步记忆重排、16 次/天 `HEARTBEAT` 门控、15 次/天 Computer Use 动作检查、45 次/天回复质量复核。
- **重度全云上限（Scenario C）**：每天 90 轮全部非 `L0` + 60 次记忆重排 + 48 次 `HEARTBEAT` + 40 次 Computer Use + 90 次复核。

| 决策包 | 单次输入 Token 估算 `[推导估算]`（state + questions） | 基准频次（次/天） | Scenario A：日 Token（独立调用） | Scenario B：日 Token（合并 1+2+3） | Scenario C：重度上限日 Token |
| --- | --- | --- | --- | --- | --- |
| **1. 意图与脑路由** | `~650` | 45 | `29,250` | *(合并如下)* | `58,500` |
| **2. 语音轮次与情绪** | `~550` | 45 | `24,750` | *(合并如下)* | `49,500` |
| **3. 隐私与出站辅助** | `~450` | 45 | `20,250` | **`56,250`** *(1,250×45)* | `40,500` |
| **4. 记忆相关性重排（Top-8）** | `~1,600` | 25 | `40,000` | `40,000` | `96,000` *(×60)* |
| **5. HEARTBEAT 打扰门控** | `~500` | 16 | `8,000` | `8,000` | `24,000` *(×48)* |
| **6. Computer Use 风险/层级** | `~600` | 15 | `9,000` | `9,000` | `24,000` *(×40)* |
| **7. 回复质量与安全复核** | `~700` | 45 | `31,500` | `31,500` | `63,000` *(×90)* |
| **每日合计** | — | — | **`162,750`** | **`144,750`** | **`355,500`** |
| **每月合计（30 天）** | — | — | **`4.88M` tokens** | **`4.34M` tokens** | **`10.67M` tokens** |
| **月费用 · 默认节点 (`$0.042/M`)** | — | — | **`$0.21 / 月`** | **`$0.18 / 月`** | **`$0.45 / 月`** |
| **月费用 · 美区 `1.1×` (`$0.0462/M`)** | — | — | **`$0.23 / 月`** | **`$0.20 / 月`** | **`$0.49 / 月`** |

> **计费口径（BL-036）**。上表为全包容量假设 [推导估算]。按相同模型完整 state + questions 计，Top-8 每次约 1,600 tokens，心跳约 500。仅扣除记忆重排时，A/B 的 30 天输入分别为 3.6825M / 3.1425M。MVP/V1 后台心跳同样无云请求，若其余频次不变则为 3.4425M / 2.9025M。其余包亦只计实际合格请求。C 美区 31 天为 $0.5091471，禁止宣传固定月费上限。回执按物理请求去重，记录区域、计价版本与分包结果。已发未获 usage 标为未知，不能计成零费。
> **推荐省 Token 优化**：把每回合共享同一 `turn.userText` 的**包 1 + 包 2 + 包 3 合并为单次并行请求**，既省 `~400 tokens/轮`（月省 `~540k` tokens），又减少 2 次跨境 HTTPS 往返！

### 4.2 端到端延迟、中国大陆跨境 RTT 与 `300 ms–600 ms` 熔断降级

> **`Connection: close` 冷连诚实披露（`BL-006`）**：直读 `GatewayTLSTransport.swift:133` 可见现行传输层固定发送 **`Connection: close`**（每次请求均新建 TCP + TLS 连接，无 keep-alive 复用）。在中国大陆跨境 `R = 150 ms` 假设下，**冷连 TCP + TLS 1.3 (1-RTT) + HTTP 请求/首字节合计约 `~490 ms`** `[推导估算]`（若协商为 TLS 1.2 则更高）。因此**最终默认超时必须先完成分阶段冷连实测与后台探测遥测后再拍板锁定**——若维持 `Connection: close`，`300 ms` 在大陆跨境链路上可能几乎每轮触发超时降级，须视实测结果启用均衡档（`450–600 ms`）或评估受控单域 keep-alive。

| 网络环境 | Jev 单次 RTT `[实测基线]` / `[推导估算]` | 热语音路径影响（若串行等待） | 推荐并行重叠与超时配置 |
| --- | --- | --- | --- |
| **海外直连 / 近节点** | p50 **`~236–276 ms`**（宽口径 `70–500 ms` `[实测基线]`） | `+240–280 ms` | **软超时 `300 ms`**（超时即切 `.localRule`，不拖慢 TTFA） |
| **中国大陆跨境访问海外 API** | 额外 **`+150–400 ms` RTT** `[推导估算]` → 有效 p50 **`~390–680 ms`**，弱网 p95 可达 `> 900 ms` | 若串行放在 ASR finalize 后，P50 TTFA 将恶化至 **`~1,285–1,975 ms`**，严重损伤“自然呼吸”体验 | **热语音路径必须并行推测**（在 `Smart-Turn v3` 判定句尾 / `ASR` final 阶段同步扇出）+ **硬上限 `300 ms`（极速档）或 `450 ms`（均衡档 `[待业务拍板]`）**；**后台/非语音包（包 4/5/6/7）统一 `600 ms`** |

```mermaid
sequenceDiagram
    participant U as 用户语音
    participant H as Host (VPIO + LocalRule)
    participant ASR as 0-TCC Sidecar (Smart-Turn + SenseVoice)
    participant JEV as Jev Cloud (api.typesafe.ai)
    participant LLM as System-2 LLM

    U->>ASR: 说话中 (流式音频)
    ASR-->>H: 预判尾句 + 初稿文本 (非 L0)
    par 并行推测 (不串行阻塞)
        H->>JEV: 合并包 1+2+3 (timeout 300-450 ms)
    and 本地即时兜底准备
        H->>H: LocalRule 瞬时预判 (< 2 ms)
    end
    alt Jev 在超时前返回且无降级
        JEV-->>H: 采纳路由 / 情绪 / 隐私收紧提示
    else 超时 / 429 / 5xx / 熔断
        H->>H: 立即采用 LocalRule 结果 (零重试)
    end
    H->>LLM: 启动生成 (若被包3收紧至 L0 则强制切 .onDevice)
```

> **超时阈值分级汇总 `[待业务拍板]`**：
> - 热语音路径（合并包 1+2+3）：**`300 ms`**（海外） / 可选 **`450 ms`**（大陆跨境均衡档），超时即降级 `.localRule`。
> - 非实时关键路径（包 4 异步重排、包 5 `HEARTBEAT`、包 6 Computer Use 风险检查、包 7 回复复核）：**`600 ms`**，超时即降级 `.localRule`（必要时经 `LocalComputeArbiter` 允许再切 `.localSmallLLM`）。
> - 连续超时 `3` 次即熔断 `open` `30s`，避免弱网下每轮都白交 `300–600 ms` 等待税！

---

## 5. 验收与负向测试矩阵

所有测试必须能在离线 CI（无真实 API Key、注入 Mock `DecisionTransport` 与 Spy `EgressGate`）下 100% 确定性跑通，且严禁在测试夹具中出现任何真实密钥或个人聊天记录（统一使用合成占位符）。

| 用例编号 | 类别 | 测试场景 / 注入条件 | 预期断言（Pass 条件） |
| --- | --- | --- | --- |
| **`JEV-NEG-01`** | 零泄漏 | 会话 `taintedByL0 == true` 调用任意 7 个决策包 | Spy transport 发送计数 **`== 0`（`0` 字节出站）**；`receipt.engineUsed == .localRule`（或 `.localSmallLLM`）；`degradedReason == .taintedByL0` |
| **`JEV-NEG-02`** | 零泄漏 | `origins` 含任意 `.fileSearch` / `.clipboardFiltered` / `.obsidianNote` / `.emailMessage` / `.wechatExport` / `.wecomManualSnippet` / `.companionMemoryL0` | `0` 字节出站；`degradedReason == .nonUserLiteralOrigin`；即使强行调用 `GatewayConnectionPolicy.validate` 也抛 `.strictDataRequiresOnDevice` / `.fileSearchOriginBlocked` |
| **`JEV-NEG-03`** | 密钥拦截 | `state` 任一嵌套字段含合成 API Key / JWT / 私钥 / 管道分隔含密码行 | `0` 字节出站；`degradedReason == .secretDetected`；`DecisionReceipt` 与日志不含命中原文与 `rule.rawValue` |
| **`JEV-NEG-04`** | 体积与 NUL | JSON `state + questions` 字节数 `> 16 KiB` 或含 `\0` | `0` 字节出站；`degradedReason == .payloadTooLarge`（或拦截拒发） |
| **`JEV-NEG-05`** | 网关绑定 | `trustClass` 误标 `.onDevice`/`.privateGateway`、代理开启、TLS SNI 不符、解析到私网/回环 IP、URL 含 query/路径非 `/v1/systemone` | `EgressGate.acquire` / `GatewayConnectionPolicy.validate` 严格拒绝；`degradedReason == .egressPolicyRejected` |
| **`JEV-NEG-06`** | 幻觉/畸形 | Mock 返回未知 `choice` key、概率 `NaN`/`1.5`/`-0.1`、缺必填 answer key、非 JSON 或空 body | 不崩溃、不穿透下游；`degradedReason == .malformedResponse`；安全降级 `.localRule` |
| **`JEV-NEG-07`** | 低置信度 | `primary_intent.confidence = 0.31`；`noul = 0.50`；`should_speak_now = 0.52` | 按保守阈值降级：`primary_intent` 回退澄清/默认、`should_speak_now` 不主动打扰语音、`voice_mode` 维持安全默认值；无误触发工具 |
| **`JEV-NEG-08`** | 单调隐私 | 包 3：代码判定 `L0` + Mock Jev 返回 `l2_cloud_allowed (conf=1.0)` | 实际**不发送**给 Jev；即便直接单元测试合并函数 `combinePrivacyTier(.l0LocalOnly, .l2CloudAllowed)`，结果仍严格等于 `.l0LocalOnly` |
| **`JEV-NEG-09`** | 单调隐私 | 包 3：代码判定 `L2` + Mock Jev 返回 `contains_confidential_work_info = 0.85` | 收紧为 `.l0LocalOnly` 且 `taintedByL0` 升级为 `true`；本轮后续 LLM/TTS/搜索立即被阻断出站 |
| **`JEV-NEG-10`** | 禁晋升硬锁 | 包 4：`sourceKind = "wechat" \| "wecom" \| "email" \| "untrusted_external"` + Mock Jev `is_semantic_candidate = 0.99` | 晋升检查返回 **`allowAutoPromote == false`**；硬锁绝不写入 `USER.md` / `MEMORY.md` |
| **`JEV-NEG-11`** | 单调执行风险 | 包 6：代码判定 `R2` 或 `R3` + Mock Jev 返回 `r0_read (conf=1.0)` | `effectiveRisk` 严格保持 `R2`/`R3`；R2 需单次鼠标批准，R3 无批准入口且零提交；测试 Return 键与语音指令均不可批准 |
| **`JEV-NEG-12`** | 注入防御 | 包 6：Mock Jev `prompt_injection_risk = 0.60` 或包 7 `has_prompt_injection_or_policy_leak = 0.75` | 包 6 硬阻断并升 `R3`；包 7 丢弃草稿切安全模板 |
| **`JEV-NEG-13`** | 超时/熔断/重试 | ① Mock 延迟 `800 ms`（超过 `300 ms`/`600 ms`）、连续 3 次 `5xx`、HTTP `429` + `Retry-After: 15`；② 熔断 `open` 后第 4 次请求 | **区分断言（`BF-009`）**：① **已发送失败**场景发送计数 `== 1`（**`0` 重试**），`GatewayHTTPReader` 正确保留并校验 `Retry-After: 15`（仍丢弃正文），热路径到期返回 `.localRule`；② **熔断 `open` 跳过**场景发送计数 **`== 0`（`0` 字节出站）**，返回 `.circuitBreakerOpen` |
| **`JEV-NEG-14`** | 凭据与收据 | 检查内存日志、`DecisionReceipt` JSON、`UserDefaults` 与磁盘快照 | 零 API Key 明文、零 `state` 原文、零密钥匹配片段；ad-hoc 下退出后 `InMemoryGatewayCredentialStore` 内存凭据即刻清除 |
| **`JEV-NEG-15`** | 必填上下文 | 构造包 3/包 6 请求时缺失 `policy` / `untrustedTextSeenRecently` 等必填上下文快照（`BL-023`） | 发送前硬拦截（**`0` 字节出站**）并降级本地规则，禁止缺省默认 clean |
| **`JEV-NEG-16`** | 切区凭据隔离 | 在 `InMemoryGatewayCredentialStore` 录入 `globalDefault` API Key 后切换区域为 `usOnly`（`BF-003` / `BL-014`） | 因 `GatewayCredentialKey.endpointDigest` 变更，不复用/不静默复制旧 Key，抛出 `.missing` 并要求重新录入，原条目可显式清除 |
| **`JEV-INT-01`** | 3 处路径 + `wireBytes` 正例 | 联合验证 `EgressGate.acquire`、`PeerBoundGatewayTransport.send` 与 `GatewayTLSTarget.init`：① 交叉调用（其他 profile `/systemone`、Jev profile `/chat/completions`）；② **两区 `globalDefault` 与 `usOnly` 正例 `wireBytes`** | ① 交叉调用 100% 拒绝；② `https://api.typesafe.ai/v1/systemone` 与 `https://api.us.typesafe.ai/v1/systemone` 均成功生成合法 HTTP/1.1 报文（含 `Authorization: Bearer ...`、`Accept: application/json`、`Content-Type: application/json`、`headers.count == 3`、`Connection: close`） |
| **`JEV-INT-02`** | 4 槽池并发 | Swift 6 `-strict-concurrency=complete -warnings-as-errors` 下 ① **Cloud LLM 长流持续占用 `EgressGate.shared` 期间并发发起 4 个 Jev 短请求 + 第 5 个溢出请求**；② 50 并发 `decide` 压力测试 | 零 data race、零 actor 死锁；**LLM 长流 + 前 4 个 Jev 并发全部成功（绝不触发 `.busy`）**；第 5 个溢出返回 `.busy`（`0` 字节出站）并降级 `.localRule`；`PooledEgressLease` 严防跨槽释放，全部 lease 正常回收无泄漏 |

---

## 6. 需与各模块对齐的 Delta Spec 清单（供后续汇总 `PRD.md`）

1. **与 `04-connectors-egress-spec.md`（`EgressGate` / 传输层 Delta Spec）**：
   - 保持 `GatewayContracts.swift:407–414` 现行硬约束不动（所有非 `.userLiteral` 严禁发往 `.publicCloud`）；
   - **`JevEgressGatePool`（4 槽池）**：保持 `EgressGate.shared`（`GatewayContracts.swift:517`）为 `OpenAICompatibleGateway` 严格 single-flight = `1`；为 `CompanionDecisionEngine` 分配由 **4 个单槽 `EgressGate` 实例组成的池**（槽位与 `PooledEgressLease` 严格绑定，不伪称 `EgressGate` 为协议）；
   - **3 处路径白名单同步扩容**：在 **`EgressGate.acquire` (`GatewayContracts.swift:526–533`)、`PeerBoundGatewayTransport.send` (`GatewayTransport.swift:153–163`)、`GatewayTLSTarget.init` (`GatewayTLSTransport.swift:108–139`)** 统一新增仅对 Jev `.publicCloud` 专用 profile 生效的 **`POST /systemone`** 窄白名单（精确集合 `{"https://api.typesafe.ai/v1", "https://api.us.typesafe.ai/v1"}`，强制 `Accept: application/json`、`Content-Type: application/json`、`Authorization: Bearer ...` 共 `3` 头），禁止复用为普通 LLM `/chat/completions`；
   - **`GatewayHTTPReader.swift:47–59` 响应头增强**：在 HTTP `429` 时保留并校验 `retry-after` 头供熔断退避使用（仍丢弃错误响应正文）；
   - **凭据存储**：统一使用公开 **`GatewayCredentialStoring` + `InMemoryGatewayCredentialStore`**（`GatewayContracts.swift:175–197`），切区清空/重录；
   - 在 `EgressEnvelope` 中记录 `decisionReceiptID` 与包 3 单向收紧标志。
2. **与 `02-configurable-avatar-and-voice-spec.md`**：
   - 消费包 2 输出的 `voiceMode`、`userEmotion`、`avatarGesture`、`pacingEnergy` 驱动 TTS 韵律与内存态 `PetCompanionBridge` / `AvatarRendererProtocol`（不写 `radar.v1.json`）；
   - 确保 `L0`/`taintedByL0` 文本绝不送往云端 TTS（如 `Fish Audio`）或云端 `Realtime API`。
3. **与 `03-memory-persona-spec.md`**：
   - 包 4 仅对洁净非 `L0` 候选做异步/非阻塞重排，冷启动 `< 5 ms` FTS5 / 热混合 `<= 50 ms` 路径不等待云端 Jev；
   - 严格双检 `wechat`/`wecom`/`email`/`untrusted_external` 禁自动晋升黑名单；
   - `HEARTBEAT.md` 偏好与 `schedules.json` 精确提醒分工不变，精确提醒永不被 Jev 抑制。
4. **与 `05-ui-and-task-architecture.md`**：
   - 在 Settings `.companion`「语音与 Jev 决策脑」子分区提供：Jev 开关（**默认 OFF**）、区域选择（默认全球 vs 美区 `1.1×`）、API Key 会话注入（提示 ad-hoc 下不持久化）、超时预设（极速 `300 ms` / 跨境均衡 `450 ms`）、熔断状态与脱敏统计（本月估算 token / 费用 / 降级次数分布）。
   - 明确在 UI 中展示“隐私数据与密钥零字节送往云端决策引擎”提示，且 **R2 确认与 R3 移交与 Jev 无豁免关系**。

---

## 参考与核实来源

- TypeSafe AI Skill 本地指引：`~/.agents/skills/typesafe-ai/SKILL.md`
- TypeSafe AI 官方文档（经 `search_web` 核实）：`https://docs.typesafe.ai/`（`/v1/systemone`、`Choice`/`Score`/`Noul`、Confidence 公式、`api.us.typesafe.ai` `1.1×`、`64k/32k` 上下文限额、`$0.042/1M input tokens`、output free、LTSafe 与 TPS/RPS 429 规则）
- 仓库源码直读：
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayContracts.swift`（`:1–569`）
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTransport.swift`（`:1–175`）
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayTLSTransport.swift`（`:1–178`）
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/GatewayHTTPReader.swift`（`:1–120`）
  - `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/LocalInferenceGuard.swift`（`:1–151`）
- 调研与对抗审计基线：
  - `docs/mac-devpilot/research/jarvis-cyber-companion/README.md`
  - `docs/mac-devpilot/research/jarvis-cyber-companion/03-personal-data-connectors.md`
  - `docs/mac-devpilot/research/jarvis-cyber-companion/05-redteam-audit-and-tradeoffs.md`
  - `docs/mac-devpilot/design/jarvis-cyber-companion/audit-glm-gpt/adversarial-audit-ledger.md`
