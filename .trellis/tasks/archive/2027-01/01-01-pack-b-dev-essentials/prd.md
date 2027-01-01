# Pack B — Zero-TCC 开发者日常效率包（PRD）

## 1. 背景与目标
依据调研汇总 `mac-app-merge-research.md`，在严格遵守 **+0 TCC 默认关闭 / 100% 公开 API / 零常驻轮询 / 无 `sudoers` / Clean-Room Swift 6** 的前提下，交付 **Pack B 首发组合（B1 + B2 + B3 + B4 + B6）**：

1. **B1 — `pack-b1-color-sampler`**：`ClipboardColorParser` 新增 WCAG 2.1 对比度计算；`ClipboardPanel` 颜色卡片、`⌘K` 面板与 `/color` 命令接入进程外 `NSColorSampler`（Display P3 → `.sRGB`）。
2. **B2 — `pack-b2-network-proxy-snapshot`**：单一只读 `NetworkProxyInspector`（接口/`utun` VPN、脱敏系统/环境变量代理及不一致告警、`O_NOFOLLOW` ≤256 KiB `/etc/hosts` 快照与 `NetworkDiagnosticFinding` 供 `v2-wp8-doctor` 复用），接入 `/net` 与 `ServiceMenuView` 默认折叠、仅点击刷新/展开的轻量快照条。
3. **B3 — `pack-b3-dynamic-snippets`**：选择器式动态文本片段 `TextSnippetEngine`（单遍非递归 `{date}`/`{time}`/`{datetime}`/`{iso8601}`/`{ts}`/`{uuid}`/`{clipboard}`，入库与展开均经 `ClipboardSecretScanner` 检查）+ `devpilot.snippets.v1` fail-closed 偏好 + `/snip` 命令 + `ClipboardSettingsView` `"快捷文本片段"` 卡片（**零 `CGEventTap`**）。
4. **B4 — `pack-b4-ssh-config-launcher`**：只读 `SSHConfigParser`（`O_NOFOLLOW`、`st_uid == getuid()`、`≤256 KiB`、`Include` `realpath` 锁死 `~/.ssh/` `depth ≤ 4`、绝不打开 `IdentityFile`、严格别名白名单 `^[A-Za-z0-9._-]+$`、敏感字段清洗、OpenSSH 首个匹配去重）+ `/ssh` 命令。
5. **B6 — `pack-b6-microtools-tooldock-deeplink`**：纯 Swift 零回溯微工具 `DevMicroToolsEngine`（`cron`、`chmod`、`unit`、`tz`，无过期静态汇率、无原生复杂 `regex`）+ `BundledToolboxCatalog` 精选工具清单（严格 slug 校验）+ `BundledToolbox.open(toolSlug:)` + `/tool` 深链（**不修改 `BuiltInToolsEngine.emptyStateCatalog()`**）。

## 2. 验收标准
- 全部新增/改动严格 +0 TCC（无 CoreWLAN SSID/BSSID、无 `CGEventTap`、无 `sudoers`、无私有框架）。
- `verify.sh unit`、`DevPilotPetKit` SwiftPM 测试、`verify.sh scaffold`（Debug/Release 通用 `arm64`/`x86_64` + smoke）、`verify-clipboard-preview.py --filters`、`verify-clipboard-sampler.py`、`verify-pack-a.py`、`verify-alfred-assistant.py`、`git diff --check` 全通过。
- 独立只读 `core-verifier-pb` 与 `ui-auditor-pb` 均给出 `APPROVE`。
