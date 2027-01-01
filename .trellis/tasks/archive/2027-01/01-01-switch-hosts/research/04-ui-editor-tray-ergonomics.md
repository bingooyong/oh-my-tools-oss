# SwitchHosts v5.0.4 领域 4 调研：编辑器体验、分栏布局、托盘快切、搜索、Diff 预览与人因工程

> 调研范围：SwitchHosts v5.0.4（Apache-2.0，只读基线）vs Mac DevPilot（原生 macOS SwiftUI/AppKit，只读目标仓库，保留 Pack B 脏工作区）。  
> 事实标注：`[实测基线]` = 本次直接读取源码确认；`[推导估算]` = 基于架构与工作量做出的估算或设计推导。  
> 合规原则：仅做 Clean-room 设计与交互机制提炼，不复制 SwitchHosts 实现代码或资源。

---

## 1. Executive Summary

### Top-5 值得 Clean-room 复刻的 UI/UX 强项

1. **草稿与系统生效解耦 + 明确待应用状态栏（Draft-then-Apply）** `[实测基线]`  
   SwitchHosts 将本地编辑持久化到独立草稿日志，编辑过程不触发系统写入；状态栏常驻 `待应用` 状态与 `应用 / 放弃草稿` 操作，并严格区分“窗口内切换/按 `⌘S` 应用”与“退出/失焦仅保留草稿”。这在需要提权写入 `/etc/hosts` 的 macOS 上显著减少误写和多余授权弹窗。(`docs/guide.zh_hans.md:5-14`, `src/renderer/components/Editor/editorDrafts.ts:15-36`, `src/renderer/components/StatusBar.tsx:44-79`)
2. **托管边界可视化与行级语法诊断（不污染源文本）** `[实测基线]`  
   SwitchHosts 通过只读装饰层将 `# --- SWITCHHOSTS_CONTENT_START/END ---` 渲染为带主色外框与粘性（sticky）右侧标签的边界线，复制原文时不会带入标签文字；同时对合法 IP、注释行、`#` 行内链接（`⌘`-click 打开）和非法行（波浪下划线 `hl-error`）做视口级着色。(`src/renderer/components/Editor/hosts_cm.ts:34-215`, `src/renderer/components/Editor/hosts_highlight.ts:57-73`, `design-qa.md:19-59`)
3. **非激活态全屏可用悬浮面板（Tray Quick-Toggle Ergonomics）** `[实测基线]`  
   SwitchHosts 在 macOS 上专门用 `NSPanel`（`Borderless | NonactivatingPanel`、`CanJoinAllSpaces | FullScreenAuxiliary | Transient | IgnoresCycle`、`NSPopUpMenuWindowLevel`）解决全屏 Space 下点击托盘不显示和抢焦点切换 Space 的痛点，并根据可见行数预计算高度避免闪烁。Mac DevPilot 现有 `QuickCommandPanel` 已具备同类 `NSPanel` 配置，而主托盘走 SwiftUI `MenuBarExtra` `.window`。(`src-tauri/src/tray/panel.rs:51-93`, `src-tauri/src/tray/window.rs:17-42`, `docs/macos-tray-fullscreen-bug.md:1-58`)
4. **乐观开关 + 明确回滚 + 恢复态 `?` 语义** `[实测基线]`  
   列表开关在点击后立即翻转本地 UI，但如果提权写入失败或用户取消授权，父组件广播明确回滚信号绕过 Memo 恢复原状态；当后台处于“应用结果未知（unknown）”恢复态时，开关禁用并退化为带 `aria-label` 的 `?` 状态指示器，避免显示虚假的开/关状态。(`src/renderer/components/List/ListItem.tsx:35-60`, `src/renderer/components/SwitchButton.tsx:38-45`, `src/renderer/components/ApplicationRecoveryNotice.tsx:8-30`)
5. **结构化刷新失败通知与“展开即定格”** `[实测基线]`  
   单条与批量远程刷新失败均汇总到同一通知结构：默认 6 秒自动关闭，一旦用户点击展开错误详情即转为 `autoClose: false` 防止阅读时消失；支持一键复制诊断详情并按条目 ID 去重，避免旧通知覆盖新状态。(`src/renderer/components/RefreshFailureNotice.tsx:71-164`)

### 推荐的 Mac DevPilot 原生 UI 落位（结论先行）

`[推导估算]` **不要把完整的 Hosts 编辑器塞进 `ServiceMenuView` 菜单弹窗，也不要新增第二个菜单栏图标（保住刘海屏预算）**，建议采用 **三层渐进式原生落位**：

