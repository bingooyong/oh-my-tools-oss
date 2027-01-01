# 可配置多形态赛博助手形象引擎与语音管线详细规格书

> **文档归属**：`voice-companion`（Phase 1 · Pattern 03 并行设计）
> **状态**：`v1.1 Audited`（已完成 Pattern 05 与 Pattern 11 GLM-5.4 / GPT-6.3-Astra 裁决修补，关联 [adversarial-audit-ledger.md](./audit-glm-gpt/adversarial-audit-ledger.md)）
> **关联调研**：[01-voice-and-companion.md](../../research/jarvis-cyber-companion/01-voice-and-companion.md) · [README.md](../../research/jarvis-cyber-companion/README.md)
> **仓库约束基线**：Swift 6 `-strict-concurrency=complete -warnings-as-errors` · macOS 14+ · `DevPilotPetKit` 0-TCC/零外部依赖/零耦合 · `HANDOFF.md` 空闲 **`~0.1%` CPU / `~37 CSW/s` / `36 MB` 内存** `[实测基线]` · 根目录 **GNU GPL v3**
> **精确源码锚点**：`GatewayContracts.swift:399–414`（`enum GatewayConnectionPolicy` 始于 `:399`；非 `.userLiteral` 与 `.strict` 硬限位于 `:407–414`）、`LocalInferenceGuard.swift:51–53`（`enum` 始于 `:51`；`maxPromptBytes = 16 KiB` / `maxScanBytes = 64 KiB` 位于 `:52–53`）

---

## 1. 设计目标与不可妥协不变量

1. **形象完全可配置且热切换不断流**：用户可在 **呼吸语音科技光团（`sciFiBreathingOrb`）**、**像素桌宠（`pixelPet`）**、**3D 动态女仆管家/虚拟伴侣（`vrm3DCompanion`）** 与 **极简菜单栏/隐身模式（`minimalMenuBar`）** 间实时切换；切换仅销毁/挂载渲染器实例，**绝不中断底层语音会话、AEC 管线或 Jev 决策状态**。
2. **默认零额外开销（严守 `~0.1%` idle CPU）**：
   - 功能总开关默认 `enabled == false`（**0 panel、0 WebView、0 定时器、0 麦克风/TCC**）。
   - 开启后处于 `.idle` 静默态或窗口不可见/最小化/被遮挡时，所有渲染器必须降为 **`0 FPS`**（静态驻留或暂停 `TimelineView` / `requestAnimationFrame`）；系统开启 Reduce Motion 时强制静态兜底。
3. **绝对隔离 `DevPilotPetKit` 0-TCC 不变量**：
   - 新模块位于 **App 层（或独立 Companion 视图包）**，**绝不修改 `DevPilotPetKit` 的依赖与 0-TCC 静态扫描边界**，**绝不在 `ClipboardController.swift` 等独立 harness 文件中 `import DevPilotPetKit`**。
   - **区分规范禁用集与实际静态检测集（`BL-034`）**：`desktop-pet.md` §3.2 规范禁用 7 项 API（`CGEvent.tapCreate` / `AXUIElement` / `CGWindowListCreateImage` / `addGlobalMonitorForEvents` / `NSAppleScript` / `AXIsProcessTrusted` / `URLSession`）；当前 `NativePetHarness.swift:368–375`（由 `verify-pet-companion.py` 调用）实际静态扫描范围为 `Packages/DevPilotPetKit/Sources/**/*.swift` 与 `Apps/MacDevPilot/Pet*.swift`，检测其中 6 项（**暂未包含 `AXIsProcessTrusted`**，且 App 层 `PetMarketController.swift` 仅获 `URLSession` 例外）。新增伴侣/音频/WebKit 文件须放于 `Apps/MacDevPilot/Companion*.swift`（严禁以 `Pet*` 命名污染扫描边界），且在验收时须同时遵守 7 项规范全集。
   - 高频语音嘴型/振幅/情绪状态**仅走内存态 `PetCompanionBridge` 可选回调**，**严禁高频写入 `radar.v1.json`**。
   - 动态语音字幕**独立置于 `CompanionSubtitleOverlay`**（App 层），保护 `DevPilotPetKit` 中 `PetBubbleCatalog` 的编译期静态模板零注入安全保证。
4. **3D 渲染零网络 & 资产洁净**：
   - `WKWebView` 强制 `WKWebsiteDataStore.nonPersistent()` + 自定义 `WKURLSchemeHandler` + CSP `connect-src 'none'` + 拦截一切外部导航。
   - **严禁将第三方 NC 权重、未授权立绘或 VRoid Studio 预设基础网格打进 GPLv3 仓库或 `.app` 安装包**。

---

## 2. 四种可配置形象形态规格

