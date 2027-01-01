# Mac DevPilot UI 自动化测试技术说明

本文档说明 `apps/mac-devpilot/`（原生 macOS SwiftUI / AppKit 菜单栏应用）当前实际采用的 UI 自动化测试技术、分层架构、夹具与脚本清单、视觉与对比度回归机制，以及自动化无法替代的人工验收边界。

---

## 1. 总体结论与技术栈一览

Mac DevPilot 的原生 UI 自动化**不使用 Playwright**（Playwright 仅用于仓库内的 Web 端 `apps/web/`），也**不直接运行生产包 XCUITest**（`MacDevPilotUITests` 被刻意阻断为 `BLOCKED`）。

当前采用的是四层自研原生验证体系：

| 层级 | 核心技术 | 主要用途 |
| --- | --- | --- |
| **1. 隔离原生测试夹具（Isolated Native Harness）** | Python 编排器 + `xcrun swiftc -D DEV_PILOT_UI_FIXTURES` + ad-hoc `codesign` + LaunchServices（`/usr/bin/open -n -W`） | 编译并拉起独立 `LSUIElement` 夹具 App，注入 Fake 依赖后直接驱动真实 SwiftUI/AppKit 视图与窗口控制器 |
| **2. 原生 UI 驱动与焦点断言** | `accessibilityIdentifier()`、`AXUIElementCreateApplication(getpid())`、`NSButton.performClick(nil)`、`NSEvent.keyEvent(...)`、`hasMarkedText()`、`ClipboardFocusTrace.swift` | 定位控件、触发点击/合成按键、验证 IME 组字态拦截、验证剪贴板跨窗口焦点与 `Esc` 回焦 |
| **3. 视觉回归与无障碍对比度** | `NSBitmapImageRep` + `NSView.cacheDisplay(in:to:)`（2x Retina）+ Python Pillow（`Image` / `ImageChops`）+ SHA-256 `provenance.json` + WCAG sRGB 相对亮度公式 | V2.1 三栏像素对照与输入防篡改溯源；筛选控件/搜索框/开关浅深色对比度自动断言 |
| **4. 逻辑与视图模型单测 + 证据记录** | SwiftPM **Swift Testing**（`import Testing`）+ `scripts/verify.sh` + `scripts/record-command.py` | 串行验证 `DevPilotCore` / `DevPilotPetKit` 逻辑，并以 JSON/TXT 落盘至 `build/evidence/` |

---

## 2. 为什么不用生产包 XCUITest？

仓库保留了 XCUITest 目标 [Tests/UITests/MacDevPilotUITests.swift](../Tests/UITests/MacDevPilotUITests.swift) 和脚本 [scripts/verify-native-ui.sh](../scripts/verify-native-ui.sh)，但用例内直接调用 `XCTFail("BLOCKED: ...")`，采用 fail-closed 保护策略：

- 启动真实生产包 `MacDevPilot.app` 可能读取本机已保存偏好，触发真实服务启停、登录项注册、端口 `3080` 操作或系统 TCC 权限弹窗；
- 菜单栏应用的真实交互需要专用 **Fake 后端驱动的隔离测试 App**，而不是直接驱动用户正在运行或已配置的宿主实例；
- 因此 `verify.sh` 中的 `all`、`contract`、`integration`、`ui` 以及 `native-ui` 仍保留为 `BLOCKED`，日常自动化 UI 验证统一走独立 Harness 脚本。

---

## 3. 整体架构流程