| 层级 | 原生载体 | 职责边界 |
| --- | --- | --- |
| **1. 主编辑与管理中心（Wave 1）** | **SettingsWindowController 新增 `.hosts` 侧栏 Pane**（`paneOwnsChrome` 模式，仿 `.services`） | 承接“左树列表 + 中央编辑/预览/Diff + 可折叠右检查器”的完整工作台，复用 `SettingsWindowController` 现有 1280×800 窗口、4 套主题与 `devPilotSettingsGutter`；无需新开独立常驻窗口。 |
| **2. 高频快切入口（Wave 1）** | **`ServiceMenuView` 现有 `networkSnapshotStrip` 升级**（不新增第 4 个主 Tab）+ **可折叠 Hosts 快捷开关抽屉** | 在已有 `/etc/hosts 自定义 N 条 · 重复 M` 行内直接展示激活配置摘要并支持展开快切（上限 4–6 项滚动），保护 `DevPilotMenuSize` 400×560 / 480×640 / 540×680 垂直预算与单 `MenuBarExtra` 刘海屏安全。 |
| **3. 键盘直达入口（Wave 1 预留 / Wave 2 完整）** | **`QuickCommandPanel` 新增 `/hosts` 命令模式**（注册到 `PanelRouter` + feature flag） | 支持 `/hosts <关键词>` 搜索 profile/域名、回车切换启用或跳转到 Settings `.hosts` 对应行，复用已有 `⌘K` / `⌘1..9` / `Esc` / IME `hasMarkedText()` 防护。 |

> **关键差异化补充（SwitchHosts v5.0.4 的明显缺口）** `[实测基线]`：SwitchHosts v5.0.4 **没有**提权应用前的“实时聚合预览 + Unified Diff”，且历史抽屉 `History.tsx` **没有**一键还原按钮。Mac DevPilot 应在 Wave 1 就补齐 **Apply 前聚合预览与 Unified Diff 确认层**，并在 Wave 2 为历史快照提供“对比 Diff → 载入草稿/应用”。

---

## 2. 现状对照：SwitchHosts v5.0.4 vs Mac DevPilot

