历史调研。候选接口、性能和权限决策以当前 design.md 与 W0 为准。

# Alfred 风格文件搜索：Codex 只读研究

日期：2026-12-12
范围：只读检查当前 `apps/mac-devpilot`、`.trellis/spec/mac-devpilot/native`、项目交接材料，以及公开 Alfred File Search 文档和 `morluto/rea` README。未读取秘密文件，未修改业务代码，未提交。

## 结论先行

当前 MacDevPilot 已有一个适合复用的“菜单栏入口 → 独立原生面板 → 主线程状态模型 → 后台解码/持久化”的形状，但它只服务于剪贴板历史。文件选择入口在 `ServicesSettingsView.swift:247` 已使用 `NSOpenPanel`，但仓库中没有文件索引、`NSMetadataQuery`、Quick Look、security-scoped bookmark 或文件动作服务的现成实现。因此 Alfred 文件搜索仍需新能力设计，不能声称是已有模块的薄包装。

最小可交付版本（MVP）应先做“用户显式选择的根目录 + 有界异步枚举 + 名称/路径匹配 + 预览/打开/Finder 显示”，再加入 Spotlight 全局索引、内容搜索、文件缓冲区、最近文档和标签。默认只读；所有文件动作经过已选 URL 的权限和当前文件身份校验。不要把当前服务启停的 `CommandPolicy` 当成文件动作授权，也不要为了搜索自动请求全盘访问。

## 已证实事实

### 1. 面板、键盘和生命周期可复用