| 形态枚举 (`AvatarForm`) | 名称 | 默认资源与协议 | 运行时内存估算 `[推导估算]` | 活跃 / 空闲 FPS | 依赖组件 | 推荐适用场景 |
| --- | --- | --- | --- | --- | --- | --- |
| **`sciFiBreathingOrb`** | 呼吸语音科技光团 | **0 外部资产**（纯程序化 SwiftUI `Canvas` / Metal 着色） | **`+8–18 MB`** | 语音/思考 `24–30 FPS`；空闲 **`0 FPS`**（完成 10s 呼吸余韵后定格） | 原生 SwiftUI `Canvas`（复用 `SmartBreakAmbientCanvas` 零堆分配经验） | **默认首推形态**：极低功耗、4 主题完美融合、Jarvis 科技感 |
| **`pixelPet`** | 像素桌宠 | 复用 `DevPilotPetKit` 4 套原创 `.petpack`（100% 自有） | **`+20–30 MB`** `[实测基线]` | 活跃 `6–8 FPS`；空闲 burst 15s 后 **`0 FPS`** `[实测基线]` | `PetCompanionBridge` 内存态回调 + 独立 `CompanionSubtitleOverlay` | 轻量化开发者陪伴、现有桌宠老用户无缝升级 |
| **`vrm3DCompanion`** | 3D 动态女仆管家 / 虚拟伴侣 | **不内置模型**；用户安全导入本地 `.vrm`（VRM 1.0 / 0.x），可选 `.vrma` 动作 | **`+160–340 MB`**（含 WebKit 独立渲染进程与纹理） | 说话/手势 `30 FPS`（可选 `60 FPS`）；空闲 `15 FPS` 轻呼吸或 **`0 FPS` 节能档** | **`WKWebView` + `@pixiv/three-vrm` (MIT) + `@pixiv/three-vrm-animation` (MIT)**（详见 §3） | 高拟真“赛博女友 / 3D 动态女仆管家”桌面陪伴 |
| **`minimalMenuBar`** | 极简菜单栏 / 隐身模式 | 仅 SF Symbol 波形脉冲 + 菜单栏状态点 | **`+0–2 MB`** | 仅语音期间状态切换，无桌面浮窗 | 原生 `NSStatusItem` / `MenuBarExtra` | 专注写代码、共享屏幕、会议室静音办公 |

### 2.1 `sciFiBreathingOrb`（呼吸语音科技光团）视觉与渲染规格

复用 `HANDOFF.md` 中 `SmartBreakAmbientCanvas` 已验证的零开销渲染纪律：
- **零外部素材、零 `.blur()` 离屏滤镜**（改用多层径向 `RadialGradient` 叠加实现柔光辉晕，避免 WindowServer 高开销离屏渲染）。
- **静态预分配缓冲**：8 段频谱能量包络与轨道粒子表在 `init` 时固定分配，帧循环零堆分配。
- **四套 `DevPilotTheme` 自动色调映射**（精确对齐 `DevPilotAppearance.swift:120–145`）：

| 主题 | 主光核色调 (`core`) | 辉晕外环 (`aura`) | 思考态强调 (`thinking`) | 倾听态强调 (`listening`) |
| --- | --- | --- | --- | --- |
| `midnight`（夜航） | `#A3AEFF` (`accent`) | `#4B59DF` (`primary`) | `#50DBAE` (`success`) | `#FFBC65` (`warning`) |
| `daylight`（晴空） | `#2455CF` (`accent`) | `#C4D4FF` (`sky1`) | `#007759` (`success`) | `#A55A06` (`warning`) |
| `pine`（松林） | 映射 `palette.accent` | 映射 `palette.primary` | 映射 `palette.success` | 映射 `palette.warning` |
| `dusk`（暮紫） | 映射 `palette.accent` | 映射 `palette.primary` | 映射 `palette.success` | 映射 `palette.warning` |

- **情绪 × 阶段动态映射**（无需重启渲染器）：
  - `idle`：10 秒柔和余韵后暂停 `TimelineView`（**`0 FPS`**）；
  - `listening`：外环随麦克风 RMS（经平滑 `attack=40ms / release=140ms`）轻微内收呼吸；
  - `thinking`：双层对称轨道缓慢旋转（Jev 决策进行中呈现轻快高频脉冲，LLM 生成呈现稳健波纹）；
  - `speaking`：基于播放端 **RMS + 8-band FFT** 驱动球体有机形变（4–6 阶谐波正弦轮廓），`whisper` 深夜模式自动将亮度与振幅乘 `0.55×`；
  - `needsApproval` / `error` / `secretBlocked`：叠加可辨识形状变化（不只靠颜色，满足无障碍与 `ui-design-system.md` 双编码要求：如虚线警示环/盾牌切口）。
- **Reduce Motion 兜底**：当 `NSWorkspace.shared.accessibilityDisplayShouldReduceMotion == true` 或用户关闭动效开关时，固定显示稳态光环，仅用环宽与徽章区分阶段。

### 2.2 `pixelPet`（像素桌宠）零耦合联动规格

- **MVP 边界（`BL-008`）**：**MVP 仅复用 `DevPilotPetKit` 既有 `PetPhase` 映射，零修改 `DevPilotPetKit` 包源码与 `.petpack` 格式**：
  - `reportCompanionPhase(_ phase: CompanionVisualPhase)` → 仅映射既有 `PetPhase`（`listening` → `.idle`、`thinking` → `.working`、`speaking` → `.working` 活跃帧或 `.celebrating`、`needsApproval` → `.needsApproval`、`secretBlocked` → `.secretBlocked`、`error` → `.errorUnhealthy`、`resting` → `.resting`）；
  - **四档口型同步（RMS `0.0 / 0.15 / 0.40 / 0.70`）与扩展 `.petpack` 嘴型行列为 V1/V2 可选 `[待业务拍板]` 提案**，不纳入 MVP；未来若获批，限频 `<= 12 Hz` 且仅内存态推送，**严禁触发任何磁盘 I/O 或 `radar.v1.json` 写入**；
  - **绝不向 `DevPilotPetKit` 传递文本原文、音频 PCM、API Key 或敏感标签**。