| 能力维度 | SwitchHosts v5.0.4 (`file:line`) | Mac DevPilot 现状 (`file:line`) | 分类 | 工作量 | 设计决策与理由 |
| --- | --- | --- | --- | --- | --- |
| **主窗口分栏架构（注：实为三栏）** | 可折叠三栏：40px 图标轨 + 可拖拽 `LeftPanel`（树）+ `MainPanel`（编辑器）+ 可折叠 `RightPanel`（详情检查器），拖拽宽度持久化，最小 100px / 最大 50% 视口 (`src/renderer/pages/index.tsx:30-35,163-239`, `LeftPanel/index.tsx:21-50`, `RightPanel/index.tsx:167-315`) | `SettingsWindowController` 已有 `1280×800` 单例原生窗口（`contentMinSize 720×520`），支持 `paneOwnsChrome`（如 `.services` / `.workflow` 自管工具栏与分栏）和 `compact` 断点 `< 1160` (`SettingsWindowController.swift:69-70,291,552-567`) | `Wave 1 MVP` | `M` | `[实测基线]` SwitchHosts 并非单纯两栏，而是带可折叠右检查器的三栏。`[推导估算]` Mac DevPilot 在 `.hosts` Pane 内默认用**两栏（左侧配置列表 + 右侧编辑器/预览）**，元数据/远程刷新/分组引用用可切换的右侧检查器或顶部条带呈现，避免在 720–1024px 窄宽下挤压编辑器。 |
| **System Hosts 只读视图** | `id: '0'`, `is_sys: true` 固定置顶且不可拖拽/无开关 (`List/index.tsx:41-47,62-68`)；使用 `HostsViewer`（只读 CodeMirror，隐藏光标，`tabIndex=0` 保键盘选区）(`HostsViewer.tsx:21-94`, `hosts_cm.ts:289-301`)；右栏显示文件路径、规则数与历史按钮 (`RightPanel/SystemHostsPanel.tsx:53-94`)；托管块 `START`/`END` 带主色外边线和 sticky 右侧标签 (`hosts_cm.ts:34-215`, `design-qa.md:45-59`) | 已有只读解析器 `NetworkProxyInspector.parseHosts(data:wasTruncated:)` 与重复域名检测 (`NetworkProxySnapshot.swift:257-313`)，但无完整文件只读浏览器 | `Wave 1 MVP` | `S` | 置顶只读 `/etc/hosts` 视图是排障基石；可复刻“无编辑光标 + 可选区复制 + 托管边界不入剪贴板装饰层”，直接显示重复域名警告和实际文件路径。 |
| **条目类型图标与徽章（Local/Remote/Group/Folder）** | 统一 `ItemIcon` 映射 6 种图标：`local`→`IconFileText`, `remote`→`IconWorld`, `group`→`IconStack2`, `folder`→`IconFolder`/`IconFolderOpen`, `system`→`IconDeviceDesktop`, `trashcan`→`IconTrash` (`ItemIcon.tsx:20-41`)；顶栏对只读项显示 `Badge` (`TopBar/index.tsx:157-166`)；域名解析结果用绿/橙/红/灰 `Badge` (`DomainResolutionResults.tsx:41-72`) | `ui-design-system.md` 强制要求 `DevPilotStatusBadge(text:systemImage:color:)` **图标+文字成对出现，严禁纯色圆点** (`ui-design-system.md:89-95,137`, `DevPilotAppearance.swift:415-433`)；行前导图标 `15pt` 置于 `20pt` 框 (`DevPilotAppearance.swift:452-458`) | `Wave 1 MVP` | `S` | 直接复用 SF Symbols（本地 `doc.text`、远程 `globe`、组合 `square.stack`、文件夹 `folder`/`folder.fill`、系统 `desktopcomputer`、回收站 `trash`），并配合文字状态徽章（`只读`/`待应用`/`冲突`/`过期`），严格遵循 `ui-design-system.md`。 |
| **列表开关、乐观更新与回滚** | 树节点行内 `SwitchButton` (`ListItem.tsx:194-200`)；点击先设本地 `isOn`，失败/取消授权后通过 `set_hosts_on_status` 广播强制回滚 (`ListItem.tsx:35-60`, `List/index.tsx:85-103`)；恢复未知态渲染禁用 `?` 占位符 (`SwitchButton.tsx:38-45`)；支持 `Space`/`Enter` 键盘切换 (`SwitchButton.tsx:32-37`)；`write_mode` 未设定时拦截并弹模式选择框 (`List/index.tsx:86-89`, `SetWriteMode.tsx:52-88`) | `ui-design-system.md` 强制布尔行使用 `Toggle(...).toggleStyle(.switch).labelsHidden().tint(palette.primary)` (`ui-design-system.md:99-108`)；`ServiceMenuView` 已有确认仲裁器 `ConfirmationArbiterStore` 与页内覆盖层 (`ServiceMenuView.swift:104-122,1157-1254`) | `Wave 1 MVP` | `S` | 采用开关 + 失败回滚 + 未知态占位符；**差异化改进**：在 DevPilot 中**不要**每次点开关立刻弹系统提权框，可改为支持“直接应用（走 Diff 确认层）”或“加入待应用变更集批量应用”，并复用 `ConfirmationArbiterStore` 做窗内确认避免弹窗失焦。 |
| **行内操作与文件夹/组合交互** | 选中且悬停时显示编辑铅笔，远程项显示刷新图标；CSS `@container` 在窄宽（≤115px/80px/54px）下自动隐藏次要按钮保住开关 (`ListItem.tsx:164-193`, `ListItem.module.scss:88-115`)；`Tree/Node.tsx` 使用 JS 跟踪 hover 规避 WebKit 拖拽后残留 hover 的 bug (`Tree/Node.tsx:71-85`) | 原生 SwiftUI `List` / `OutlineGroup` 无 WebKit hover 残留问题；`DevPilotDensity` 提供紧凑/标准/宽松 `40/48/56pt` 行高 (`DevPilotAppearance.swift:41-59`) | `Wave 1 MVP`（基础） / `Wave 2 Advanced`（拖拽树 & Group/Folder 嵌套） | `S` / `M` | Wave 1 只需支持扁平列表 + 单层分组/文件夹和右键菜单（编辑元信息/刷新/复制/移入回收站）；Wave 2 再加多选拖拽排序与 `choice_mode`（单选/多选文件夹）。 |
| **注释切换 `⌘/` 与行号槽点击** | `⌘/` 经原生菜单项转发 `toggle_comment` (`src-tauri/src/app_menu.rs:162-164`)；支持单光标（自动下移一行模仿 IDE）、选区、多光标去重批量切换 (`hosts_highlight.ts:183-295`, `HostsEditor.tsx:257-288`)；点击行号槽切换该行 (`hosts_cm.ts:264-273`)；显式 `view.composing` 保护避免中文 IME 丢字 (`HostsEditor.tsx:241,262`) | `QuickCommandPanel` 已有成熟 `hasMarkedText()` 中文输入法保护习惯 (`QuickCommandPanel.swift:466,806`) | `Wave 1 MVP` | `S` | `⌘/`、空光标下移行、选区批量切换与 `hasMarkedText()` 防护成本低、体感极好；行号槽点击注释可作为原生 `NSTextView` 定制 ruler 的加分项（Wave 1 可选或 Wave 2）。 |
| **Hosts 语法高亮与非法行诊断** | 视口级 Decoration 高亮：`#` 注释 (`hl-comment`)、合法 IP (`hl-ip`, 加粗)、非法非空行 (`hl-error`, 波浪下划线)；校验正则 `/^\s*([\d.]+|[\da-f:.%lo]+)\s+\w/i` (`hosts_highlight.ts:16,57-73`, `hosts_cm.ts:62-120`, `HostsEditor.module.scss:54-71`)；注释内 URL 在按住 `⌘` 时可点击打开 (`hosts_links.ts:18-155`) | `ClipboardCodeHighlighter` 已实现 O(N) 线性字节扫描器（`maxHighlightBytes = 64KB`），但目前枚举仅有 14 种语言、8 类 token，无 `hosts` 语言、无 `ip`/`invalid` token (`ClipboardCodeHighlighter.swift:3-50,72,455-478`)；`ClipboardCodeSyntaxPalette` 已完成 4 套主题全色值对比度校准（最低 `5.73:1`）(`ClipboardPanel.swift:4412-4486`) | `Wave 1 MVP`（IP/域名/注释/非法行/重复域名） / `Wave 2 Advanced`（注释 URL `⌘`-click） | `M` | **关键强化**：SwitchHosts 的 `HOSTS_LINE_RE` 只校 IPv4/IPv6 字符集，会把 `999.999.999.999 foo` 当合法行；Mac DevPilot 在 `DevPilotCore` 新增纯 Swift `HostsSyntaxHighlighter`（复用 O(N) 扫描模式），应使用严格 IPv4/IPv6 解析（如 `inet_pton` / `IPv4Address`）+ 主机名校验，同时高亮 **IP / Hostname / `# comment` / 托管边界 / Invalid 行（波浪下划线+行尾/Tooltip 原因） / 重复域名告警**。色板直接基于 `ClipboardCodeSyntaxPalette` + `palette.danger`/`palette.warning`，零主题撕裂。 |
| **实时聚合预览 & 提权 Apply 前 Unified Diff** | **缺失** `[实测基线]`：SwitchHosts v5.0.4 仅在备份导入时有 `ImportPreview` (`src/renderer/components/TopBar/ImportPreview.tsx:68-472`)，在切换/保存时**没有**提权写入前的聚合结果预览或 Unified Diff（已全库 grep `src/renderer/` 与 `src-tauri/src/` 核实无 diff 视图）。 | 尚未实现 Hosts 模块；已有 `ConfirmationArbiterStore` 与页内模态确认层范式 (`ServiceMenuView.swift:1157-1254`) | `Wave 1 MVP`（**差异化核心**） | `M` | Mac DevPilot 安全定位更高：**任何提权写入 `/etc/hosts` 前，必须提供实时聚合结果预览 + 与当前磁盘 `/etc/hosts` 的 Unified Diff（新增 `+`、删除 `-`、保留行数统计、重复域名/非法行告警）**，确认后再触发特权写入。 |
| **草稿自动保存与异常恢复条** | 编辑即落盘 `localStorage` 草稿 (`editorDrafts.ts:44-110`)；状态栏显示 `待应用` + `应用` / `放弃草稿` (`StatusBar.tsx:44-79`)；冲突/损坏草稿支持弹窗放弃重载 (`HostsEditor.tsx:629-656`)；`ApplicationRecoveryNotice` 在保存失败或状态未知时置顶告警并提供“重新应用已保存设置” (`ApplicationRecoveryNotice.tsx:8-30`) | `ServiceMenuView` 已有 `serviceReturnNotice` 与 `errorMessage` 内联提示模式 (`ServiceMenuView.swift:361-376`)；无编辑器草稿日志 | `Wave 1 MVP` | `M` | `[推导估算]` 照搬“编辑写独立草稿，显式点击 Apply / `⌘S` 才走 Diff 确认并提权写入”的状态机，彻底避免编辑中失焦误触发授权弹窗。 |
| **跨 Profile 全局搜索与替换 (`find`)** | 独立窗口 (`src-tauri/src/find.rs:647-783`)，支持正则、忽略大小写、历史下拉、虚拟化 29px 行、可拖拽列宽 (`src/renderer/pages/find.tsx:39-57,418-456,1022-1115`)；双击跳源编辑器并居中选中 (`HostsEditor.tsx:291-304,601-624`)；支持单条替换（带 UTF-16 偏移补偿）和全部替换（后台记录 `pending-content-sync.json`）(`find.tsx:96-117,745-835`, `docs/guide.zh_hans.md:36`) | `QuickCommandPanel` 已有 `PanelRouter` 多模式路由 (`/svc`, `/port`, `/tool`, `@bot`, `/find`, `/wf`) 与虚拟化列表 (`WorkflowContracts.swift:4-134`, `QuickCommandPanel.swift:950-1000`) | `Wave 1 MVP`（列表过滤 + 单文档查找） / `Wave 2 Advanced`（跨 Profile 正则搜索替换 + `/hosts` HUD） | `S` / `M` | Wave 1 提供侧栏搜索框过滤 Profile + 原生 `NSTextView` `⌘F` 页内查找替换；Wave 2 再补齐跨 Profile 搜索（含只读项标记、跳转高亮、替换前 Diff 预览）及 `QuickCommandPanel` `/hosts` 直达命令。 |
| **历史时间线与恢复** | `History.tsx` 侧抽屉展示只读 `HostsViewer` + 右侧 220px 时间戳列表（显示行数与字节数）+ 启用开关 + 条数上限（超出预览删除数并二次确认）(`History.tsx:52-135,266-450`)。**注 `[实测基线]`**：当前抽屉仅有 `清空 / 删除选中 / 关闭`，**没有**一键还原按钮。 | 尚无 Hosts 历史；`DevPilotAppearance` 已定义 `monoSmall` 与卡片规范，可做内联 Sheet / 抽屉 | `Wave 2 Advanced` | `M` | 复刻“时间线 + 预览 + 保留上限控制（缩小上限时预览待删条数）”，并**补上 SwitchHosts 缺失的“与当前对比 Diff → 载入草稿/恢复”**能力，且备份编码转换前的原始字节。 |
| **回收站 (Trashcan)** | 左栏切换视图查看软删除条目，显示标题与类型图标，右键支持 `还原` / `永久删除`（二次危险确认），顶部支持 `清空回收站`；草稿随条目保留直到永久删除 (`Trashcan.tsx:24-112`, `TrashcanItem.tsx:25-115`, `docs/guide.zh_hans.md:13`) | `SettingsPane` 无回收站通用组件 | `Wave 2 Advanced` | `S` | 软删除 + 保留关联草稿 + 永久删除二次确认非常实用，但非 Wave 1 阻断项（Wave 1 删除可直接带确认弹窗或保留单步 `⌘Z` 撤销/最近备份）。 |
| **托盘快切弹窗与菜单栏标题** | `tray.tsx` 为独立 300px 宽、300–600px 动态高 `NSPanel`（全屏 Space 可见、非激活不抢焦点）(`src-tauri/src/tray/window.rs:12-42`, `tray/panel.rs:51-93`)；双击条目聚焦主窗定位 (`ListItem.tsx:148-152`)；`show_title_on_tray` 在菜单栏显示激活名（最长 20 字截断）(`src-tauri/src/tray.rs:459-504`) | 单一 `MenuBarExtra` `.window` (`MacDevPilotApp.swift:21-65`)；仅 `MenuBarIcon` 模板图标 + 2 个微型角标（`7pt`/`8pt`），严守刘海屏宽度预算 (`MacDevPilotApp.swift:68-102`)；`ServiceMenuView` 已有 `networkSnapshotStrip` 显示 `/etc/hosts` 摘要 (`ServiceMenuView.swift:707-832`) | `Wave 1 MVP`（弹窗内快切条带） / **`Reject`**（`show_title_on_tray` 长文本标题） | `S` | **必须 Reject `show_title_on_tray`** `[实测基线]`：Mac DevPilot 为多合一工具箱，若在菜单栏追加最长 20 字符的 hosts 标题，会直接挤爆 MacBook 刘海屏菜单栏预算并触发系统隐藏。快切入口应收敛进现有 `ServiceMenuView` 弹窗内部。 |
| **键盘快捷键体系** | 原生应用菜单：`⌘N` 新建、`⌘,` 设置、`⌘/` 注释、`⌘F` 查找、`⌘H` 隐藏、`⌘Q` 退出 (`app_menu.rs:88-166`)；编辑器内 `⌘S` 应用草稿 (`HostsEditor.tsx:354-362`)；开关 `Space`/`Enter` (`SwitchButton.tsx:32-37`)；`⌘`-click 注释链接 (`hosts_links.ts:69-74`) | `ServiceMenuView` 含 `⌘,` 设置、`⌘Q` 退出 (`ServiceMenuView.swift:280,986`)；`QuickCommandPanel` 含 `Ctrl+Tab` / `⌘K` 切换模式、`⌘↩` 次操作、`⌘C` 复制、`⌘1..9` 直达、`Esc` 退出 (`QuickCommandPanel.swift:814-850`) | `Wave 1 MVP` | `S` | 在 `.hosts` Pane 作用域内绑定 `⌘N`、`⌘S`（触发 Diff 确认或保存草稿）、`⌘/`、`⌘F`、`⌘↩`（应用）；**不**默认抢占新的全局热键，避免冲突与快捷键设置负担。 |
| **远程刷新失败通知** | 单条与批量失败共用 `RefreshFailureNotice`：部分失败用橙色三角，全失败用红色圆圈；展示失败原因与建议；点击“详情”展开 `<pre>` 堆栈并将 `autoClose` 切为 `false`；带一键复制诊断按钮；按条目 ID 去重退役旧通知 (`RefreshFailureNotice.tsx:52-164`) | 无内置远程 hosts 刷新器 | `Wave 2 Advanced`（随远程 Hosts 源上线） | `S` | 与 Wave 2 远程 URL / DoH 域名订阅同步上线；原生 SwiftUI 可直接以 `.hosts` 顶栏可展开告警 Banner + 复制诊断按钮实现，不依赖瞬态 toast 丢失报错。 |
| **导入预览 (`ImportPreview`)** | 读取备份后生成内存会话，支持 `追加 / 替换` 双模式、树勾选、同名/同内容标记、逐项只读预览、替换二次确认、过期/变更 rebase (`ImportPreview.tsx:68-472`) | 无 | `Wave 2 Advanced` | `M` | 很好的防误覆盖交互；Mac DevPilot 导入 SwitchHosts JSON 或 `.hosts` 文件时建议沿用“内存预览 → 冲突标记 → 确认导入”模式。 |
| **辅助权限/写入模式偏好 (`SetWriteMode`, `Pref/*`)** | 首次开关弹出 `append` vs `overwrite` 模式模态框 (`SetWriteMode.tsx:52-88`)；`Pref/General.tsx` 管理语言、主题、写入模式、单多选模式与 macOS `SMAppService` helper 安装/修复/卸载 (`Pref/General.tsx:33-105,155-305`)；`Pref/Advanced.tsx` 管理去重、启动刷新、轻量模式、HTTP API、DoH DNS、数据目录迁移 (`Pref/Advanced.tsx:115-268`) | `SettingsWindowController` 已内置 `SMAppService` `SystemLoginItemController` (`SettingsWindowController.swift:22-64`) 与统一设置框架 | `Wave 1 MVP`（写入模式仅保留受管区块 append）/ `Wave 2 Advanced`（DoH、helper 管理、数据目录迁移） | `S`–`M` | Wave 1 默认采用**受管标记区块（append-safe）**，绝不静默覆盖用户原有 `/etc/hosts` 条目；`overwrite` 模式可延迟或仅作显式高级选项；HTTP API 与遥测（`send_usage_data`）在 Mac DevPilot 默认 **Reject**（或按独立安全评审处理）。 |
| **Domain Resolution 结果展开** | 针对 `source === 'domain'` 远程项，用 `<details>` 展示已解析/过期/失败/待定数量摘要，并逐域名列出 IP、错误与上次成功时间 (`DomainResolutionResults.tsx:15-92`) | 无 | `Wave 2 Advanced` | `S` | 若 Wave 2 引入域名动态解析 profile，直接用 `DevPilotStatusBadge`（带 SF Symbol + 中文标签）呈现四种解析状态即可。 |
| **内置 `send_usage_data` 遥测与第三方 Web 壳依赖** | `Pref/Advanced.tsx:215-221` 含匿名统计开关；整体基于 Tauri + WKWebView + Mantine + CodeMirror (`design-qa.md`, `HostsEditor.tsx`) | Mac DevPilot 为纯原生 SwiftUI/AppKit + 本地零遥测理念（参考仓库 `AGENTS.md`） | `Reject` | — | 拒绝任何遥测上报与嵌入 WebView 编辑器（避免双主题不同步、内存开销与 WebKit hover/IME 兼容包袱）。 |