```mermaid
flowchart TD
    A["swift build (Swift Build backend)<br/>生成 libDevPilotCore.a (Debug)"] --> B["scripts/verify-*.py<br/>Python 编排器"]
    B --> C["xcrun swiftc -D DEV_PILOT_UI_FIXTURES<br/>-swift-version 6 -warnings-as-errors<br/>编译真实 SwiftUI/AppKit 源码 + Harness 入口"]
    C --> D["打包隔离 .app (LSUIElement: true)<br/>+ ad-hoc codesign"]
    D --> E["LaunchServices 启动 (/usr/bin/open -n -W)<br/>或独立进程执行"]
    E --> F["注入 Fake 依赖与隔离资源<br/>临时 UserDefaults / 具名 NSPasteboard / 临时 HOME & TMPDIR"]
    F --> G["原生 UI 驱动与采样<br/>AXUIElement / accessibilityIdentifier / performClick<br/>NSEvent.keyEvent / hasMarkedText / ClipboardFocusTrace"]
    F --> H["位图渲染与像素校验<br/>NSBitmapImageRep + cacheDisplay(in:to:) -> PNG"]
    H --> I["Pillow 三栏对照 + comparison.json<br/>+ SHA-256 provenance.json / WCAG 对比度断言"]
    G --> J["apps/mac-devpilot/build/evidence/<br/>报告 / 日志 / 截图 / clipboard-focus.txt"]
    I --> J
```

---

## 4. 四大核心技术层详解

### 4.1 隔离原生夹具运行时（Isolated Native Harness）

以 [scripts/verify-settings-window.py](../scripts/verify-settings-window.py) 为代表，编排器每次运行都会动态创建独立临时目录：

1. **编译真实界面代码**：通过 `xcrun swiftc -D DEV_PILOT_UI_FIXTURES -swift-version 6 -warnings-as-errors -parse-as-library` 直接链接 `Packages/DevPilotCore/.build/out/Products/Debug/libDevPilotCore.a` 与 `Yams/Sources/CYaml/include`（部分夹具如 [scripts/verify-ui-v21.py](../scripts/verify-ui-v21.py) 还会拷贝应用包内的 `Assets.car` 和资源 bundle）。
2. **生成最小 `.app` 并本地签名**：写入临时 `Info.plist`（例如 `CFBundleIdentifier: com.bingooyong.devpilot.settings-harness`、`LSUIElement: true`、`LSMinimumSystemVersion: 14.0`），并执行 `codesign --force --sign - --timestamp=none`。
3. **通过 LaunchServices 拉起前台会话**：macOS 14+ 上 `NSApplication.activate()` 属于协作式激活，直接 `exec` 无法获得正常前台语义，因此涉及窗口焦点/键盘事件的夹具使用 `/usr/bin/open -n -W` 启动隔离 App，并用独立 `evidence` 目录避免旧报告掩盖本次失败。
4. **严格环境与状态隔离**：
   - 偏好隔离：使用临时 `UserDefaults(suiteName:)`（如 `org.example.devpilot.clipboard-polish.<UUID>`）并在结束时清理；部分脚本（如 [scripts/verify-local-llm.py](../scripts/verify-local-llm.py)）同时隔离 `HOME` / `CFFIXED_USER_HOME` / `TMPDIR`。
   - 剪贴板隔离：使用 `NSPasteboard.withUniqueName()` 或专用具名板（`devpilot.paste.<token>`、`devpilot.receipt.<token>`），绝不读取或覆盖用户系统剪贴板。
   - 后端 Fake 注入：按协议替换为合成实现，例如：
     - `ServiceCatalogControlling` → `HarnessCatalogRuntime`
     - `ListenerScanning` / `KnownServiceResolving` / `ProcessDetailsProviding` / `PortAuditRecording` → `HarnessPortListeners`
     - `LoginItemControlling` → `HarnessLogin`
     - `ClipboardPasteboard` / `ClipboardHotKeyRegistering` → Fixture 实现
     - Window Management / Pack A 夹具 → Fake AX、Fake Carbon HotKey、Fake IOKit 电源断言与 Fake 通知中心
     - Local LLM 夹具 → 零出网请求、隔离临时目录，不触碰本机 `llama-server` / Ollama / Homebrew。

### 4.2 原生 UI 驱动、键盘与焦点断言

各夹具直接在进程内驱动真实 `NSWindow` / `NSPanel` / `NSView`：