- **动态语音字幕**：由 App 层独立 **`CompanionSubtitleOverlay`**（无边框非激活 `NSPanel`，默认关闭）渲染；展示前强制经过 `GatewayTextSanitizer` 剥离 ANSI CSI/OSC/DCS、BiDi 隔离符与零宽字符。

### 2.3 `minimalMenuBar`（极简菜单栏模式）

- 隐藏所有桌面浮窗与 `CompanionSubtitleOverlay`（可选保留系统通知），仅在菜单栏图标旁呈现轻量 SF Symbol 状态（如 `waveform` / `mic.fill` / `lock.shield`）。
- 菜单栏始终提供：**一键静音（停止麦克风采集）/ 一键急停 Kill Switch（中止播放与自动化）/ 切换形象 / 临时切至 L0 纯本机模式**。

---

## 3. `vrm3DCompanion`（3D 动态女仆管家）技术选型与安全契约

### 3.1 `WKWebView` + `three-vrm` vs 原生 `RealityKit` / `SceneKit` 严谨对比

| 评估维度 | 方案 A：**`WKWebView` + `@pixiv/three-vrm` + `@pixiv/three-vrm-animation`** | 方案 B：原生 **`RealityKit` + `tattn/VRMKit`** | 方案 C：原生 **`SceneKit` + `VRMSceneKit`** |
| --- | --- | --- | --- |
| **macOS 14+ 兼容性** | **✅ 原生完整支持**（WebGL 2.0 在 macOS 14/15/16 Apple Silicon 硬件加速成熟） | ⚠️ `VRMRealityKit` **主攻 macOS 15+**；macOS 14 透明悬浮窗易出现 alpha 边角伪影与重绘卡顿 `[实测基线]` | ✅ 支持 macOS 14，但 Apple 已冻结 SceneKit 演进，`VRMKit` 仅维持 `0.10.0` 旧基线 `[实测基线]` |
| **VRM 1.0 规范完整度** | **✅ 官方参考级**（`SpringBone` 碰撞体/约束、MToon 赛璐璐光影/描边/Rim light、`.vrma` 动作重映射、完整表情与元音 visemes）`[实测基线]` | ⚠️ 基础加载与 SpringBone 可用，但 **MToon 透明层排序（发丝/睫毛/裙边）易出现 depth-sorting 穿模** `[实测基线]` | ❌ VRM 1.0 新特性与 MToon 效果不全 |
| **透明无边框桌宠窗** | ⚠️ 使用公开 **`webView.underPageBackgroundColor = .clear`**（macOS 12+）+ `NSWindow.isOpaque = false` + `backgroundColor = .clear` + CSS `background: transparent` + WebGL `{ alpha: true }`（**移除非公开 `drawsBackground` KVC 依赖 `BL-013`**）；须通过 **macOS 14/15 实机透明合成验收门禁** | ⚠️ macOS 14 `RealityView` 透明背板偶发闪烁与 WindowServer 全窗重合成 `[实测基线]` | 需自行封装 `SCNView` 透明层 |
| **资源开销 `[推导估算]`** | 内存 **`~160–340 MB`**（含 WebKit Helper）；活跃 GPU `8–18%`；暂停 rAF 后空闲可压到 **`<1%`** | 内存 **`~80–160 MB`**；活跃 GPU `5–12%`（同进程，崩溃牵连宿主） | 内存 ~90–150 MB |
| **隔离性与崩溃半径** | **✅ 强进程隔离**：WebContent 渲染进程崩溃/GPU 挂起不会带崩 `MacDevPilot.app` 宿主 | ❌ 与宿主同进程，恶意/损坏 `.vrm` 解析崩溃直接拖垮主程序 | ❌ 同进程 |
| **开源协议（GPLv3 兼容）** | **`three-vrm`: MIT**、**`three-vrm-animation`: MIT**、**`three.js`: MIT** `[实测基线]` — **100% 兼容 GPLv3 与未来闭源/MIT** | `tattn/VRMKit`: **MIT** `[实测基线]` | `VRMKit`: **MIT** `[实测基线]` |
| **包体增量估算 `[推导估算]`** | 离线打包单文件 JS bundle（`three` + `three-vrm` + `vrma`）仅 **`~1.5–2.5 MB`**（gzip `<800 KB`） | `~0.5 MB` Swift 代码 | `~0.5 MB` |

> **选型裁决**：**MVP/V1/V2 选定方案 A（`WKWebView` + `@pixiv/three-vrm` + `@pixiv/three-vrm-animation`）**——唯一同时满足 **macOS 14+ 基线、VRM 1.0 + MToon + SpringBone + `.vrma` 全生态、WebKit 崩溃进程隔离、全 MIT 许可洁净度** 的方案；且待未来最低系统升至 macOS 15+ 且 `VRMRealityKit` 成熟后，可通过 `AvatarRendererProtocol` 无痛增加原生后端。

### 3.2 VRM 1.0 骨骼动画与女仆管家表现能力

- **基础生命感**：自动眨眼（随机 `2.5–5.5 s` 间隔，双眨概率 `15%`）、胸廓呼吸曲线（`0.22–0.28 Hz`）、头部轻度追踪（**仅用当前悬浮窗内指针位置或预设注视点，禁止跨应用全局鼠标监听/0-TCC**）。
- **口型同步（Lip-sync / Visemes）**：
  - 优先路径：TTS Sidecar/引擎在推 PCM 的同时计算轻量 **5 元音共振峰/频带能量代理**（`aa` / `ih` / `ou` / `ee` / `oh` + `jaw` 开合），经 Swift 以 **`<= 24 Hz`** 节流注入 JS；
  - 兜底路径：仅收到标量 RMS 时映射到 `aa` + `oh` 柔和开合，保证与 `Qwen3-TTS` / `CosyVoice 3` / `Kokoro` 任意引擎通用。