---

## 3. Mac DevPilot 原生 UI 落位与设计系统适配规范

### 3.1 为什么选「Settings `.hosts` Pane + `ServiceMenuView` 快切 + `/hosts` HUD」，而不是独立大窗？

`[推导估算]`：
- **对比独立 Hosts Manager 窗口**：Mac DevPilot 已经是 `LSUIElement` 菜单栏应用，所有管理工作台（`.services`、`.ports`、`.workflow`、`.gateway`、`.localLLM`）均集中在单例 `SettingsWindowController` (`1280×800`, 最小 `720×520`) 内 (`SettingsWindowController.swift:69-70,291,515-521`)。再开独立大窗会分裂窗口激活态（`LSUIElement` 已有专门 `activateForSettings()` 竞态处理，见 `SettingsWindowController.swift:312-328`）、主题与快捷键管理。
- **对比仅放普通表单 Settings Pane**：普通 Pane 固定 `maxWidth: 996` 且外层套 `ScrollView` (`SettingsWindowController.swift:793-801`)，不适合代码编辑器与 Diff 对比视图。因此 `.hosts` **必须加入 `paneOwnsChrome`**（与 `.services` / `.workflow` 相同，`SettingsWindowController.swift:552-555`），自行拥有内部工具栏、分栏滚动与底栏 `StatusBar`，同时遵守 `\.devPilotSettingsGutter` (`24` / `42pt`)。