- **控件定位**：优先通过 `accessibilityIdentifier()`（辅助匹配按钮标题 `title`）查找按钮与视图；测试专用锚点通过 `#if DEV_PILOT_UI_FIXTURES` 暴露（如 `SettingsRouteTestAnchor`）。
- **进程内无障碍树预热**：在 SwiftUI 创建面板前调用 `AXUIElementCreateApplication(getpid())` 读取 `kAXRoleAttribute`（见 [ClipboardFilterHarness.swift](../Tests/NativeClipboardPreviewHarness/ClipboardFilterHarness.swift)）。
- **动作触发与按键合成**：
  - 按钮交互使用 `NSButton.performClick(nil)`；
  - 键盘事件使用 `NSEvent.keyEvent(...)` 合成按键分发到当前 `keyWindow`，覆盖组字期间（`hasMarkedText()`）拦截、`Esc` 关闭/取消、快捷键录制与冲突回滚。
- **跨进程剪贴板交接与焦点追踪**：
  - [NativeAlfredHarness.swift](../Tests/NativeAlfredHarness/NativeAlfredHarness.swift) 通过另一个持有焦点的 `NSTextView` 进程从本次专用具名板读取带恢复标记的文本、回写回执并逐字节比对，连续切换面板多轮；
  - [Tests/ClipboardFocusTrace.swift](../Tests/ClipboardFocusTrace.swift) 负责记录焦点变化至 `clipboard-focus.txt`，发生第三方应用抢占前台时保留现场记录供排查。

### 4.3 视觉回归与无障碍对比度自动化

#### A. V2.1 视觉对照与防篡改溯源（`verify-ui-v21.py`）
- 渲染核心：[Tests/VisualV21Harness/VisualV21Snapshot.swift](../Tests/VisualV21Harness/VisualV21Snapshot.swift)
  - 针对每个场景 ID 切换 `DevPilotTheme`（`.midnight` / `.daylight` / `.pine` / `.dusk`）、浅深色 `NSAppearance` 与菜单宽度（`400` / `480` / `540`）；
  - 在无边框 `NSWindow` + `NSHostingView` 中按目标点尺寸（`width_px / 2`, `height_px / 2`）布局；
  - 使用 2x Retina `NSBitmapImageRep` 配合 `view.cacheDisplay(in: view.bounds, to: bitmap)` 导出 PNG。
- 对照与溯源：[scripts/verify-ui-v21.py](../scripts/verify-ui-v21.py)
  - 按 `Settings` / `Services` / `Workflow` / `Clipboard` / `Rest` 分组批量执行夹具（如 `Tests/VisualV21Harness/V21*Fixtures.swift`）；
  - 使用 **Pillow**（`Image`、`ImageChops`）生成原生截图、参考裁切、三栏对照图及 `comparison.json`；
  - 为原始与暂存 Swift 源码、生成入口、静态库、模块、资源、参考图和输出文件计算 **SHA-256**，写入 `provenance.json` 与 `capture-manifest.csv`；运行期间若输入文件被改动则直接失败并保留失败收据。

#### B. WCAG 对比度自动断言（`ClipboardFilterHarness.swift`）
- 通过 `python3 apps/mac-devpilot/scripts/verify-clipboard-preview.py --filters` 触发；
- 将控件与背景 `NSColor` 转至 `.sRGB`，按线性化相对亮度公式计算对比度：
  `(Lmax + 0.05) / (Lmin + 0.05)`
- 校验正文文本目标 `>= 4.5:1`、关键图标/边框/开关滑块目标 `>= 3:1`；
- 覆盖 64 个筛选状态与 48 张空白/已输入/聚焦搜索框及开关截图（详情见 [.trellis/spec/mac-devpilot/native/clipboard.md](../../../.trellis/spec/mac-devpilot/native/clipboard.md)）。

### 4.4 单元测试与证据记录

- `DevPilotCore` 与 `DevPilotPetKit` 的纯逻辑及视图模型验证使用 SwiftPM **Swift Testing**（`import Testing`），配合 `-warnings-as-errors` 串行运行；
- [scripts/verify.sh](../scripts/verify.sh) 与 [scripts/record-command.py](../scripts/record-command.py) 将实际命令、UTC 时间、平台/工具链版本、退出码和日志输出统一保存到 `apps/mac-devpilot/build/evidence/*.json` 与 `*.txt`（该目录由 Git 忽略）。

---

## 5. 现有 UI 自动化夹具与脚本清单