- **物理效果**：`SpringBone` 驱动发丝、发带、裙摆与蝴蝶结随动作和拖拽惯性轻摆（提供“低配节能”档可关闭物理降 CPU）。
- **情绪表情 & 礼仪手势**：对接 VRM 1.0 标准表情（`happy`、`relaxed`、`sad`、`angry`、`surprised`、`neutral`、`blink`）与可选 `.vrma` 动作库（`curtsy_bow` 女仆屈膝礼、`wave` 挥手、`nod_listen` 倾听点头、`think_tilt` 歪头思考、`shy_hide` 害羞）。
- **透明窗鼠标穿透**：按用户配置 `clickThrough` 切换 `window.ignoresMouseEvents`；非穿透态支持按住拖拽自由放置与边缘磁吸（对齐 `PetPanelController` 几何约束）。

### 3.3 `WKWebView` 离线零网络与 JS↔Swift 安全契约

1. **严禁使用私有键 `allowFileAccessFromFileURLs` / `allowUniversalAccessFromFileURLs`**（避免安全边界弱化及未来 notarization 风险 `[实测基线]`）。
2. **自定义离线协议 `WKURLSchemeHandler`（`devpilot-vrm://local/...`）**：
   - 仅映射只读白名单路由：`/index.html`、`/bundle.js`（应用 Bundle 内固定静态资源）、`/avatar/active.vrm`（经安全校验的用户已导入模型）、`/anim/<id>.vrma`（白名单动作 ID）。
   - 拒绝一切路径穿越（`..`、`/` 编码、NUL 字节）、非白名单 MIME、以及未登记文件路径。
3. **严格 CSP（零外站、零远程脚本、零数据外带）**：
   ```html
   <meta http-equiv="Content-Security-Policy" content="
     default-src 'none';
     script-src 'self';
     style-src 'self' 'unsafe-inline';
     img-src 'self' data: blob:;
     connect-src 'self' blob: devpilot-vrm:;
     worker-src 'self' blob:;
     font-src 'none';
     object-src 'none';
     base-uri 'none';
     form-action 'none';
   ">
   ```
   *(注：`connect-src` 仅允许 `'self' blob: devpilot-vrm:` 供 `GLTFLoader` 解析内存/本地二进制资产，**严禁 `http:`、`https:`、`ws:`、`wss:`**。)*
4. **导航拦截、崩溃恢复与存储隔离**：
   - `WKWebsiteDataStore.nonPersistent()`（零 Cookie、零 Cache、零 LocalStorage 持久化）。
   - `WKNavigationDelegate` 仅放行 `devpilot-vrm://local/index.html` 主文档加载，其他所有 URL 一律 `.cancel` 且不自动打开外部浏览器。
   - **渲染进程崩溃恢复（`WKNavigationDelegate.webViewWebContentProcessDidTerminate(_:)`，`BL-022`）**：
     - 同时维护 **滚动 `60s` 窗口计数** 与 **单次挂载周期总重试上限（`maxTotalRetriesPerMount = 3`）**；
     - 重试执行**指数退避**（第 1 次 `1s`、第 2 次 `3s`、第 3 次 `8s`），避免 `0s / 61s / 122s` 慢循环无限重启；
     - 连续稳定渲染 **`>= 5 分钟`（`300s`）** 且无崩溃才重置滚动计数与总重试计数器；
     - 若 **`60s` 内连续崩溃 `>= 2` 次** 或 **单挂载周期耗尽 `3` 次总重试上限**，立即卸载 `WKWebView`、自动热切换至 `sciFiBreathingOrb` 并显示非阻断警示徽章，**全程绝不中断正在进行的语音会话**。
   - **Swift ↔ JS 通信白名单（`WKScriptMessageHandler`）**：
     - JS → Swift 仅接受 2 类定长 JSON 消息：`{ type: "ready", capabilities }` 与 `{ type: "renderError", code }`（严格枚举校验，不信任任意字符串回显，不触发任何系统命令或文件操作）；
     - Swift → JS 仅推送强类型数值帧（`setFrame(rms, visemes[5], phaseId, emotionId, gestureId, themeId, powerMode)`），禁止拼接用户文本进入 `evaluateJavaScript` 字符串。
5. **`.vrm` 本地文件安全导入校验**（存放至 `~/Library/Application Support/MacDevPilot/companion/avatars/<avatar-id>/`，目录 `0o700`、文件 `0o600`）：
   - 复用 `openat(..., O_RDONLY | O_NOFOLLOW)` + `fstat`（`S_IFREG`、`st_uid == getuid()`、`st_nlink == 1`）；
   - 文件大小上限 **`<= 80 MiB`** `[推导估算]`；
   - 魔数校验：必须为 glTF 2.0 Binary（头部 `4` 字节 `0x67 0x6C 0x54 0x46` `"glTF"`、version `== 2`），且解析 JSON chunk 验证含 `extensions.VRMC_vrm`（VRM 1.0）或 `extensions.VRM`（0.x）；
   - 资源熔断：单张内嵌纹理尺寸 `<= 4096×4096`、总顶点预算建议 `<= 150k`（超标提示用户性能风险，防渲染进程 OOM `[推导估算]`）；
   - 记录 SHA-256 与用户确认的模型元数据（`meta.name` / `meta.licenseUrl` / `commercialUsage`），在 UI 卡片提示授权状态。
   - **资产合规提示**：不内置任何 VRoid Studio 预设网格或第三方角色；提供文档指引用户从 VRoid Studio 自行导出或选用明确 CC0/授权的 `.vrm` 文件。