### 3.2 四处精确落位设计

#### A. 侧栏与导航 (`SettingsWindowController.swift`)
- 在 `SettingsPane` 新增 `case hosts = "Hosts"`（`navGroups[0]`「开发环境」组内，建议紧随 `.ports` 之后：`[.services, .toolbox, .ports, .hosts, .workflow, .gateway, .localLLM]`）。
- **唯一 SF Symbol**（严格核对 `ui-design-system.md:62-79` 现有 15 个符号未占用）：推荐 `globe.desk` 或 `list.bullet.rectangle.portrait`（推荐 `doc.text.below.ecg` 语义弱于 `list.bullet.rectangle.portrait`；若强调网络映射可用 `point.3.connected.trianglepath.dotted`；更贴合 hosts 文件本质的是 `list.bullet.rectangle`）。最终定案前须确认不与未来其他 Pane 重复。
- 标题栏复用 `DevPilotSettingsTitle`（`52×52`、圆角 `13pt`、`22pt` 白色 SF Symbol）。

#### B. `.hosts` 主工作台布局（Wave 1）
```text
┌────────────────────────────────────────────────────────────────────────────┐
│ [图标] Hosts 管理  ·  [搜索/过滤...]  [+ 新建]  [Diff 预览 & 应用(N)] [ⓘ] │ ← 自管 Toolbar
├──────────────────┬───────────────────────────────────┬─────────────────────┤
│ 左栏 (240–280pt)  │ 中央区 (flex, ≥420pt)              │ 可折叠右检查器       │
│                  │ ┌───────────────────────────────┐ │ (260pt, 默认折叠)    │
│ • 系统 Hosts (只读)│ │ [编辑] [聚合预览] [Diff (+3 -1)]│ │                     │
│ ──────────────── │ ├───────────────────────────────┤ │ 类型 / 规则数 / 路径 │
│ 配置列表          │ │ 01 │ # --- DEV_PILOT START ---│ │ 重复域名告警列表     │
│ [icon] 本地开发 [●]│ │ 02 │ 127.0.0.1  api.local    │ │ (Wave 2: 远程 URL、 │
│ [icon] 联调环境 [ ]│ │ 03 │ 999.1.1.1  bad.host ~~~~│ │  刷新间隔、历史快照) │
│   ⚠ 待应用草稿    │ └───────────────────────────────┘ │                     │
│                  │ 状态栏: 42 行 · 1.2 KB · 待应用  │                     │
│ (Wave 2: 回收站)  │ [放弃草稿]          [预览变更并应用]│                     │
└──────────────────┴───────────────────────────────────┴─────────────────────┘
```
- **严格遵循 `ui-design-system.md`**：
  - 所有包裹区域/卡片使用 `DevPilotSettingsCardBox`（`18pt` 内边距，`cardCornerRadius = 13pt`，**禁止 `0px` 贴边卡片**）和 `DevPilotSettingsDivider()`。
  - 开关统一使用 `Toggle(...).toggleStyle(.switch).labelsHidden().tint(palette.primary)`。
  - 分段切换（`编辑 / 聚合预览 / Diff` 恰好 **3 个短选项**）合法使用 `.pickerStyle(.segmented)`；后续偏好设置里 ≥4 项的选择器用 `.pickerStyle(.menu)`（`180–220pt`）。
  - 按钮使用 `DevPilotButtonStyle(prominent:)`，禁用态与错误提示遵循 `DevPilotTypography`（**禁止 `.font(.caption)` / `.font(.headline)`**）。
  - 文案不暴露内部 Swift 类型名或 Store 名称。

