# 文件搜索设计

## 设计目标
两任务入口、授权、来源、DTO 和累计预算统一见 [W0 合同](../12-12-alfred-workflows-openai-gateway/research/local-bot-plan-summary.md)。 文件模式只消费 W0 壳层。P0 只展示元数据，正文预览归 P1。

## 边界
- `FileSearchRoot` 持有稳定 ID、用户选择的标准化 URL、权限探测结果、排除规则和索引版本。MacDevPilot 保持非 App Sandbox，MVP 不使用 security-scoped bookmark，也不修改现有 entitlements。重启后根目录仍需通过路径存在性、owner、目录权限和文件身份检查，失效时进入 `permissionDenied` 并要求重新选择。
- `FileSearchProvider` 负责枚举和查询，不直接操作 UI。默认 provider 使用有界异步目录枚举，未来可替换 Spotlight provider。
- `FileSearchQuery` 解析 `/`、`~`、相对路径、`*` 前缀通配、Unicode 和排序参数。MVP 将 `/` 和 `~` 作为当前已授权根目录内的虚拟导航令牌。它们不会扩大权限或隐式启用全盘/主目录搜索，未配置匹配根目录时只显示选择目录入口。输入始终按字面值处理，禁止 shell 解释。
- `FileSearchResult` 内嵌完整 W0 FileSearchResultDTO，另存本地排序分数与时间。跨任务仅投影内嵌值，字段原样保留。P0 正文读取次数必须为零。查询、结果、路径、预览和衍生值均携带 `ActionOrigin.fileSearch`，按 W0 敏感数据处理。
- FileActionExecutor 在每次动作前执行下述完整校验。打开只接受普通、无执行位、非包文件，按扩展名映射 UTType 白名单（文本、图片、PDF），未知类型拒绝。
- UI 复用 ClipboardPanel 的 AppKit 面板生命周期、焦点恢复和输入法兼容模式，但不复用 ClipboardEntry 或 repository。

## 状态与并发
`idle -> authorizing -> indexing -> ready`，异常进入 `permissionDenied`、`incomplete` 或 `failed`。每次查询和索引任务带 generation。旧 generation 的结果、预览和变更事件不得写入当前模型。面板关闭取消未完成查询、预览和枚举。

## 权限与隐私
不自动请求全盘访问。MacDevPilot 保持非 App Sandbox，不使用 security-scoped bookmark 或新增 entitlements。首次使用通过 NSOpenPanel 让用户选择目录，保存标准化路径和文件身份摘要，启动与每次动作前重新探测目录权限。权限撤销、目录替换或身份不一致时暂停 root 并提供重选。日志不记录正文、凭据文件内容或不必要的完整路径。敏感硬排除由 provider 强制执行且不可移除。用户排除清单只能追加普通目录或模式，必须显式展示。

## A′ 集成与路径安全
只允许授权根的路径分量。非沙箱下通过 NSOpenPanel 显式选择，逐根撤销并清除缓存。

## 范围和失败矩阵

拒绝系统根、整个 home、远程卷、跨卷、包内部和别名。根从可信卷根逐段验证，避免通过祖先绕过限制。

拒绝 NUL、越界 ..、前缀碰撞、超出 8 KiB 的 UTF-8 路径和越权 scope。逐级检查规范化、折叠大小写的硬排除。以已验 root dirfd 为起点逐段 openat + O_NOFOLLOW，中间段要求 O_DIRECTORY，叶节点打开使用非阻塞模式，打开后以 fstat 确认类型。逐段 fstat 核对设备和身份，所有符号链接跳过。按 dev/inode 去重目录，重复目录拒绝，目录不按链接数拒绝。普通文件仅接受 nlink == 1，否则跳过并计入 incomplete，动作报 unsafeLink。

索引只存快照。每次动作和 P1 FilePreviewReading 独立重建上述链，持有各级描述符至本次操作结束。核对 W0 身份字段、授权与代次。预览仅从已验叶 fd 读取最多 4 MiB，前后 fstat 并从根复查当前名称绑定，严格 UTF-8 解码、扫描、脱敏后最多展示 256 KiB。任一步失败报 previewUnavailable，丢弃缓冲，仅保留仍有效的元数据，禁止 URL 回退。NSWorkspace 交接前再次核验名称，仍有交接后的竞争窗口。

无根或取消选择时显示选择入口。拒绝访问或根替换时撤销该根结果及缓存，其他根可用。跳过项或到达上限显示 incomplete 和截断计数，显式重建完成才清除。无结果保留查询。动作失败保留面板，文件变化移除失效项。Esc 恢复原焦点，成功打开则让目标应用接管。