---

## 4. Swift 6 核心协议与数据模型规范

> 说明：以下协议置于 App 层（如 `CompanionAvatarKit` 或 `Apps/MacDevPilot/Companion/`），**不进入 `DevPilotPetKit` 或 `DevPilotRunner`**；全部满足 Swift 6 `Sendable` 与 `@MainActor` 严格隔离。

```swift
import Foundation

/// 可配置助手形象形态
public enum AvatarForm: String, Codable, CaseIterable, Sendable, Identifiable {
  case sciFiBreathingOrb
  case pixelPet
  case vrm3DCompanion
  case minimalMenuBar

  public var id: Self { self }
}

/// 助手视觉交互阶段（不含任何原文/敏感内容）
public enum CompanionVisualPhase: String, Codable, Sendable {
  case disabled
  case idle
  case listening
  case thinking
  case speaking
  case needsApproval
  case secretBlocked
  case error
  case resting
}

/// 与 Jev System-1 / 陪伴脑对齐的情绪与表达原语
public enum CompanionEmotion: String, Codable, Sendable {
  case neutral, warm, happy, shy, thoughtful, concerned, sleepy, playful
}

public enum CompanionGesture: String, Codable, Sendable {
  case none, nodListen, wave, curtsyBow, thinkTilt, shyHide, alertPulse
}

public enum CompanionVoiceMode: String, Codable, Sendable {
  case normal   // 正常音量播报
  case whisper  // 深夜/低打扰轻声模式
}

// 说明（BL-016）：严禁将播放静音状态混入 voice_mode 决策枚举。
// 播报静音由独立布尔状态 `playbackMuted: Bool`（来自用户静音开关 / 急停 / 会议自动静音）控制，
// 麦克风采集模式由独立 `AudioInputMode`（pushToTalk / hotkeyToggle / optInWakeWord）表达。

/// 持久化外观配置（UserDefaults key: devpilot.companion.avatar.v1，Fail-Closed 恢复）
public struct AvatarAppearanceProfile: Codable, Equatable, Sendable {
  public var schemaVersion: Int = 1
  public var enabled: Bool = false              // 默认关闭：0-TCC、0 窗口、0 渲染
  public var activeForm: AvatarForm = .sciFiBreathingOrb
  public var activePetPackID: String? = nil     // 仅 pixelPet 使用（复用 DevPilotPetKit）
  public var activeVRMAvatarID: String? = nil   // 仅 vrm3DCompanion 使用
  public var linkedPersonaPresetID: String? = nil // 可选同步切换 IDENTITY.md 预设（亦可解耦）
  public var scale: Double = 1.0                // 0.6 ... 1.8
  public var opacity: Double = 1.0              // 0.5 ... 1.0
  public var alwaysOnTop: Bool = true
  public var snapToScreenEdge: Bool = true
  public var autoHideAtEdge: Bool = true        // BF-R2-006：对齐 PetPreferences / Settings 拖至边缘自动隐藏
  public var hideInFullscreen: Bool = true
  public var hideDuringMeeting: Bool = true     // 复用 SmartBreak 公开信号
  public var clickThroughWhenIdle: Bool = false
  public var enableSubtitleOverlay: Bool = false // 独立 CompanionSubtitleOverlay（默认关）
  public var enableSpringBonePhysics: Bool = true
  public var lowPowerZeroFPSIdle: Bool = true   // 空闲定格 0 FPS 守住 ~0.1% idle CPU
  public var followDevPilotTheme: Bool = true
}

// 严格解码契约（Fail-Closed，对齐 SmartBreakSettings / PetPreferences）：
// - 手写 init(from:) 校验 JSON 对象键集合，拒绝任何未知键、显式 null 或类型错误；
// - schemaVersion != 1 -> 进入 .unsupportedVersion 并保留原始 UserDefaults 字节；
// - 数值边界校验：scale 必须在 0.6...1.8 且 isFinite，opacity 必须在 0.5...1.0 且 isFinite；
//   越界一律抛 DecodingError -> .corrupted，严禁静默覆盖或 clamp 篡改损坏负载。
// - autoHideAtEdge 默认 true，与既有桌宠边缘隐藏行为及 Settings UI 开关一一对应。
// - enableSubtitleOverlay 默认恒为 false（独立 CompanionSubtitleOverlay，保护 PetBubbleCatalog 静态模板）。

/// 单帧渲染状态（严格定长、零隐私文本、限频发送）
public struct AvatarRenderFrame: Sendable, Equatable {
  public var phase: CompanionVisualPhase
  public var emotion: CompanionEmotion
  public var gesture: CompanionGesture
  public var voiceMode: CompanionVoiceMode
  public var playbackMuted: Bool               // 独立播报静音位（与 voiceMode 解耦，BL-016）
  public var rmsAmplitude: Float               // 0.0 ... 1.0
  public var fftBands8: (Float, Float, Float, Float, Float, Float, Float, Float)
  public var visemes5: (Float, Float, Float, Float, Float) // aa, ih, ou, ee, oh
  public var privacyLockedLocal: Bool          // taintedByL0 / L0 本机锁视觉盾牌提示
  public var reducedMotion: Bool
}

/// 统一形象渲染器协议（热切换时仅 swap 实现，不触碰音频/LLM/Jev 会话）
@MainActor
public protocol AvatarRendererProtocol: AnyObject {
  var form: AvatarForm { get }
  var isMounted: Bool { get }

  func mount(profile: AvatarAppearanceProfile) async throws
  func applyProfile(_ profile: AvatarAppearanceProfile)
  func pushFrame(_ frame: AvatarRenderFrame)
  func triggerGesture(_ gesture: CompanionGesture, durationSeconds: Double)
  func setVisibilitySuppressed(_ suppressed: Bool) // 全屏/会议/锁屏/SmartBreak 抑制
  func unmount()                                    // 同步释放 panel/WebView/Task（applicationWillTerminate 必调）
}
```