#### C. `ServiceMenuView` 托盘快切与刘海屏预算保护
`[实测基线]` 约束核查：
- `MacDevPilotApp.swift:21-102` 只有一个 `MenuBarExtra` 图标 (`MenuBarIcon`)，右侧已叠加最多 2 个 7–8pt 小角标（防休眠、智能休息暂停）。**严禁再往菜单栏增加 hosts 文本标题或第二个图标。**
- `ServiceMenuView.swift:98-102` 按屏幕 `visibleFrame` 将弹窗限制在 `DevPilotMenuSize`：`compact 400×560` / `standard 480×640` / `wide 540×680`。
- `ServiceMenuView.swift:707-832` **已存在** `networkSnapshotStrip`（折叠条，展开后显示 `IPv4`、代理摘要、`/etc/hosts 自定义 N 条 · 重复 M`、`刷新`、`复制 IP`）。

`[推导估算]` 推荐零侵入整合方案：
- **不新增第 4 个顶部 `MenuTab`**（保住 `services / ports / smartBreak` 紧凑感与 `400px` 宽度可读性）。
- 在 `networkSnapshotCard` 的 `hostsSummaryLabel` 行增加轻量按钮 **「管理…」**（跳转到 Settings `.hosts`），以及当用户配置了至少 1 个 hosts profile 时，在下方提供紧凑的 **「Hosts 快切」** 可折叠列表（默认最多显示 3 行、`ScrollView` 封顶高度 `~132pt`，避免在 `compact 400×560` 下挤占服务列表）。
- 若存在待应用变更或未知恢复态，在 `networkSnapshotStrip` 折叠条右侧挂 `DevPilotStatusBadge`（如 `exclamationmark.triangle` + `待应用`），不新增任何常驻高度行。