- `ClipboardPanelController` 是 `@MainActor` 的 `NSWindowController`，在 `show()` 中保存前台应用/窗口、创建窗口、把焦点交给搜索字段，并异步 `reloadHistory()` 后再修正选中项（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:8-55`）。这提供了文件搜索面板可复用的“显示前记录返回目标、显示后异步加载、结果变化后选首项”模式。
- 面板固定使用无动画、可隐藏、可恢复焦点的原生窗口：`.animationBehavior = .none`、`.hidesOnDeactivate = true`、`.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]`（`ClipboardPanel.swift:82-94`）。关闭时先 `orderOut`/交还激活，再拆内容视图和缓存（`ClipboardPanel.swift:135-167`）。这正适合搜索面板的 Esc、失焦关闭和回车动作；不能在动作前加入延时或动画。
- 搜索框目前是 AppKit `NSTextField`，通过 `controlTextDidChange` 更新选择模型（`ClipboardPanel.swift:76-80`, `96-103`）。键盘路由集中在 `NSPanel.sendEvent`/`performKeyEquivalent`，已有 Esc、上下箭头、Return、`⌘C`、`⌘1`–`⌘9`（`ClipboardPanel.swift:181-238`, `263-277`）。文件搜索可沿用这一层，但需要新增路径导航、右箭头进入目录、左箭头返回目录等按键契约。
- 当前菜单栏入口由 `ServiceMenuView` 提供，顶部已有剪贴板按钮、设置按钮和稳定的可访问性标识（`apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:123-143`）。菜单通过 `onOpenClipboard` 回调打开面板（`ServiceMenuView.swift:7-32`, `127-135`）。文件搜索入口候选是同一 header 的新按钮，或独立全局快捷键；这属于规划，不是当前实现。

### 2. 设置与权限失败态已有可借鉴边界

- 设置导航是固定枚举：通用、服务、端口、智能休息、剪贴板（`apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:124-139`）。`SettingsView` 按 pane 注入具体模型，剪贴板页只在模型可用时挂载（`SettingsWindowController.swift:172-230`）。文件搜索设置应新增独立 pane，避免把路径授权、索引开关塞进服务配置。
- 剪贴板设置已把“用户确认、权限失败、重试、状态消息”分开：开启采集需要确认；权限拒绝显示“打开系统设置”和“重试”；磁盘历史切换需要确认（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardSettingsView.swift:11-43`, `46-99`, `102-145`）。文件根目录授权应复用这种显式确认和失败态，不应在输入 `/` 时静默弹系统授权。
- `ClipboardController` 暴露 `captureStatus`、`operationStatus`、`isHistoryBusy`、`storageFault` 等可观察状态，并在 `start()`/`shutdown()` 管理观察者、任务和快捷键（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift:34-77`, `106-163`）。文件搜索模型可采用同样的 `idle/indexing/ready/permissionDenied/error` 状态，但索引任务必须可取消并带 generation，避免旧结果覆盖新查询。
- App coordinator 将支持目录固定在当前用户的 `Library/Application Support/MacDevPilot`，剪贴板目录单独位于其下（`apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:102-139`）。这证明本地元数据可以放私有支持目录；但用户选定的搜索根目录不能假定位于该目录。

### 3. 现有预览和异步性能模式

- 图片预览先查 `NSCache`，缓存未命中后使用 `Task.detached` 解码，主线程只包装已物化的 `CGImage`；完整预览与 64 px 缩略图分开（`apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:296-337`, `340-429`）。搜索结果缩略图应采用同样的“后台生成、主线程发布”模式；不要在 SwiftUI 行渲染中同步读取大文件或调用 Quick Look。
- 关闭面板会递增 generation、取消 pending preview，并清空缓存（`ClipboardPanel.swift:432-437`）。文件预览必须对每个请求绑定查询 generation 和文件身份（inode/size/mtime），否则快速输入、删除或替换文件时会显示旧内容。
- 现有规范明确要求：图像采集/预览在后台进行，面板复制动作同步关闭；真实全局快捷键、权限提示、硬件和保留面板 CPU 仍需单独证据（`.trellis/spec/mac-devpilot/native/clipboard.md:64-75`, `108-158`）。这些是文件搜索验收可直接借用的“合成测试与真实门槛分离”原则。

### 4. 存储、路径与安全合同

- 剪贴板历史是 actor 串行化的 SQLite 仓库，明确区分 session/disk，设置容量、保留期、固定项和失败恢复（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardHistoryRepository.swift:169-265`, `267-395`）。文件搜索索引若持久化，应采用独立 schema/目录，不要迁移或复用 `history.sqlite3`。
- 磁盘存储检查应用 ID、schema 版本、文件大小、SQLite `quick_check`、权限和 inode；未知 schema 失败关闭（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardDiskStorage.swift:5-19`, `83-118`, `121-212`）。这为索引数据库的“版本不认识就只读/保留原字节”提供现成安全基线。
- `CatalogPrivateDirectory` 持有 0700 目录 FD，使用 `openat`/`renameat`、0600 临时文件、fsync，并在读写前后比较设备/inode/时间戳（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepositoryStorage.swift:4-53`, `56-128`, `130-161`）。索引元数据可复用该私有目录约束；用户文件内容和路径索引不能无界写入。
- `PathResolver` 只接受绝对 file URL，拒绝 NUL、未知 `${...}`、超长路径及 `%00`（`apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/PathResolver.swift:3-49`）。文件搜索输入必须先规范化为 URL，再做边界检查；搜索语法中的 `~`、`/`、`*` 只能解释为 UI 查询语义，不能交给 shell。
- 安全规划要求不提权、不读取凭据、不把不可信路径/参数当命令，并要求诊断先脱敏、存储私有（`docs/mac-devpilot/planning/SECURITY.md:5-12`, `33-50`）。文件动作应调用 `NSWorkspace`/Foundation API，不能拼接 shell 命令；路径结果展示应避免把敏感目录内容写入日志。

### 5. 当前实现中未发现的能力

`rg -n 'NSOpenPanel|NSWorkspace' apps/mac-devpilot/Apps/MacDevPilot` 可见 ServicesSettingsView.swift:247 选取入口、PortsView.swift:495 目录打开。下文候选中的书签、独立热键、持久索引、预览和性能建议已由 design.md 取代。

## 公开行为证据：Alfred