### 4.1 热切换与零中断状态机

```mermaid
stateDiagram-v2
    [*] --> Disabled: "enabled == false (0 panel / 0 task)"
    Disabled --> Mounting: "用户开启 / 选定 AvatarForm"
    Mounting --> Active: "mount() 成功"
    Mounting --> FallbackOrb: "VRM 加载失败或超限 -> 自动降级光团并提示"
    Active --> IdleZeroFPS: "静默窗口到期 / 窗口遮挡 / 低电量"
    IdleZeroFPS --> Active: "语音事件 / 悬停 / 手势 / 相位变更"
    Active --> Swapping: "切换 AvatarForm（语音会话保持运行！）"
    FallbackOrb --> Swapping
    Swapping --> Active: "旧渲染器 unmount() + 新渲染器 mount() + 重放最新 AvatarRenderFrame"
    Active --> Suppressed: "全屏 / 会议 / 锁屏 / SmartBreak 覆盖"
    Suppressed --> Active: "抑制信号解除"
    Active --> Disabled: "用户关闭 / applicationWillTerminate 同步 unmount()"
```

- **空闲静止 `0 FPS` 周期与轻呼吸节能档验收口径（`BF-R2-007`）**：
  - `sciFiBreathingOrb` 空闲 **`10s`** 余韵后 settle 为 `0 FPS`（验收条件：暂停 `TimelineView`、CPU 增量 `<= +0.05%`）；
  - `pixelPet` 空闲 **`15s`**（Mini edge-peek `4s` `[实测基线]`）后 settle 为 `0 FPS`；
  - `vrm3DCompanion` 必须区分两档验收口径：① **`lowPowerZeroFPSIdle == true`（默认节能档）**：空闲 **`10s`** 后强制暂停 `requestAnimationFrame`（严格 **`0 FPS`**，CPU 增量 `<= +0.2%`）；② **`lowPowerZeroFPSIdle == false`（用户显式开启轻呼吸档）**：活跃态维持 `15 FPS` 轻呼吸（**不适用 `0 FPS` 断言**，CPU 增量上限放宽至 `<= +1.5%` `[推导估算]`）；
  - 任一形态在窗口不可见/最小化/被遮挡或系统 Reduce Motion 时均**无条件强制 `0 FPS`**。
- **Fail-Closed 恢复**：若 `devpilot.companion.avatar.v1` JSON 损坏（含未知键、显式 `null`、`scale`/`opacity` 越界）或 `schemaVersion > 1`，**保留原始字节不覆盖**，置 `storageStatus = .corrupted / .unsupportedVersion` 并维持 `enabled = false`（与 `desktop-pet.md` §3.5 一致）。
- **降级兜底**：当 `vrm3DCompanion` 文件缺失、校验失败或 `webViewWebContentProcessDidTerminate(_:)` 触发 **`60s` 内连续 `>= 2` 次** 或 **单挂载周期耗尽 `3` 次退避重试上限**时，自动切换至 `sciFiBreathingOrb` 并显示非阻断状态徽章，**绝不卡死或中断语音对话**。

---

## 5. 语音管线、Jev System-1 对接与 `LocalComputeArbiter`

### 5.1 宿主 + 0-TCC Sidecar 音频边界（严格对齐 `01` 与 `04`）

- **签名 `MacDevPilot.app` 宿主（唯一 TCC 持有者）**：
  - 麦克风采集、`AVAudioEngine` `setVoiceProcessingEnabled(true)`（捕获 Spatial Audio `-10875` 后提示并降级软件 `WebRTC AEC3`）、扬声器输出、playback 环形队列（20–40ms 帧，支持 `<= 150 ms` fade-out 急停打断）。
  - 采集与播报端在宿主侧直接计算 `rmsAmplitude`、`fftBands8` 与 `visemes5` 代理，直接喂给 `@MainActor AvatarRendererProtocol`（**零额外 IPC 回环延迟**）。
  - **数据面 `data.sock`**：`0o600` UDS，独立长度前缀二进制帧（PCM chunk `<= 64 KiB`），单向/双向传输去回声后的 16kHz PCM 与 TTS 输出 PCM。
