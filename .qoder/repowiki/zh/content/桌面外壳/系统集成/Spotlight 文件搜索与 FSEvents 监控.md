# 剪贴板历史与预览

<cite>
**本文引用的文件**
- [ClipboardPanel.swift](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift)
- [ClipboardSettingsView.swift](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift)
- [DevPilotShortcutSettings.swift](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotShortcutSettings.swift)
- [V21ClipboardFixtures.swift](file://apps/mac-devpilot/Tests/VisualV21Harness/V21ClipboardFixtures.swift)
- [verify-clipboard-preview.py](file://apps/mac-devpilot/scripts/verify-clipboard-preview.py)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构中的相关位置](#项目结构中的相关位置)
3. [双通道核心组件](#双通道核心组件)
4. [系统架构总览](#系统架构总览)
5. [关键流程分析](#关键流程分析)
6. [状态迁移与生命周期](#状态迁移与生命周期)
7. [性能与资源特性](#性能与资源特性)
8. [故障处理与用户提示](#故障处理与用户提示)
9. [视觉测试与验证闭环](#视觉测试与验证闭环)
10. [结论](#结论)

## 简介

剪贴板历史与预览功能为 MacDevPilot 菜单栏应用提供本地复制记录的采集、持久化、列表预览和快捷复制。该能力把图片解码、缓存请求、窗口生命周期、焦点恢复、Markdown 安全解析和全局快捷键注册解耦成可独立验证的层级：

- `ClipboardPanelController` 负责面板窗口创建、搜索字段委托、选中项同步、`⌘C` 与 `⌘1…⌘9` 本地热键消费，以及关闭时把激活交还给目标窗口。
- `ClipboardImageDecoder` 在后台线程完成 `CGImageSource` 完整图像和 64 像素缩略图的解码；`ClipboardImageCache` 以 entry ID 与图片哈希作为缓存键，按“预览 / 缩略图”两种版本维护 NSCache，并通过取消续体让并发调用者各自停止等待。
- `ClipboardHistoryPanel`、`ClipboardHistoryView` 及配套的 `ClipboardPanelSelection`、`ClipboardPanelFixture` 组成 SwiftUI 表现层，接收查询、筛选、固定标记和原始文本切换。
- `ClipboardShortcutSettingsRow` 是独立的可复用视图，嵌入统一快捷键设置页，使用本地 `ClipboardHotKeyRecorder` 录入并直接绑定到 `ClipboardController.setHotKey`。

本仓库不使用 Apple Spotlight 查询，也不依赖全局剪贴板读取来驱动界面渲染——它通过隔离 pasteboard、隔离 SQLite 存储和历史仓库采样实现可视化快照与离屏截图。因此文档中描述的“剪贴板预览”应准确理解为“应用内离线 + 会话采集混合模式下的本地历史记录”，而非任何平台级服务。

[本节不直接分析具体源文件]

## 项目结构中的相关位置

与目标主题直接相关的代码位于 macOS 桌面应用的 Swift 源代码、SwiftUI 视图和可视化夹具目录：

| 文件 | 职责 |
|---|---|
| `apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift` | 面板控制器、背景解码、共享解码队列、NSCache 命中/取消、Markdown 预览块解析与选择同步。 |
| `apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift` | 采集开关、图片记录、保存方式、保留时间、排除规则及独立的 `ClipboardShortcutSettingsRow` 录制入口。 |
| `apps/mac-devpilot/Apps/MacDevPilot/DevPilotShortcutSettings.swift` | 快捷键设置容器，以 `shortcutGroup` 将剪贴板、快捷命令、文件搜索、前台屏保四项并列展示。 |
| `apps/mac-devpilot/Tests/VisualV21Harness/V21ClipboardFixtures.swift` | 隔离偏好、合成 PNG 与损坏 PNG、Markdown 安全检查、K01/K02/K06 命令面板及 S05 管理宿主截图生成。 |
| `apps/mac-devpilot/scripts/verify-clipboard-preview.py` | 用 `swiftc -parse-as-library` 编译预览样本，执行原生断言后产出结果 JSON。 |

```mermaid
graph TB
  subgraph "应用协调层"
    Coord["AlfredCommandCoordinator"]
  end

  subgraph "面板控制层"
    PanelCtrl["ClipboardPanelController<br/>窗口 / 输入 / 焦点"]
  end

  subgraph "解码与缓存层"
    Decoder["ClipboardImageDecoder<br/>完整图 / 64px 缩略图"]
    Cache["ClipboardImageCache<br/>预览 NSCache / 缩略图 NSCache"]
  end

  subgraph "SwiftUI 表现层"
    HistoryPanel["ClipboardHistoryPanel"]
    HistoryView["ClipboardHistoryView"]
    Selection["ClipboardPanelSelection"]
  end

  subgraph "输入与设置"
    ShortcutRow["ClipboardShortcutSettingsRow"]
    Recorder["ClipboardHotKeyRecorder"]
    HotkeyButton["ClipboardHotKeyButton"]
  end

  subgraph "夹具与验证"
    Fixtures["V21ClipboardFixtures"]
    Script["verify-clipboard-preview.py"]
  end

  Coord --> PanelCtrl
  PanelCtrl --> HistoryPanel
  HistoryPanel --> HistoryView
  HistoryView --> Selection
  HistoryView --> Decoder
  Decoder --> Cache
  ShortcutRow --> Recorder
  Recorder --> HotkeyButton
  Fixtures --> PanelCtrl
  Fixtures --> HistoryView
  Script --> PanelCtrl
```

**Section sources**
- [ClipboardPanel.swift:250-340](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L250-L340)
- [ClipboardPanel.swift:430-650](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L430-L650)
- [ClipboardSettingsView.swift:463-578](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift#L463-L578)
- [DevPilotShortcutSettings.swift:1-150](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotShortcutSettings.swift#L1-L150)
- [V21ClipboardFixtures.swift:1-200](file://apps/mac-devpilot/Tests/VisualV21Harness/V21ClipboardFixtures.swift#L1-L200)
- [verify-clipboard-preview.py:1-109](file://apps/mac-devpilot/scripts/verify-clipboard-preview.py#L1-L109)

## 双通道核心组件

### 显示通道：`ClipboardPanelController`

面板控制器继承 `NSWindowController`、`NSWindowDelegate`，并承担以下职责：

| 成员 | 作用 |
|---|---|
| `model` | 注入的 `ClipboardController`，负责真实历史记录、筛选和复制。 |
| `selection` | 当前查询、已选 ID、固定过滤、类型过滤、原始模式及紧凑预览标志。 |
| `imageCache` | 容量分别为 16 和 120 的图片缓存。 |
| `appCache` | 基于 source bundle ID 的应用元数据查找。 |
| `previousFocus` | 从其他应用唤起或窗口切换后用于恢复原焦点。 |

#### 窗口构造与尺寸约束

内部通过 `makePanel()` 构建 `NSRect(x: 0, y: 0, width: 1100, height: 740)` 的 `ClipboardHistoryPanel`，风格组合包含 `.titled`、`.closable`、`.resizable`、`.fullSizeContentView` 和 `.nonactivatingPanel`；标题被隐藏且标题栏透明，窗口层级设为 `.floating`，最小尺寸为 560×360。若存在主屏可用区域，会把内容尺寸裁剪为 `min(1100, frame.width)` 与 `min(740, frame.height)`。

`show(query:selecting:returningTo:)` 的处理规则如下：

1. 窗口已存在且可见时，若非 key 窗口则先记录焦点目标；有查询时才更新查询和选择项，否则仅 `orderFront`。
2. 不存在窗口时先关闭旧实例，重置选择，若有查询则在进入前写入并预选首行，随后创建新窗口并在后台 `reloadHistoryAndSelect(panel:)` 重新加载历史后再补选。
3. 搜索框初始为空字符串，查询值保存在 selection 中而非实时写入控件，避免首次绘制空值。

#### 焦点恢复语义

`PanelFocusTarget` 根据 `NSWorkspace.shared.frontmostApplication` 与 `processIdentifier` 决定返回目标是当前 AppKit 窗口的 key window，还是非自身应用的 `activate(from:options:)` 目标。如果 DevPilot 由显式动作（如文件选择器）激活，会先 `yieldActivation(to:)` 再 `activate(from:)`。

`windowDidResignKey` 使用延迟任务检查 `panel.isKeyWindow == false`，规避 AppKit 在 order front 期间短暂放弃现有 key window 导致的误关闭。

#### 搜索字段与快捷键拦截

`controlTextDidChange` 更新 `selection.query` 后重新选择首个结果。`handleKey(_:)` 首先跳过带有 marked text 的情况，使 IME 候选导航不受阻塞；然后依次处理 `Escape`、`⌘C`、`⌘1…⌘9` 快速复制。数字键通过 `quickCopyIndex(for:)` 取索引并调用 `quickCopy(at:)`。

```mermaid
flowchart TD
  Show(["show(query:, selecting:, returningTo:)"]) --> Exists{"窗口已存在?"}
  Exists -->|是| Front["orderFront; 有查询才更新"]
  Exists -->|否| CloseOld["close(); 重置 selection"]
  CloseOld --> QueryCheck{"是否传入 query?"}
  QueryCheck -->|是| SaveQuery["selection.query = query"]
  QueryCheck -->|否| Create
  SaveQuery --> SelectFirst["selectFirstResult()"]
  SelectFirst --> Create["create panel + center"]
  Create --> Order["orderFront + reloadHistoryAndSelect"]
  Front --> End(["结束"])
  Order --> End
```

**图表来源**
- [ClipboardPanel.swift:68-134](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L68-L134)

**Section sources**
- [ClipboardPanel.swift:68-134](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L68-L134)
- [ClipboardPanel.swift:1-67](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L1-L67)
- [ClipboardPanel.swift:340-430](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L340-L430)

### 解码通道：`ClipboardImageDecoder` 与 `ClipboardImageCache`

背景解码的设计依据是：解码 5K 截图会阻塞调用方 65–140 ms，因此两个版本的解码都应放在后台执行。`CGImage` 不可变且满足 `Sendable`，可以跨线程边界返回；真正的 `NSImage` 包装在主 actor 上构建。

| 方法 | 行为 |
|---|---|
| `decode(pngData:)` | 关闭缓存选项并取第 0 帧；强制使用 RGB 或 sRGB color space；用 premultipliedLast 的 `CGContext` 绘制一次，让 ImageIO 可能存在的 lazy provider 在解码阶段物化像素。 |
| `decodeThumbnail(pngData:maxPixelSize:)` | 通过 `kCGImageSourceCreateThumbnailFromImageAlways` + `kCGImageSourceCreateThumbnailWithTransform` 直接从 PNG source 取 64 像素缩略图，不经过完整大图。 |

`ClipboardImageCache.Request` 由 entry ID、`sha256Hex` 和 rendition 构成 cacheKey；同一张图片的不同 size 共享同一个字节缓冲，但分别进入预览与缩略图两个缓存空间。

| 成员 | 用途 |
|---|---|
| `previews` | `NSCache`，countLimit 默认 16。 |
| `thumbnails` | `NSCache`，countLimit 默认 120。 |
| `pending` | 尚未开始执行的请求及其等待续体。 |
| `queue` | 单端 FIFO 请求列。 |
| `running` | 每种 rendition 最多一个正在执行的 decode Task，避免快速切换产生多个全尺寸位图。 |

`image(for:rendition:)` 的并发模型是：

1. 命中缓存直接返回。
2. 若已有相同 `Request` 在 `pending` 中，追加 waiter 而不再重复入队。
3. 否则写入 bytes 并把 request 加入 queue。
4. `startNext(for:)` 只处理队列中第一个符合 renditon 的请求，成功后置 slot，直到 decode 返回才继续下一个。
5. 取消时使用 `withTaskCancellationHandler`，取消后从 `cancelWaiter` 移除并 resume nil；如果对应 job 已经运行，就 cancel 其 detached Task。

```mermaid
sequenceDiagram
  participant View as "SwiftUI 预览视图"
  participant Cache as "ClipboardImageCache"
  participant Queue as "queue / running"
  participant Decode as "ClipboardImageDecoder"

  View->>Cache: "image(for: .preview)"
  Cache->>Cache: "cachedImage 命中?"
  alt 未命中
    Cache->>Queue: "入队 request"
    Cache->>Cache: "startNext(.preview)"
    Queue-->>Cache: "取出首个 request"
    Cache->>Decode: "Task.detached.decode(bytes, .preview)"
    Decode-->>Cache: "CGImage? (可能为 nil)"
    Cache->>Cache: "finish(request, decoded)"
    Cache-->>View: "NSImage? 或 nil"
  else 命中
    Cache-->>View: "直接返回 NSImage"
  end
```

**图表来源**
- [ClipboardPanel.swift:460-650](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L460-L650)

**Section sources**
- [ClipboardPanel.swift:460-650](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L460-L650)

### Markdown 预览解析边界

`ClipboardPanelFixture.fixtureMarkdownPreviewChecks()` 使用 `ClipboardMarkdownPreview.parse` 解析一段含 heading、超链接引用、空行和代码块的示例，并断言：

- 块数量正好为 4；
- 首块为 `heading(1, "Heading")`；
- 第三个块为 quote，其 `characters == "Local label"`；
- 引用中的所有 run 的 link 都为 nil；
- 第四个块为 code，内容为 `"code  "`，包括尾部两个空格。

这构成了对外部资源的明确边界：链接引用保持为纯文本标签而不被打开，反引号内的尾随空白被保留，外部 URL 不作为受信任导航目标。

**Section sources**
- [ClipboardPanel.swift:250-330](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L250-L330)

### 快捷键设置入口：`ClipboardShortcutSettingsRow`

`ClipboardShortcutSettingsRow` 是一个不持有业务状态的纯视图，通过 `ObservedObject ClipboardController` 读取 `shortcut`、`activeShortcut`、`hotKeyStatus.message`，并把变更写入 `setHotKey(_:)`。

其布局包括：

1. 宽度固定为 135、高度 24 的 `ClipboardHotKeyRecorder`。
2. 当默认快捷键存在且尚未登记冲突时显示“恢复默认（displayName）”。
3. 当已配置快捷键时显示“移除”。
4. 说明文本：“打开剪贴板历史。按 ↑ ↓ 选择，按回车复制并返回原应用，再按 ⌘V 粘贴。”
5. `hotKeyStatus.message`，带 `devpilot.clipboard.shortcutStatus` 标识。
6. `activeShortcutWarning(model:)` 在状态为 `.conflict` 或 `.unavailable` 且有 active shortcut 时显示“原快捷键 X 仍可使用。”

整个组在 `preferencesNeedReset` 为真时被禁用。

底层 `ClipboardHotKeyRecorder` 是 `NSViewRepresentable`，封装 `ClipboardHotKeyButton`。按钮优先通过 `performKeyEquivalent(with:)` 捕获，其次回退到 `keyDown(with:)`；`ESC` 直接终止录入失败，非法 keyCode 提示“请换一个组合键”，成功时停止录入并回调 `onChoose`。

`DevPilotShortcutSettings.contents` 中的 `launchers` 以 `shortcutGroup` 把“剪贴板历史”放在最前面，其 symbol 为 `list.clipboard`、颜色来自 primary palette，并把 `openClipboard` 作为外部打开动作。

**Section sources**
- [ClipboardSettingsView.swift:463-578](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift#L463-L578)
- [DevPilotShortcutSettings.swift:1-150](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotShortcutSettings.swift#L1-L150)

## 系统架构总览

剪贴板历史的触发路径分为三个入口：历史采集与状态由 `ClipboardController` 统一管理；面板由 `ClipboardPanelController.show` 构建；快捷键设置由 `ClipboardShortcutSettingsRow` 提供独立录入槽位。

```mermaid
sequenceDiagram
  participant User as "用户"
  participant Row as "ClipboardShortcutSettingsRow"
  participant Ctrl as "ClipboardController"
  participant Panel as "ClipboardPanelController"
  participant View as "ClipboardHistoryView"
  participant Cache as "ClipboardImageCache"

  User->>Row: "点击录入组合键"
  Row->>Ctrl: "setHotKey(shortcut)"
  User->>Panel: "快捷命令 / 目录入口 show(...)"
  Panel->>Panel: "makePanel / center / orderFront"
  Panel->>View: "传递 model / selection / imageCache"
  View->>Cache: "image(for: .thumbnail / .preview)"
  Cache-->>View: "NSImage? 并写入 NSCache"
  Note over View,Cache: "PNG 头损坏时返回 nil，UI 显示加载失败但文字仍可复制"
  User->>Panel: "⌘C / ⌘1…⌘9"
  Panel->>Panel: "copySelected() / quickCopy(at:)"
```

**图表来源**
- [ClipboardPanel.swift:68-134](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L68-L134)
- [ClipboardSettingsView.swift:463-578](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift#L463-L578)
- [V21ClipboardFixtures.swift:17-110](file://apps/mac-devpilot/Tests/VisualV21Harness/V21ClipboardFixtures.swift#L17-L110)

## 关键流程分析

### `show` 与面板生命周期

`show(query:selecting:returningTo:)` 是面板唯一公开入口。每次打开都会：

1. 记录 `PanelFocusTarget`，使离开时的 `restore()` 能回到正确对象。
2. `reset(selecting:)` 清空查询、固定过滤、类型过滤并关闭紧凑预览。
3. 若传入了查询，立刻写入 `selection.query`，以便创建面板前先预选首项。
4. 创建 `ClipboardHistoryPanel`，并将 `devPilotAppearance()`、圆角、搜索字段占位符和 `accessibilityIdentifier` 一并注入。
5. 调用 `orderFront`，即 `orderFrontRegardless()` + `makeKey()` + `searchField?.makeFirstResponder()`。
6. 通过 `reloadHistoryAndSelect(panel:)` 在 `Task` 中执行 `model.reloadHistory()`，确认控制器仍是当前窗口后再做选择；若选定 ID 已在 `results` 中则不再覆盖。

`dismiss(restoringFocus:)` 在找不到窗口的情况下同样调用 `clearPreviews()`，否则会先把 `delegate` 置 nil、`orderOut(nil)`、调用 `target.restore()`，再清空 `contentView` 和 close。这是保证“关闭写入方后可由全新控制器从临时 SQLite 读回”的前提。

**Section sources**
- [ClipboardPanel.swift:68-134](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L68-L134)
- [ClipboardPanel.swift:304-340](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L304-L340)

### 查询、类型与固定项交集

搜索结果来自 `model.filteredEntries(query:pinnedOnly:kind:)`；选择通过 `selectEntry(_:)` 校验 ID 仍在 `results` 中后才写入 `selection.select(id, showCompactPreview: true)`。这一守卫保证了关闭后重开同一条目不会误选不在当前筛选条件下的条目。

`reloadHistoryAndSelect` 里先 `await reloadHistory()`，再判断 `results.contains` 后才 `selectFirstResult()`；因此查询变化会刷新候选集合，但只在结果非空时自动改选首项，而不是无意义地清空当前选择。

**Section sources**
- [ClipboardPanel.swift:118-133](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L118-L133)
- [ClipboardPanel.swift:342-370](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L342-L370)

### 按键路由与输入法保护

`handleKey(_:)` 的顺序是：

1. 若 focused editor 存在 marked text，直接返回 false 交给输入法。
2. `Escape` → `dismiss(restoringFocus: true)`。
3. `⌘C` 在有选中编辑范围时返回 false，否则非重复事件下 `copySelected()`。
4. `⌘` 加数字键按 `quickCopyIndex(for:)` 快速复制。
5. 其他修改键或字符键均返回 false，交由 AppKit 默认流程处理。

这种“IME 优先 + 空修改键匹配”的策略解释了 K01/K02/K06 场景下中文输入、`⌃Tab` 切回剪贴板和选区优先的验收记录。

**Section sources**
- [ClipboardPanel.swift:372-430](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L372-L430)

### 损坏 PNG 与原文复制的容错分支

夹具在写入历史时同时保存一张正常 PNG 和一张只有 24 字节的损坏 PNG，并用 `require` 检查：

- `ClipboardPanelController.fixtureMarkdownPreviewChecks()` 通过，证明 Markdown 块数量和链接剥离逻辑未随修改退化。
- `ClipboardImageDecoder.decode(pngData: corruptPNG) == nil` 确认损坏输入不会误判成功。
- `clipboard.copy(id: text.id)` 成功，并且 `board.string(forType: .string)?.utf8.elementsEqual(text.text.utf8)` 表明 UTF-8 原始字节逐位一致。
- `clipboard.copy(id: broken.id)` 成功，且 `board.data(forType: .png) == Data(corruptPNG)` 保证不会用 nil 或替换数据写回剪贴板。

这意味着预览解码失败只是视觉分支的降级，不会阻止普通文本复制和损坏图像的原始字节回传。

**Section sources**
- [V21ClipboardFixtures.swift:46-72](file://apps/mac-devpilot/Tests/VisualV21Harness/V21ClipboardFixtures.swift#L46-L72)
- [ClipboardPanel.swift:250-330](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L250-L330)

### 独立快捷键 Store 的协作关系

虽然本页面聚焦剪贴板历史，但其快捷键行为由统一的快捷键协调机制支撑。`ClipboardShortcutSettingsRow` 只负责把本地录制的 `ClipboardHotKey?` 交给 `ClipboardController.setHotKey`，而真正的 Carbon 注册、冲突检测、回滚与 `isFileSearchHotKeyRegistered` 等状态则由协调层提供。

`DevPilotShortcutSettings` 左侧的 `launchers` 以固定的 `ViewThatFits(in: .horizontal)` 把四组入口并列展示，其中：

- 剪贴板历史使用 `ClipboardShortcutSettingsRow(model:)`。
- 快捷命令使用 `QuickCommandShortcutRecorderRow`，并把 `onValidationChanged` 回填到 `validationMessage`。
- 文件搜索启用条件是 `commandFlags.fileSearchEnabled && fileSearchHotKeySettings.enabled`。
- 全局录制状态由 `isRecordingHotKey || isFileSearchHotKeyRecording` 同时控制。

**Section sources**
- [DevPilotShortcutSettings.swift:1-150](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotShortcutSettings.swift#L1-L150)
- [ClipboardSettingsView.swift:463-578](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift#L463-L578)

## 状态迁移与生命周期

### 采集状态

`ClipboardSettingsView` 通过 `model.captureStatus` 在仪表盘左上角渲染不同状态：

| 状态 | 显示文案 | 额外操作 |
|---|---|---|
| `.monitoring` | “正在采集” | “暂停 15 分钟” |
| `.paused` | 对应的 message | “恢复采集” |
| `.permissionDenied` / `.readUnavailable` | 错误消息 | “打开系统设置” + “重试” |
| `.disabled` / `.sessionUnavailable` / `.storageUnavailable` / `.settingsUnavailable` | 无 | 操作区为空视图 |

`captureActions` 还区分了暂停、恢复、权限拒绝、未就绪和不可用五种分支，其中后三者不显示任何按钮，避免向用户暴露不可操作的交互。

### 保存与清理状态

存储方式通过分段选择切换 `ClipboardStorageMode.session` 与 `ClipboardsStorageMode.disk`，保存后 `storageDetail` 显示“本机存储不可用。修复后才能继续保存。”、“新历史保存在当前账户的本机磁盘。”或“历史只在本次运行中保留，退出时固定项也会消失。”三类文案。

保留时间为 24 小时、7 天、30 天三档，默认项不受保留期清理，这一点在详情页中以“固定项不按时间清理。”明示。

**Section sources**
- [ClipboardSettingsView.swift:1-200](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift#L1-L200)

### 面板焦点与窗口激活

| 触发 | 受影响状态 |
|---|---|
| `PanelFocusTarget.init()` | 区分自身应用和其他应用的前端进程。 |
| `show(...)` 发现已有窗口 | `orderFront`，不重复创建控制器。 |
| `show(...)` 新建窗口 | `center()` + `orderFront` + 后台 `reloadHistoryAndSelect`。 |
| `windowDidResignKey` | 仅在真正失焦时延时关闭，避免 AppKit 过渡期间的误判。 |
| `windowShouldClose` | 转为 `dismiss(restoringFocus: true)`，把激活交还给之前的键窗口或外部应用。 |
| `dismiss(restoringFocus:)` | `orderOut` → `target.restore()` → 清空 `contentView` 与 `close()`。 |
| 无窗口 `dismiss` | 仅 `clearPreviews()`，避免后台任务残留。 |

**Section sources**
- [ClipboardPanel.swift:1-67](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L1-L67)
- [ClipboardPanel.swift:304-340](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L304-L340)

## 性能与资源特性

| 特性 | 行为 |
|---|---|
| 每 renditon 单任务解码 | `running[Rendition: Decode]` 限制同一时刻只有一个 full-size 解码。 |
| 并发请求合并 | `pending[request]?.waiters[waiterID] = continuation` 让相同条目多次 `image(for:)` 共享一次 `Task.detached`。 |
| 独立取消续体 | `cancelWaiter(waiterID, for: request)` 按 waiter ID 注销，不会因取消一个等待者而中断另一个。 |
| NSCache 上限 | 预览 16 个、缩略图 120 个，由初始化参数控制。 |
| 64 像素缩略图 | 通过 `kCGImageSourceThumbnailMaxPixelSize` 直接由 PNG source 抽取，不走完整大图。 |
| 首帧物化 | 全尺寸解码先用 RGB/premultipliedLast 的 CGContext 绘制一次，避免首帧 SwiftUI draw 退回主线程解码。 |
| 取消安全 | `withTaskCancellationHandler` 确保取消时不留下悬挂 waiter；decode 中多处 `!Task.isCancelled` 分支提前返回。 |
| UI 侧防重 | `publishGeneration` 和 `results.contains` 守卫防止无意义的重新选择或重复发布。 |

需要特别注意：`ClipboardImageCache` 的 `cacheKey` 由 `entryID` 与 `sha256Hex` 组成。若同一 ID 的图片发生替换，新旧结果不会互相污染；但同时这也意味着删除某条历史后再次插入同名 UUID 会导致预期之外的缓存碰撞，因此夹具要求所有样本通过隔离仓库和独立 pasteboard 生成。

**Section sources**
- [ClipboardPanel.swift:460-650](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L460-L650)

## 故障处理与用户提示

| 故障场景 | 处理方式 | 用户可见状态 |
|---|---|---|
| PNG 损坏或不是有效 PNG | `ClipboardImageDecoder.decode/pngData:` 返回 nil | 预览显示加载失败，但正文与普通文本仍然可复制 |
| 原 PNG 字节长度不足 | 副本判定为失败，但仍执行 `clipboard.copy` | “复制失败”；同时把原始损坏字节写入剪贴板 |
| 搜索条件无结果 | `selectEntry(_:)` 守卫失效，不覆盖 `selection.id` | 列表为空，原有选择保持不变 |
| IME 正在输入 | `handleKey` 立即返回 false | 候选词导航不被截断 |
| 快捷键冲突或不可用 | `activeShortcutWarning(model:)` 显示“原快捷键 X 仍可使用。” | 红色警告文本 |
| 设置需要重置 | `ClipboardShortcutSettingsRow` 整体 disabled | 无法录入或删除快捷键 |
| 面板窗口失去 key | 定时器延迟检查后关闭 | 窗口在不活跃时回收 |
| 外部应用唤起时焦点错误 | `PanelFocusTarget.restore()` 走 `activate(from:)` 而非 `makeKey()` | 返回目标应用而非停留在菜单条 |

需要强调的是 `dismiss(restoringFocus:)` 会在关闭窗口前后两次 `clearPreviews()`：找不到窗口时只清理一次，找到窗口时在 `orderOut` 之后再次清理。这样既能在长时间运行后回收 NSCache，又不会在关闭过程中意外影响还未结束的异步 `Task.detached` 解码任务。

**Section sources**
- [ClipboardPanel.swift:304-340](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L304-L340)
- [ClipboardSettingsView.swift:463-578](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift#L463-L578)
- [ClipboardPanel.swift:250-330](file://apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift#L250-L330)

## 视觉测试与验证闭环

`V21ClipboardFixtures.capture(snapshot:scratch:)` 承担 V2.1 的端到端离屏截图任务，其顺序是：

1. 建立 `scratch/clipboard-visual-history` 目录，使用 `SystemClipboardPasteboard.withUniqueName()` 创建隔离 pasteboard。
2. `nightFlightPNG()` 从编译后资源目录读取名为 `DevPilotNightFlight` 的图像，断言其精确尺寸为 1586×992，再转成 PNG 并通过 `ClipboardImageSanitizer.strippingTextChunks` 清洗文本 chunk。
3. `seedHistory` 写入两条真实摘要、一条 24 字节损坏 PNG、一条 6 行终端输出、一条带 HTTP 链接的 Safari 记录、一条 JSON 配置文件、一条 Preview 生成的正常 PNG 和一条以 `# 并发任务排查记录` 开头的 Markdown 记录，并对后两者的 ID 执行 `setPinned(true)`。
4. 以 `automaticMonitoring: false` 创建 `ClipboardController`，启动后轮询最多 90 × 20ms 直到 entries 达到 8 条，断言状态为 `.monitoring` 且全部 `isPersisted`。
5. 逐项断言文本、PNG、损坏 PNG 三条样本都能被选取；断言 `fixtureMarkdownPreviewChecks()` 通过；断言损坏 PNG 解码为 nil；断言普通文本复制得到完全一致的 UTF-8 字节，损坏 PNG 复制得到的 PNG 数据与原字节相等。
6. 依次生成 C01–C07，分别对应原始全文、原始二进制、图片详情、损坏 PNG、固定项、查询过滤和晴空主题。
7. 依次生成 K01、K02、K06，其中 K02 开启历史模式，K06 使用浅色主题；K01 至少要求 8 条候选结果。
8. 最后以 `SettingsNavigation(pane: .clipboard)` 和 `shortcutSettingsBuilder` 注入 `ClipboardShortcutSettingsRow` 生成 S05。

`captureWindow(_:id:window:light:)` 会设置 appearance，`layoutSubtreeIfNeeded()` 两次并插入 275ms 等待，再以 `writePNG` 写出 PNG。随后以 `bitmap.pixelsWide / 2, 0` 读取顶部中心像素的 alpha 分量，必须等于 1。这个检查替代了旧版“顶部 64 像素透明”的判断，对应新版 `NSHostingView.safeAreaRegions = []` 让视图覆盖完整面板的变化。

`nightFlightPNG()` 是 V2.1 图像加载的关键契约：

- 资源名必须为 `DevPilotNightFlight`；
- CGImage 宽必须为 1586、高必须为 992；
- 转换 PNG 后还要调用 `strippingTextChunks`；
- 任意一步失败都以 `Could not load the 1586 × 992 DevPilotNightFlight asset` 抛出 fixture 错误。

设计包中与之配对的发行文件名是 `Night-Flight.png`，实际资源文件位于 `Assets.xcassets/DevPilotNightFlight.imageset/Contents.json`，其中的 filename 指向 `DevPilotNightFlight.png`。

```mermaid
flowchart TD
  Capture(["V21ClipboardFixtures.capture"]) --> Scratch["创建 scratch/clipboard-visual-history"]
  Scratch --> LoadAsset["读取 DevPilotNightFlight 并校验 1586 × 992"]
  LoadAsset --> Seed["写入 8 条样本历史"]
  Seed --> Controller["ClipboardController(start)"]
  Controller --> Wait{"entries 到达 8?"}
  Wait -->|否| Sleep["轮询 20ms，最多 90 次"]
  Sleep --> Wait
  Wait -->|是| Assertions["采样状态 / 持久标记 / Markdown / UTF-8 / 损坏 PNG 复制"]
  Assertions --> C["生成 C01–C07"]
  C --> K["生成 K01、K02、K06"]
  K --> S["生成 S05 管理宿主"]
  S --> TopPixel["检查 PNG 顶部中心 alpha == 1"]
```

**图表来源**
- [V21ClipboardFixtures.swift:17-200](file://apps/mac-devpilot/Tests/VisualV21Harness/V21ClipboardFixtures.swift#L17-L200)

**Section sources**
- [V21ClipboardFixtures.swift:17-200](file://apps/mac-devpilot/Tests/VisualV21Harness/V21ClipboardFixtures.swift#L17-L200)
- [V21ClipboardFixtures.swift:200-218](file://apps/mac-devpilot/Tests/VisualV21Harness/V21ClipboardFixtures.swift#L200-L218)

### 命令行验证脚本

`verify-clipboard-preview.py` 采用零窗口、零生产偏好的设计，源码声明即为 Offscreen AppKit drawing and an isolated image cache。

其行为依次为：

1. 计算脚本根并解析 `--output-dir`。
2. 校验 `Packages/DevPilotCore/.build/out/Products/Debug/libDevPilotCore.a` 存在，否则报出“Build DevPilotCore in Debug before running this harness.”。
3. 收集 `ClipboardController.swift`、`ClipboardHotKey.swift`、`ClipboardPasteboard.swift`、`ClipboardPreferences.swift`、`DevPilotAppearance.swift`、`ClipboardPanel.swift` 和 `NativeClipboardPreviewHarness.swift` 六个源文件。
4. 启动计时并以 `devpilot-preview-` 前缀创建临时目录。
5. 如果传入 `--output_dir`，写入 `clipboard-preview-result.json`，内容为 `RUNNING`。
6. 用 `xcrun swiftc` 以 Swift 6、`-strict-concurrency=complete`、`-warnings-as-errors`、`-parse-as-library`、`-O`、`-target <arch>-apple-macos14.0` 静态链接 `libDevPilotCore` 和 `-lsqlite3`，并指定 Yams `module.modulemap`。
7. 执行产物，超时 30 秒；失败时把最后 6000 字节 stdout/stderr 拼进运行时错误。
8. 读取报告中的 `result` 和 `assertions`；若不为 `PASS` 或缺少 assertion，抛错。
9. 补充 `startedAtUTC`、macOS 版本、CPU 架构和各源的 `sourceSHA256`。
10. 若指定输出目录，写入格式化后的结果 JSON，最终打印到 stdout。

这说明新版本的验证期望不是单一 PNG 比对，而是以返回值、assertion 数量和每个源文件的 SHA-256 指纹构成的可复现闭环。

**Section sources**
- [verify-clipboard-preview.py:1-109](file://apps/mac-devpilot/scripts/verify-clipboard-preview.py#L1-L109)

## 结论

`ClipboardPanelController` 和 `ClipboardImageCache` 共同构成一条“面板窗口 + 后台解码 + 两版 NSCache”的实现。前者负责窗口级别的生命周期、AppKit 焦点转移和局部本地热键消费；后者把昂贵的大图解码移出主线程、允许同一条目并发等待并独立取消，同时用 `sha256Hex` + entry ID 的双重 key 保证不同图片之间不会相互污染。

针对证据文件中记录的 V2.1 变更，可得到如下验证结果：

1. **V2.1 配色与预览能力**：`ClipboardPanelController.makePanel()` 使用 `DevPilotAppearance()`，`ClipboardHistoryView` 接收 `DevPilotPalette`，`ClipboardImageDecoder` 支持 Display P3、透明度及 16 位图片流；`V21ClipboardFixtures` 以晴空/午夜双主题生成 C01–C07。
2. **快捷键设置独立入口**：`ClipboardShortcutSettingsRow` 在 `DevPilotShortcutSettings.launchers` 中作为“剪贴板历史”分组呈现，使用 `ClipboardHotKeyRecorder` + `ClipboardHotKeyButton` 完成本地录入。
3. **PNG 损坏容忍**：损坏 PNG 解码返回 nil，预览失败，但 `clipboard.copy(id: broken.id)` 仍能返回 true 并写回原 24 字节数据。
4. **Markdown 安全边界**：`fixtureMarkdownPreviewChecks()` 验证链接被剥离为纯文本、代码块尾随空格保留。
5. **UTF-8 复制一致**：`board.string(forType: .string)?.utf8.elementsEqual(text.text.utf8)` 要求拷贝缓冲区与原文完全一致。
6. **`DevPilotNightFlight` 资产契约**：必须是 1586×992，经 PNG 转换后还要 `strippingTextChunks`；资源名 `DevPilotNightFlight`，设计包侧对应 `Night-Flight.png`。
7. **离屏截图路径**：夹具核对持续状态、损坏 PNG、外部资源边界、UTF-8 复制和 K01/K02 候选数量；顶部中心像素必须不透明。
8. **验证脚本闭合**：`verify-clipboard-preview.py` 编译并运行原生样本，以 result + assertions + 源文件 SHA-256 输出结果。

若要进一步完善工程文档，建议为 `ClipboardController`、`ClipboardImage`、`ClipboardEntry`、`ClipboardMarkdownPreview`、`SavedClipboardSetting` 和 `ClipboardStorageMode` 补充单独文件分析，因为它们承载了采样策略、增量化重建、持久化序列和用户设置契约等未在本文展开的关键接口。

[本节不直接分析具体源文件]