| 覆盖范围 | 编排脚本 | Harness / 夹具源码 | 主要隔离与验证点 |
| --- | --- | --- | --- |
| 生产 XCUITest（阻断） | [scripts/verify-native-ui.sh](../scripts/verify-native-ui.sh) | [Tests/UITests/MacDevPilotUITests.swift](../Tests/UITests/MacDevPilotUITests.swift) | fail-closed `BLOCKED`，防止启动真实生产包 |
| 设置窗口、服务冲突导航、剪贴板回焦 | [scripts/verify-settings-window.py](../scripts/verify-settings-window.py) | [Tests/NativeSettingsHarness/NativeSettingsHarness.swift](../Tests/NativeSettingsHarness/NativeSettingsHarness.swift) | 隔离 App + Fake Runtime/Ports/Login + 具名剪贴板 + `ClipboardFocusTrace` |
| 剪贴板采样、OCR 与备份恢复 | [scripts/verify-clipboard-sampler.py](../scripts/verify-clipboard-sampler.py) | [Tests/NativeClipboardHarness/NativeClipboardHarness.swift](../Tests/NativeClipboardHarness/NativeClipboardHarness.swift) | 临时库、合成中英文 PNG、Vision OCR、具名板、加密导出/恢复 |
| 剪贴板图片预览、筛选与对比度 | [scripts/verify-clipboard-preview.py](../scripts/verify-clipboard-preview.py) | [Tests/NativeClipboardPreviewHarness/](../Tests/NativeClipboardPreviewHarness/) | PNG 像素/降采样；`--filters` 执行 64 筛选状态与 WCAG sRGB 对比度校验 |
| 剪贴板 Carbon 热键注册与冲突 | [scripts/verify-clipboard-hotkey.py](../scripts/verify-clipboard-hotkey.py) | [Tests/NativeClipboardHotKeyHarness/NativeClipboardHotKeyHarness.swift](../Tests/NativeClipboardHotKeyHarness/NativeClipboardHotKeyHarness.swift) | Carbon 注册、冲突回滚与定向回调 |
| Alfred 工作台、文件搜索、工作流与 `@bot` 交接 | [scripts/verify-alfred-assistant.py](../scripts/verify-alfred-assistant.py) | [Tests/NativeAlfredHarness/NativeAlfredHarness.swift](../Tests/NativeAlfredHarness/NativeAlfredHarness.swift) | 模拟模型/网关、跨进程 `NSTextView` 具名板回执、面板 10 轮切换 |
| 端口管理列表、确认与终止保护 | [scripts/verify-ports-ui.py](../scripts/verify-ports-ui.py) | [Tests/NativePortsHarness/](../Tests/NativePortsHarness/) | Fake 监听列表、`PortsViewModelChecks`、确认流程与按钮交互 |
| 智能休息状态机与遮罩窗口 | [scripts/verify-smart-break.py](../scripts/verify-smart-break.py) | [Tests/NativeSmartBreakHarness/NativeSmartBreakHarness.swift](../Tests/NativeSmartBreakHarness/NativeSmartBreakHarness.swift) | 合成按键、`cacheDisplay` 截图、窗口与状态验证 |
| 桌宠伴侣（0-TCC 校验） | [scripts/verify-pet-companion.py](../scripts/verify-pet-companion.py) | [Tests/NativePetHarness/NativePetHarness.swift](../Tests/NativePetHarness/NativePetHarness.swift) | 验证不含 `AXUIElement` / `CGWindowListCreateImage` 等越界调用 |
| 桌宠开源市场 | [scripts/verify-pet-market.py](../scripts/verify-pet-market.py) | [Tests/NativePetMarketHarness/NativePetMarketHarness.swift](../Tests/NativePetMarketHarness/NativePetMarketHarness.swift) | 隔离市场交互与 `cacheDisplay` 截图 |
| 窗口管理（Window Layout） | [scripts/verify-window-layout.py](../scripts/verify-window-layout.py) | [Tests/NativeWindowLayoutHarness/NativeWindowLayoutHarness.swift](../Tests/NativeWindowLayoutHarness/NativeWindowLayoutHarness.swift) | Fake AX、Fake Carbon HotKey、Fake 系统应用列表、临时 `UserDefaults` |
| Pack A（防休眠/自动清空/URL 清理/统一快捷键） | [scripts/verify-pack-a.py](../scripts/verify-pack-a.py) | [Tests/NativePackAHarness/NativePackAHarness.swift](../Tests/NativePackAHarness/NativePackAHarness.swift) | Fake IOKit、Fake 电源/剪贴板/通知/AX/HotKey |
| 本机大模型设置页 | [scripts/verify-local-llm.py](../scripts/verify-local-llm.py) | 脚本内嵌 Swift 夹具（`HARNESS_SWIFT`） | 零出网、临时 `HOME`/`TMPDIR`/`UserDefaults` |
| 托管运行时 / tmux | [scripts/verify-managed-runtime.py](../scripts/verify-managed-runtime.py) | [Tests/ManagedRuntimeHarness/ManagedRuntimeHarness.swift](../Tests/ManagedRuntimeHarness/ManagedRuntimeHarness.swift) | 隔离运行环境与 Runner 验证 |
| V2.1 视觉对照（跨主题/尺寸） | [scripts/verify-ui-v21.py](../scripts/verify-ui-v21.py) | [Tests/VisualV21Harness/](../Tests/VisualV21Harness/) | 2x `NSBitmapImageRep` + Pillow 三栏对照 + SHA-256 `provenance.json` |

