# Pack B 技术设计（design.md）

## 1. 模块边界（零工程/Harness 漂移）
- 新增纯 Swift 领域模块全部位于 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`：
  - `NetworkProxySnapshot.swift`（B2）
  - `SSHConfigParser.swift`（B4）
  - `TextSnippetEngine.swift`（B3）
  - `DevMicroToolsEngine.swift`（B6）
  - `BundledToolboxCatalog.swift`（B6）
- 扩展既有文件：
  - `ClipboardColorParser.swift`（B1：WCAG 2.1）
  - `BuiltInToolsEngine.swift`（B6：`cron `/`chmod `/`unit `/`tz ` + `regex `/`diff ` 深链提示，保留 `emptyStateCatalog()` 不变）
  - `ClipboardPreferences.swift`（B3：`TextSnippetPreferences`，`devpilot.snippets.v1` fail-closed）
  - `BundledToolbox.swift`（B6：`open(toolSlug:)` + `pendingToolSlug`）
  - `AlfredCommandCoordinator.swift` + `MacDevPilotApp.swift`（`/color`、`/net`、`/snip`、`/ssh`、`/tool`，**不改动 `init(...)` 签名**）
  - `ClipboardSettingsView.swift`（B3：`"快捷文本片段"` 卡片）
  - `ClipboardPanel.swift`（B1：WCAG 徽标与 `"屏幕取色"`）
  - `ServiceMenuView.swift`（B2：默认折叠的按需网络/代理快照条，**不新增 `MenuTab`**）

## 2. 关键安全不变量
- **B2**：`NetworkProxyInspector` 剥离代理 URL `user:pass@` 并过 `ClipboardSecretScanner`；`/etc/hosts` 使用 `O_NOFOLLOW` + regular file + `≤ 256 KiB`；不调用 CoreWLAN。
- **B3**：`TextSnippetEngine.expand` 单遍非递归替换（`{clipboard}` 内含 `{uuid}` 绝不二次展开），入库与输出均过 `ClipboardSecretScanner`；`devpilot.snippets.v1` 损坏保留原字节。
- **B4**：`SSHConfigParser` 全程 `O_NOFOLLOW` + `st_uid == getuid()` + `realpath` 限制在 `~/.ssh/` + `depth ≤ 4` + 总字节 `≤ 256 KiB`；永不打开 `IdentityFile`；别名严格 `^[A-Za-z0-9._-]+$`；不导出给 MCP/LLM/Logs。
- **B6**：`BundledToolboxCatalog.isValidSlug` 严格 `^[a-z0-9-]+$`（1–64 字符、无首尾 `-`、无 `..` 或 `/`）；无静态 FX 汇率；`regex`/`diff` 深链至 ToolDock。