## 性能预算
索引仅驻内存。枚举并发 2，通道容量 256。单一合成树固定种子 42，深度 8，最大扇出 256，根下共 1024 个真实目录，目录计入索引容量。目录之外共 100000 个叶条目，其中互斥的 2000 个目录符号链接、1000 个普通文件硬链接条目（500 对）、5000 个硬排除项，余下 92000 个普通文件。Unicode 名称占总数 10%。

索引 actor 管理紧凑元数据数组和相对路径池，最多 100000 条或 64 MiB，以先到者为准。查询代次独立于根代次，键入只取消旧查询，关闭清空两者。每批最多 256 条，最多显示 100 条。名称精确、前缀、子串、相对路径依次降权，类型过滤先于评分，支持目录优先、名称、创建或修改时间双向排序，同分按相对路径和根 ID 稳定排序。

macOS 14 arm64 与 Intel 分别实测。冷建为新进程空索引，热查为索引就绪后输入至首屏提交。冷建、首批 20 条、增量各 30 次，最近秩 p95 分别 ≤15s、300ms、100ms。100ms 主线程心跳不得连续丢两次。独立超限夹具验证截断。incomplete 时只允许查询已验证部分，截断标记常显。

## 敏感硬排除
非沙箱下由 provider 进程内强制执行且不可由用户移除。`~/.ssh`、`~/.aws`、`~/Library/Keychains`、`.env*`、`*.pem`、`*.key`、`*.p12`、`id_rsa*`、`.npmrc`、`.netrc` 禁止自动枚举、预览和出现在 Workflow 上下文。`NSWorkspace` 打开动作仍有 TOCTOU 残余，动作前身份复核失败即拒绝。

## Alfred 行为映射
| 目标行为 | 公开证据 | MVP 实现 | 限制 | 重建测试 |
| --- | --- | --- | --- | --- |
| `/`、`~` 导航 | Alfred File Search 文档 | 已授权根目录内虚拟导航 | 不扩大权限 | query parser + permission tests |
| `open`/空格 | Alfred File Search 文档 | 文件模式首字符空格或 `open ` 进入打开搜索，Return 打开 | 其他空格按文本，组合输入期间全部交还 IME | action harness |
| `find` 显示 Finder | Alfred File Search 文档 | 文件模式 `find ` 后 Return 或 ⌘↩ 定位 | 列表 ↑↓ 选择、→ 进入、← 返回，⌘C 复制路径并加 transienttype 和自写标记 | native harness |
| `*` 通配 | Alfred File Navigation 文档 | 查询前缀通配 | 不支持 shell glob | parser tests |
| 预览切换 | Alfred 文档 ⌘⇧I | P0 元数据，P1 用户主动文本预览 | Quick Look 原文件交接延期 | preview tests |
| File Buffer/Recent Documents | Alfred 文档 | Deferred | 另立任务 | explicit out-of-scope check |

## 风险决策
先做显式 root provider，避免全盘索引和权限扩大。文件动作只做打开、Reveal in Finder、目录进入和复制路径。移动、删除、批量动作以及文件 buffer 需要另一个带确认门的任务。REA 用于行为、证据和限制记录，不复制 Alfred 或 REA 实现。

## 统一面板与验收门禁
本任务不新增面板、热键或设置导航。P0 交付依赖 Phase 1a 的 `QuickCommandPanel`、`GlobalHotKeyRegistry` 和 SettingsWindowController 导航改造，未交付时状态为 BLOCKED。统一面板优先级沿用 MacDevPilotApp coordinator 的模态确认顺序，文件搜索只提供 mode。真实验收必须覆盖 IME marked text、空格输入消歧、Escape、Return、文件动作失败留面板和 VoiceOver。

## 安全矩阵
FS-SEC-01 至 12 依次覆盖普通硬链接、重复目录身份、符号链接替换、根替换、尺寸/mtime/权限变化、设备或 inode 变化、前缀碰撞、NUL/越界、环、跨卷、硬排除、P1 读取中替换。记录合成输入、拒绝点、typed error、读取与展示字节数。P0 和读取前拒绝均要求零读取，P1 中途失败要求零正文展示。

按 [W0 总预算与命令表](../12-12-alfred-workflows-openai-gateway/research/local-bot-plan-summary.md) 验收，1a 两类、1b 起三类确认面，同时单槽。文件模式一旦选中就拥有全部后续输入，普通文件查询以及 `find`、`open` 子命令都留在文件模式。默认剪贴板回落只允许发生在未锁定的默认剪贴板模式。范围批准前禁用 `/find ` 和 `/wf `，流程无独立热键。仅进入文件模式后解析 `find ` 定位子命令。