- **0-TCC Companion Sidecar（`Pipecat` + `sherpa-onnx` + `mlx-audio`）**：
  - 负责 `Silero VAD`、`Smart-Turn v3`（支持中文 23 语种）、`SenseVoice-Small (INT8)`（附原生情绪/笑声标签）、`Qwen3-TTS (0.6B/1.7B)` / `CosyVoice 3 (0.5B)` / `Kokoro-82M-zh`。
  - 控制面 `control.sock`：复用 `1 MiB` NDJSON + `SidecarHandshake`（匿名管道传 32B nonce + `LOCAL_PEERPID == spawnedPID` + `proc_pidinfo` 代际校验）。
  - 零麦克风权限、零 AX、零屏幕录制、零外网直连权限（一切云端请求经宿主 `EgressEnvelope` + `EgressGate`）。

### 5.2 与 Jev System-1 决策引擎的并行对接契约

当用户停止说话（或触发 `Smart-Turn v3` 完结判定）后，**与 `memory-soul` 记忆检索并行**调用 `CompanionDecisionEngine`（云端 Jev 或零泄漏本地回退 `.localRule` / `.localSmallLLM`）：

| Jev 决策包 / 原语 | 输出字段 | 下游语音与形象消费者 | `taintedByL0` / 低置信度本地回退 |
| --- | --- | --- | --- |
| **语音轮次与情绪表达包** | `voice_mode` (`Choice`: `normal`/`whisper`)、`emotion` (`Choice`: 8 情绪)、`gesture` (`Choice`: 7 手势)、`needs_backchannel` (`Noul`)、`prosody_warmth` (`Score` 0–1) | 实时映射至 ① `AvatarRenderFrame`（切换光团色/桌宠帧/VRM 表情与 `.vrma` 手势）；② TTS 指令头（`Qwen3-TTS` 自然语言风格 / `CosyVoice 3` instruct）。**播放静音与输入模式独立管控（`BL-016`）** | **本地规则兜底**：依据当前时段（`23:30–08:30` → `whisper`）、`SenseVoice` 情绪标签映射及 `CompanionMoodSnapshot.moodEMA` 生成，**零字节出站** |
| **主动关怀打扰门控包** | `should_speak_now` (`Noul`)、`channel` (`Choice`: `voice` / `bubble` / `badge_only` / `defer` / `suppress`) | 仅在 `SmartBreak` 抑制门放行后执行：`suppress` → **零展示、零播报、不亮红点（`BL-018`）**；`defer` → 延后重评估；`badge_only` → 仅更新菜单栏/桌宠红点；`bubble` → 仅 `CompanionSubtitleOverlay`；`voice`（未静音时）→ 先亮形象脉冲再轻声开口 | 本地时间窗 + `SmartBreak` 信号规则直接判定为 `bubble`、`defer` 或 `suppress` |
| **隐私与出站分级辅助包** | `riskTighten` (`Noul`) | 单调安全不变量：仅允许收紧为 `L0`（驱动光团/头像显示 `privacyLockedLocal` 盾牌），绝不能放宽代码判定的 `L0`/`secret` | 代码确定性判定 `ClipboardSecretScanner` + `ActionOrigin` 优先 |

- **延迟控制**：Jev 调用设置 **`300–600 ms` 硬超时熔断** `[推导估算]`；超时尚未返回时，首句 TTS 与形象立即使用本地默认表达（`.neutral`/`.warm`），绝不阻塞 TTFA 导致卡顿。
- **现行源码与 `EgressGate` 红线**：
  - `GatewayContracts.swift:407–414` 现行硬限：`profile.trustClass != .onDevice && origins != [.userLiteral]` 抛 `strictDataRequiresOnDevice`；且 `.strict` 走 `.onDevice` 也必须校验 `verifiedLocalModelID == profile.modelID`、`forwardingDisabled == true` 与 `!modelID.contains(":cloud")`。
  - **TypeSafe Jev (`https://api.typesafe.ai/v1/systemone`) 在 `EgressGate` 中严格归类为 `.publicCloud`**；凡 `taintedByL0 == true` 或命中 `ClipboardSecretScanner`，**零字节送往 Jev、云端 TTS（如 Fish Audio）及云端 Realtime API**。
  - `LocalInferenceGuard.swift:52–53` 硬限 `maxPromptBytes = 16 KiB`、`maxScanBytes = 64 KiB`；本机伴侣语音上下文与记忆注入必须严格受此约束。

### 5.3 宿主级 `LocalComputeArbiter` 内存仲裁与形态联动

```text
内存预算优先级（由高到低）：
1. 前台语音交互（ASR SenseVoice-Small + TTS Qwen3-TTS / Kokoro）
2. 前台陪伴脑 LLM（LocalLLMRuntime 单租约 127.0.0.1）
3. 后台记忆 Embedding（Qwen3-Embedding-0.6B / EmbeddingGemma）
4. 夜间 Reflection 任务（02:00–05:00 接电空闲）
5. V3 视觉 VLM（按需拉起，用完即卸）
```

- **内存压力降级联动（特别保护 16GB/24GB Mac）**：
  - 若处于 `vrm3DCompanion`（占 ~160–340 MB）且系统触发 `.warning` 内存压力时，`LocalComputeArbiter` 自动执行：① 关闭 `SpringBone` 物理并降至 `15 FPS` → 若仍吃紧且用户允许，② 临时挂起/卸载 VRM WebContent 进程并热切至 `sciFiBreathingOrb`（保留对话不断流），待压力恢复后提示恢复。
  - 统一内存档位建议维持调研结论：16GB 默认 `sciFiBreathingOrb` + 混合轻装；24GB 可甜点全本机级联 + `sciFiBreathingOrb`/`pixelPet`；32GB+/64GB 畅享 `vrm3DCompanion` + `Qwen3-TTS 1.7B` / `CosyVoice 3`。

