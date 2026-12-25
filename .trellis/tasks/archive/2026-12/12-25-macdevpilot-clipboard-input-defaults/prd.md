# MacDevPilot 剪贴板 P1/P2 输入框与默认配置优化

## Goal
让剪贴板历史入口与 P2 命令输入保持一致、轻量的输入框视觉语言，并让新用户首次使用剪贴板时直接获得可用的持久化历史。用户打开应用后无需先改设置即可采集复制内容，退出后历史仍可恢复，普通历史默认保留 30 天。

## Background and confirmed facts
- 当前工作区是 `bingooyong/feat-mac-devpilot-input`，工作区初始干净。
- 当前 `ClipboardPanelController.makePanel()` 在 `apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift:225-256` 创建原生 `NSSearchField`，并通过 `DevPilotPanelColorBridge` 将 `palette.well` 写入 `backgroundColor`。这造成 P1 剪贴板搜索框出现明显填充背景。
- P2 的 `QuickCommandPanel` 在 `apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift:496-505` 使用透明 `NSTextView` 输入区，并关闭背景绘制。
- Git 历史确认已有相关基础修复：
  - `957cab9` 恢复剪贴板面板焦点和快捷键路由，保留原生搜索框。
  - `81d73b0` 增加剪贴板过滤器对比度与布局回归检查。
  - `1974887` 引入磁盘持久化、使用统计和库过滤。
  - `c70df0e` 扩展剪贴板组织、备份和图片索引。
  这些提交已经包含在当前分支祖先中，没有发现另一个未合并分支持有更合适的输入框修复。
- 当前 `ClipboardSettings` 默认值在 `apps/mac-devpilot/Apps/MacDevPilot/ClipboardPreferences.swift:6-10` 为 `captureEnabled = false`、`storageMode = .session`、`retention = .week`。`captureImages = true` 已符合期望。
- 当前 `clipboard.md` 仍记录“采集和磁盘持久化默认关闭、默认 7 天”，与本次产品要求冲突。

## Requirements
### R1. P1 搜索输入框视觉统一
- 剪贴板历史面板的原生搜索输入框应采用与 P2 命令输入一致的透明输入区，不再显示 `palette.well` 填充背景或默认凹槽。
- 保留搜索图标、取消按钮、占位文案、键盘焦点、中文输入法 marked text、可访问性标签和既有 `devpilot.clipboard.search` 标识符。
- 输入框在浅色和深色主题下都应保持可读，焦点状态只使用系统焦点反馈或轻量轮廓，不恢复大块填充背景。

### R2. 新用户剪贴板默认配置
- 无剪贴板偏好时默认 `captureEnabled = true`。
- 无剪贴板偏好时默认 `storageMode = .disk`，退出后保留历史。
- 无剪贴板偏好时默认 `retention = .month`，即 30 天。
- `captureImages = true` 保持开启。
- `automaticOCR` 继续关闭，避免首次启用时增加 CPU、磁盘和隐私成本。用户可在设置中手动开启。

### R3. 安全恢复和兼容
- 损坏、超限或不支持版本的偏好仍然 fail closed，恢复设置不得因为新默认值而自动开始采集或写入磁盘。
- 已存在的显式偏好值必须原样保留。仅缺失偏好或缺失字段使用新的默认值。
- 现有 session/disk 切换、保留时长确认、容量清理、暂停采集和权限失败路径保持不变。

### R4. 适度优化
- 默认配置只调整首次使用体验，不新增网络、分析或后台任务。
- 保持图片采集开启，保持 OCR 关闭，保持当前磁盘额度和敏感内容过滤策略。

## Acceptance criteria
- AC1：通过原生剪贴板预览/视觉 harness，浅色和深色状态下搜索框背景透明，不再出现 P1 截图中的大块灰色填充，搜索编辑器仍可获得 key focus 并更新筛选结果。
- AC2：默认构造 `ClipboardSettings()` 得到采集开启、磁盘持久化、30 天保留、图片采集开启、OCR 关闭。
- AC3：隔离 `UserDefaults` 无偏好启动 `ClipboardController` 后，控制器进入采集状态并使用 disk/30 天策略，重建控制器仍可读回历史。
- AC4：显式 session、week、capture off 等旧偏好重启后保持原值。
- AC5：损坏偏好测试仍然得到 `preferencesNeedReset`，控制器不采集、不注册剪贴板热键写入历史。
- AC6：Swift 6 warnings-as-errors 目标编译、剪贴板 focused harness、视觉/过滤器 harness、`git diff --check` 通过。
- AC7：`.trellis/spec/mac-devpilot/native/clipboard.md` 与代码默认值一致，明确记录 OCR 继续默认关闭的取舍。

## Out of scope
- 不重做整个剪贴板面板布局，不改变 P2 QuickCommand 输入框。
- 不改变已有用户的显式偏好，不迁移或删除已有 SQLite 数据。
- 不开启自动 OCR，不改变敏感内容扫描、图片大小、磁盘额度或网络行为。
- 不宣称真实物理键盘、VoiceOver、跨应用焦点或生产安装包验收已完成。

## Risks and deferred items
- 首次默认 disk 模式会在启动时初始化 SQLite，启动失败仍由现有 storage fault UI 处理。
- 系统权限拒绝时“默认开启采集”会显示现有权限状态，不会绕过 macOS 权限。
- 透明原生 `NSSearchField` 的系统焦点绘制可能随 macOS 版本变化，保留浅色/深色视觉 harness 作为回归边界。