#### D. `QuickCommandPanel` `/hosts` 模式（Wave 1 预留路由，Wave 2 完整）
- 参照 `WorkflowContracts.swift:4-134` 在 `PanelMode` 增加 `case hosts` 与 `PanelFeatureFlags.hostsEnabled` 开关，注册 `/hosts` 前缀到 `PanelRouter`。
- 交互：`⌘K`/热键唤起 → 输入 `/hosts staging` → 列出匹配 Profile 与“打开 `/etc/hosts` 预览” → `Enter` 触发切换（若需提权则先弹窗/跳 Settings 展示 Diff 确认，不在 HUD 内盲写系统文件）；`⌘↩` 打开 Settings `.hosts` 定位到该条目。
- 复用现有 `hasMarkedText()`、`⌘1..9`、`Esc`、失焦不抢焦点等行为 (`QuickCommandPanel.swift:805-852`)。

### 3.3 四套主题与语法高亮色板对齐方案

Mac DevPilot 的 4 套主题（`midnight` / `daylight` / `pine` / `dusk`）定义在 `DevPilotAppearance.swift:108-181`。Hosts 编辑器语法着色与 Diff 高亮**禁止硬编码 SwitchHosts 的 SCSS 颜色**，建议直接复用 `ClipboardCodeSyntaxPalette`（已在 4 套主题下验证对 `palette.panel` 与 `palette.well` 对比度 **≥5.73:1**，`ClipboardPanel.swift:4412-4486`）：