---

## 6. 关键指标预算与验收门禁

### 6.1 性能与资源目标（`[推导估算]`，除非标 `[实测基线]`）

| 指标 | 目标值 | 说明 |
| --- | --- | --- |
| 默认关闭态开销 | **0 MB / 0% CPU / 0 panel / 0 TCC** | 严守 `DevPilotPetKit` 与 0-TCC 基线 |
| `sciFiBreathingOrb` 空闲 CPU | **`<= +0.05%` CPU**（与宿主 `~0.1%` `[实测基线]` 叠加 `<= 0.15%`） | 10s 余韵后 `0 FPS` 定格 |
| `vrm3DCompanion` 空闲 CPU | 节能档 **`<= +0.2%`**；轻呼吸 `15 FPS` 档 **`<= +1.5%`** | 窗口遮挡/全屏/最小化强制 `0 FPS` |
| 形态热切换耗时（Orb ↔ Pet） | **`<= 150 ms`** | 不中断语音流 |
| 形态热切换耗时（→ VRM 首次挂载） | **`<= 1.2–2.5 s`**（依模型大小 `10–60 MB`） | 切换期间先展示光团占位动画 |
| Barge-in 打断至停声 + 口型闭嘴 | **`<= 150–250 ms`** | 宿主直接 flush 环形缓冲并推 `rms=0` |

### 6.2 验收与负向测试清单

1. **零副作用与 `0-TCC` 回归（`BL-034`）**：`enabled == false` 下运行 `verify-pet-companion.py` 静态扫描全绿（注明 `NativePetHarness.swift:368–375` 实扫 6 项 API 且放行 `PetMarketController.swift` 的 `URLSession`）；另补静态检查覆盖 `desktop-pet.md` §3.2 第 7 项 **`AXIsProcessTrusted`**；`DevPilotPetKit` 0 外部依赖、`0 URLSession`、不进 `DevPilotRunner`。
2. **空闲 `0 FPS` 与轻呼吸档分级验收（`BF-R2-007`）**：`sciFiBreathingOrb` / `pixelPet` / `vrm3DCompanion (lowPowerZeroFPSIdle == true)` 静默到期后动画/rAF 严格停止（`0 FPS`）；`vrm3DCompanion (lowPowerZeroFPSIdle == false)` 单独按 `15 FPS / <= +1.5% CPU` 验收；窗口最小化/遮挡/Reduce Motion 一律 `0 FPS`。
3. **热切换不断流与 `WKWebView` 实机透明合成验收（`BL-013`）**：播报长句 TTS 期间在 4 种 `AvatarForm` 间循环切换，音频零卡顿/零中断；在 macOS 14/15 实机上验证公开 API `underPageBackgroundColor = .clear` + `NSWindow.isOpaque = false` + WebGL `{ alpha: true }` **无白色/灰底边角伪影**（若实机不透明则触发显式兼容性拍板，严禁暗中依赖私有 KVC `drawsBackground`）。
4. **WebView 离线安全负向测试**：向导入的测试 `.vrm` 或模拟 JS 注入 `<img src="https://...">` / `fetch("https://...")` / `window.location = "https://..."` / `../` 路径穿越，验证 **CSP + `WKURLSchemeHandler` + `WKNavigationDelegate` 100% 拦截且发出 0 字节外网请求**。
5. **`.vrm` 恶意/损坏文件与退避重试负向测试（`BL-022`）**：symlink、hardlink、假后缀非 glTF 魔数、超 `80 MiB`、`>4096×4096` 纹理均 Fail-Closed 拒绝且不破坏当前激活形象；模拟 `webViewWebContentProcessDidTerminate` 测试 `60s` 内连续 2 次降级与 `0s / 61s / 122s / 183s` 慢循环触达单挂载周期 `3` 次总重试上限降级光团，且 `>= 300s` 稳定期后重置计数。
6. **`taintedByL0` & 隐私盾牌联动**：触发 `taintedByL0 = true` 时验证 `AvatarRenderFrame.privacyLockedLocal == true` 呈现视觉锁盾标识，且零字节流向 Jev、云端 TTS 或云端 Realtime API。
7. **`AvatarAppearanceProfile` 严格解码与 `suppress` 静音验收（`BL-018`/`BF-R2-006`）**：验证含未知键、`scale`/`opacity` 越界、`autoHideAtEdge` 错类型均 Fail-Closed 保留原始字节；验证 `HEARTBEAT` 返回 `suppress` 时严格执行零展示、零播报、零红点。
8. **无障碍与四主题验收**：4 套 `DevPilotTheme`（`midnight`/`daylight`/`pine`/`dusk`）下 `sciFiBreathingOrb` 与 `CompanionSubtitleOverlay` 文字对比度 `>= 4.5:1`、图标/边框 `>= 3:1`；Reduce Motion 下 100% 静态呈现且状态可辨识。
9. **待用户后续确认项 `[待业务拍板]`**：
   - 是否在 V2 为 `vrm3DCompanion` 额外打包一套**完全原创委托制作**的 CC0 女仆/管家 `.vrm`（否则默认保持“0 内置 + 安全导入本地 `.vrm`”）；
   - `vrm3DCompanion` 在插电状态下默认选“15 FPS 轻呼吸”还是“空闲 0 FPS 定格”。