来源：[Alfred Help — File Search](https://www.alfredapp.com/help/features/file-search/)（2026-12-12 读取）。以下是公开文档事实，不是对 Alfred 私有实现的推断：

- 默认结果覆盖应用、系统偏好设置、联系人和用户加入的文件类型；`open` 关键词或空格用于打开文件，`find` 用于在 Finder 中显示，`in` 用于搜索文件内容；关键词、排除的文件类型和结果数量可在 File Search 偏好中配置。
- 文件导航以 `/` 进入根目录、`~` 进入用户目录；输入后续路径片段进行收窄，`*` 放在搜索词前表示 wildcard；可配置导航/打开文件夹使用的按键。
- 导航排序支持 Name、Creation Date、Last Modified Date，可配置文件夹置顶和升/降序；`⌘⇧I` 显示/隐藏右侧预览。
- File Buffer 通过 Option 组合键把多个结果加入缓冲区：`⌥↑` 加入、`⌥↓` 加入并前进、`⌥←` 移除最后一个、`⌥→` 对缓冲区执行动作、`⌥⌫` 清空。
- Recent Documents 从应用结果的右箭头动作进入，展示该应用最近打开的文件；公开文档特别说明对非 Cocoa 应用（例如部分 Microsoft Office）不完全兼容，未由 Alfred 打开的文件可能不可见。
- 公开页面还把 File Filters（文件类型/搜索范围）和 Tags（标签/昵称搜索）列为扩展方向。它们应当在 MVP 之后评估。

Alfred 文档描述的是用户可观察行为和配置项，不证明其内部使用 Spotlight 还是自建索引；实现选型需单独做 macOS 基准与权限验证。

## 公开方法论证据：morluto/rea

来源：[morluto/rea README](https://github.com/morluto/rea/blob/main/README.md)（MIT，2026-12-12 读取）。README 自述 REA 可检查无源码应用、解释功能、展示证据和限制，然后帮助重建；支持 native binary、JavaScript/Electron、.NET、网站、Android、固件以及记录的运行时/网络活动。其流程是“提出问题 → 工具检查目标 → 阅读证据、调用后续调查 → 解释或重建并测试”，结果应包含证据和局限。README 同时要求只分析自己拥有或获授权的软件，并遵守 Hopper/IDA 等第三方工具许可。

对本任务的可用启示是：每个 Alfred 行为都应有“目标行为、观察证据、实现假设、限制、重建测试”五列；不要把 REA 当作复制 Alfred 代码的来源。REA README 本身没有给出 Alfred 的内部协议，也没有证明任何具体 Spotlight 查询参数。

## 推断与接口候选（规划，不是现状）

### 建议的分层

1. P0 通过 NSOpenPanel 选择授权目录，保存路径与身份。
2. **MVP-B：目录导航与动作**。结果行支持右箭头进入目录、左箭头返回、Return 打开、`⌘⇧I` 或 action menu 在 Finder 显示。动作前重新 `stat`，确认仍在授权根目录内且身份未改变；失败保持面板并展示可读错误。
3. **MVP-C：预览**。先做安全的元数据/图标/文本片段预览；对图片、PDF、Quick Look 支持另一个后台 provider。预览请求必须受查询 generation、字节上限和取消约束；不可把未知文件类型直接读入内存。
4. **后续-D：Spotlight/内容搜索**。以 `NSMetadataQuery` 或 Spotlight 查询做实验性 provider，先与枚举 provider 并行对比结果和权限行为，再决定是否替换。内容搜索应有明确 `in` 关键词、文件类型白名单、大小/编码/超时限制。
5. **后续-E：文件缓冲区、最近文档、标签**。缓冲区是会话内 URL 集合，动作前逐项复核；最近文档依赖 NSDocumentController/应用事件，必须保留 Cocoa 兼容性缺口；标签需要确认是否只读 Spotlight tags，不能默认为全盘扫描。

### 候选接口

```swift
struct FileSearchQuery: Sendable, Equatable {
  var text: String
  var scope: SearchScope          // authorizedRoots, currentDirectory; home/filesystemRoot deferred
  var mode: SearchMode            // name, navigate, content
  var sort: FileSearchSort
  var foldersFirst: Bool
  var limit: Int
}

struct FileSearchItem: Identifiable, Sendable, Equatable {
  var id: FileIdentity            // device + inode + size + mtime, or provider identity
  var url: URL
  var relativePath: String
  var name: String
  var isDirectory: Bool
  var typeIdentifier: String?
  var byteCount: Int64?
  var modifiedAt: Date?
  var previewState: PreviewState
}

protocol FileSearchProvider: Sendable {
  func search(_ query: FileSearchQuery) -> AsyncThrowingStream<FileSearchItem, Error>
  func cancel(generation: UInt64)
}

protocol FilePermissionStore: Sendable {
  func roots() -> [AuthorizedRoot]
  func authorize(directory: URL) throws -> AuthorizedRoot
  func access<T>(_ root: AuthorizedRoot, _ body: (URL) throws -> T) rethrows -> T
}
```

真实权限撤销与恢复需独立会话证据。

## 性能与资源预算（建议验收值，属于推断）

这些数字是为 MVP 建立可测门槛的建议，不是 Alfred 的公开承诺：

- 首次打开面板到显示首批 20 条元数据：本地 SSD、10 万条 synthetic 文件树，p95 ≤ 300 ms；后台全量枚举不得阻塞主线程，100 ms heartbeat 不丢失。
- 增量查询（同一根目录、输入增加一个字符）p95 ≤ 100 ms；每次查询有 generation，旧 generation 的结果不得进入当前列表。
- 单个预览读取默认 ≤ 4 MiB，文本片段 ≤ 256 KiB，图片/PDF 由 Quick Look provider 限制；结果总缓存建议 64 MiB，并在面板关闭时取消/清理。
- 枚举并发度固定（建议 2–4 个 worker），结果 channel 有界（建议 256 条）；达到结果上限后仍需停止继续读目录或明确“还有更多”。
- 索引持久化应有最大条数/字节数、版本号和重建耗时统计；权限错误、循环链接、消失文件和超长路径都应计数但不刷屏。
- 空闲面板不得持续扫描；监听文件变化（若采用 FSEvents/Spotlight）应只发布受界定的变更，不得复用服务目录的两秒 watcher 语义。

## 验收建议与失败矩阵

### 合成/单元门

- 查询解析：`/`, `~`, `*`, Unicode、大小写、空查询、连续分隔符、无效路径和 NUL；证明 shell 元字符保持字面值。
- 排序与截断：名称/创建/修改时间、文件夹置顶、升降序、稳定 tie-breaker、limit；结果不得重复。
- 安全范围：根目录外 URL、符号链接逃逸、根目录替换、文件身份改变、bookmark 无效、权限撤销、目录循环、超长路径；均应拒绝或标记错误，不跨根读取。
- 取消与竞态：输入快速变化、删除/重命名、关闭面板、预览在途、旧 provider 返回；旧 generation 不能写入 UI/cache。
- 动作：打开、Finder 显示、进入目录、返回；动作失败保持面板，成功按当前面板合同同步交还焦点。
- 隐私：日志不得包含完整用户文件内容、凭据文件正文或未经必要的全路径；测试只用 synthetic roots。

### 原生/人工门

- 首次选择根目录、系统权限提示、拒绝后重试、权限撤销后恢复；需真实用户会话证据，合成 `NSOpenPanel` 点击不能替代。
- 真实 Finder 显示和不同文件类型预览；至少覆盖文本、图片、PDF、目录、不可读文件、网络卷/外接卷（若纳入范围）。
- VoiceOver：搜索字段、结果行、目录层级、当前选中项、动作失败文本；键盘焦点返回原应用。
- Intel/macOS 14 与当前 arm64/macOS 版本分别记录；构建通过不等于文件搜索原生验收通过。

### 失败处理建议

| 情况 | UI/状态建议 |
| --- | --- |
| 未配置根目录 | 空态引导“选择文件夹”，不启动全盘扫描 |
| 用户取消授权 | 保持空态，提供“选择文件夹”按钮，不记为崩溃 |
| 权限撤销或身份失效 | permissionDenied，暂停该根 |
| 枚举/Spotlight 错误 | 展示可重试的 provider 错误，保留已显示结果并标记不完整 |
| 文件在结果后消失/身份改变 | 动作前重新校验，失败提示“文件已变化” |
| 预览超限/类型不支持 | 显示图标和元数据，不读取无限正文 |
| 索引数据库未知版本/损坏 | 只读保留原文件，提供显式“重建索引”，不静默删除 |

## 待验证项

1. 当前非沙箱，发行版需复核目录访问行为。
2. macOS 14–当前版本上 `NSMetadataQuery` 的权限行为、初次索引延迟、网络/外接卷表现，以及与显式目录枚举的排序/结果差异。
3. Quick Look `QLPreviewPanel` 是否能在当前菜单栏 accessory App 生命周期中稳定托管，是否需要独立 preview window/controller。
4. Recent Documents 的可用 API 与非 Cocoa 应用缺口；不能把 Alfred 文档中的兼容性说明转成 MacDevPilot 已支持的能力。
5. 文件缓冲区动作的目标应用、Finder 选择和多文件动作协议；需要先确定是否只做“复制路径/打开/移动到废纸篓”等安全动作。
6. 用户希望支持的默认根目录、排除目录（凭据、构建产物、`node_modules` 等）和是否允许全盘搜索；这些是产品决策，当前源码没有答案。
7. 真实目录规模、用户可接受的首次索引时间、内存上限和是否需要跨重启持久化索引；上文预算是待确认的工程门槛。

## 实施顺序建议

按 W0 统一面板接入，在合成树上验证 provider。