| Hosts 语法元素 | 复用 Token 来源 | 视觉修饰（非纯色区分，满足无障碍） |
| --- | --- | --- |
| IP 地址（IPv4/IPv6 合法） | `syntax.number` 或 `syntax.typeName` | `.semibold` 等宽字体 (`DevPilotTypography.mono`) |
| Hostname / 别名 | `syntax.plain` | 常规等宽字体 |
| `# 注释`（含行尾注释） | `syntax.comment` | 常规等宽，降低视觉权重 |
| 托管区块 `START`/`END` | `palette.accent` + `palette.separator` 边线 | 上/下 `1pt` 主题色细线 + 右侧 `DevPilotStatusBadge` 式只读标签（不入剪贴板） |
| **非法行诊断** | `palette.danger`（与背景对比 ≥4.5:1 复核） | **波浪下划线 + 行首 `exclamationmark.circle` 图标**（支持 hover/点击显示具体原因，如“IPv4 八位组超出 0–255”） |
| **重复域名冲突** | `palette.warning` | **虚线下划线 + 行尾小型计数/告警标记** |
| Diff 新增行 / 删除行 | `palette.success.opacity(0.12)` / `palette.danger.opacity(0.12)` 底色 | **行首 `+` / `-` 字符标识 + 语义色边条**（严禁仅靠红绿底色区分） |
| 高对比度 / 减少动态 / 降低透明度 | `DevPilotPalette(_:increasedContrast:)` & `DevPilotDesign` | 遵循 `ui-design-system.md:133-139` |

---

## 4. 关键风险与待实测验证项

1. **大文件性能边界** `[推导估算]`：SwitchHosts 使用 CodeMirror 6 视口装饰；原生 `NSTextView` 若遇数万行广告屏蔽 hosts 文件，全量 `NSAttributedString` 重绘可能卡顿。建议借鉴 `ClipboardCodeHighlighter.maxHighlightBytes = 64KB` 策略（`ClipboardCodeHighlighter.swift:72`）：≤128KB 实时逐行语法高亮；>128KB 降级为视口可见范围异步着色（或纯等宽文本 + 后台异步诊断汇总），确保滚动 60fps 与输入零阻塞。
2. **IME 与多光标编辑** `[实测基线]`：SwitchHosts 在 `HostsEditor.tsx:241,262` 特意跳过 `view.composing` 避免中文输入法吞字；原生 `NSTextView` 同样必须在 `⌘/`、`⌘F`、`⌘S` 前检查 `hasMarkedText()`。
3. **提权确认与 `MenuBarExtra` 窗口层级** `[实测基线]`：`ServiceMenuView.swift:1157-1254` 注释明确指出系统 `Alert` 会抢走 `MenuBarExtra` 焦点导致弹窗提前关闭。因此 **在托盘快切点击需要提权的 Hosts 开关时，优先跳转到单例 `SettingsWindowController` 的 `.hosts` Diff 确认页（或使用带确认的页内覆盖层 + OS 授权回调）**，避免弹窗在确认前消失。
4. **对比度实测门禁** `[推导估算]`：新增 Hosts `invalid` 行、`Diff` `+`/`-` 行底色前，必须按 `ui-design-system.md:131-133` 的相对亮度公式在 `midnight` / `daylight` / `pine` / `dusk` 四套皮肤下逐项实测文本对比度 ≥4.5:1、边框与图标 ≥3:1，并通过 Swift 6 `-warnings-as-errors` 构建与 720px / 1280px 视觉审查。
5. **待实测确认的边界** `[推导估算]`：本调研为纯静态代码审计，尚未运行 SwitchHosts 或 Mac DevPilot 构建与真实 `/etc/hosts` 读写实验。后续实现阶段应单独补齐：① `NSTextView` 在 50KB / 200KB 文件下的打字延迟基线；② 全屏 Space 下从 `ServiceMenuView` 跳转 `.hosts` Pane 并弹出 OS 授权框的焦点回归测试。