---

## 6. 常用执行命令速查

以下命令均从仓库根目录执行：

```sh
# 1. Core 与 PetKit 单元测试
apps/mac-devpilot/scripts/verify.sh unit
swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit -Xswiftc -warnings-as-errors

# 2. 构建原生夹具所需的 Debug Core（Swift Build backend）
swift build --build-system swiftbuild --package-path apps/mac-devpilot/Packages/DevPilotCore

# 3. 运行典型原生 UI 夹具（涉及前台焦点/窗口的脚本需在已登录 GUI 会话中串行运行）
python3 apps/mac-devpilot/scripts/verify-settings-window.py
python3 apps/mac-devpilot/scripts/verify-clipboard-hotkey.py
python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py --clipboard-handoff-only
python3 apps/mac-devpilot/scripts/verify-window-layout.py
python3 apps/mac-devpilot/scripts/verify-pack-a.py
python3 apps/mac-devpilot/scripts/verify-local-llm.py

# 4. 筛选控件浅深色与 WCAG 对比度检查
python3 apps/mac-devpilot/scripts/verify-clipboard-preview.py \
  --filters --output-dir apps/mac-devpilot/build/evidence/clipboard-filters
```

---

## 7. 能力边界与仍需真机/人工验收的项目

由于夹具采用 Fake 后端、进程内 `performClick(nil)` 与定向回调，以下结果必须与脚本化证据**分开记录**，不能直接视为已由 UI 自动化覆盖：

1. **真实鼠标指针点击与系统级全局快捷键交付**（与 `performClick` / Carbon 定向回调不同）；
2. **真实 TCC 辅助功能授权下的 `⌘V` 自动粘贴**与窗口移动/缩放极限；
3. **真实中文输入法候选窗与组词体验**（夹具主要覆盖 `hasMarkedText()` 状态拦截）；
4. **VoiceOver 屏幕阅读器实际播报顺序与语义**；
5. **多显示器缩放、Apple 本机模型实机推理、Intel（`x86_64`）真机运行**；
6. **V2.1 视觉人工审阅**：`verify-ui-v21.py` 产出的 `review-pending` 仅证明截图已生成且尺寸与参考图对齐，最终视觉通过仍需逐图人工核验并记录差异。

相关规范与指南参见：[Tests/README.md](../Tests/README.md)、[AGENTS.md](../AGENTS.md)、[.trellis/spec/mac-devpilot/native/index.md](../../../.trellis/spec/mac-devpilot/native/index.md) 与 [.trellis/spec/mac-devpilot/native/ui-design-system.md](../../../.trellis/spec/mac-devpilot/native/ui-design-system.md)。
