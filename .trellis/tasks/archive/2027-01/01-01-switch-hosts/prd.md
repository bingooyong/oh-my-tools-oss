# SwitchHosts 原生 Hosts 管理（Wave 1 MVP PRD）

## 1. 目标与治理前提
对标 [00-switchhosts-synthesis.md](research/00-switchhosts-synthesis.md)，为 `MacDevPilot` 构建 Clean-Room、原生 Swift 6 的 `/etc/hosts` 方案管理工具，并同步修复 `SwitchHosts` v5.0.4 的两项核心 UX 短板（**应用前 Unified Diff**、**一键回滚原始基线**）与高危提权漏洞（`AEWP`、可预测临时文件 `/bin/cp`、`cmd_runner`、明文 HTTP API）。

- **治理前提（`ADR-HOSTS-01`）**：在 `docs/mac-devpilot/planning/SECURITY.md` 新增极窄范围例外，**仅**允许通过显式按钮确认后的交互式 `osascript`（`on run argv`）执行单次原子 `/etc/hosts` 替换与可选 `killall -HUP mDNSResponder`；严禁 `sudoers`、严禁保存密码、严禁 `cmd_runner`、Wave 1 严禁常驻 LaunchDaemon、严禁从 `MenuBarExtra` 直接提权。

## 2. Wave 1 MVP 范围（T0–T3）
- **T0 — `hosts-adr-elevation-spec`**：更新 `SECURITY.md`（`ADR-HOSTS-01`），新增 `.trellis/spec/mac-devpilot/native/hosts-manager.md` 与 `index.md` 索引。
- **T1 — `hosts-core-store`**：`HostsModels.swift`（树结构 day-1 schema）、`HostsAggregator.swift`（严格 UTF-8/UTF-16 解码、`START/END` 聚合、IPv4/IPv6 分桶重复诊断、Unified Diff、`⌘/` 注释切换、单遍 ≤128 KiB 语法高亮）、`HostsStore.swift`（`0700`/`0600` 原子 CAS、fail-closed 保留损坏字节、`0400` 不可变 `original.hosts` + `.bin` 备份）。
- **T2 — `hosts-elevated-writer`**：`HostsPrivilegedWriter.swift`（`0600` `O_EXCL|O_NOFOLLOW` 暂存、常量 stdin `osascript` `on run argv`、root 有界 `dd` + `openssl dgst -sha256 -r` 核验 `stagedHash`/`beforeHash`、符号链接/不可变标志拒绝、`0644 root:wheel` 原子 `mv -f`、白名单 DNS 刷新）+ 非 root 隔离负向安全测试。
- **T3 — `hosts-ui-workspace`**：`HostsManagerController.swift` + `HostsManagerViews.swift`（`SettingsWindowController` `.hosts` `paneOwnsChrome`、双栏工作区、草稿/应用状态条、语法高亮与无效行/重复诊断、`ConfirmationArbiterStore` Unified Diff 确认弹窗、一键回滚原始基线）+ `ServiceMenuView` 既有 `networkSnapshotStrip` 快捷入口 + 既有 `/hosts` 只读增强。

## 3. Wave 2 与明确拒绝项
- **Wave 2（不在本次范围）**：`group` 节点与回收站、拖拽排序、多版本 History 时间轴浏览、跨方案搜索/替换、JSON 导入导出预览、HTTPS-only `remote` 订阅与可选内网/私有 CA、Developer ID 签名专属 `SMAppService.daemon`、可选只读 UDS MCP。
- **Reject**：`AEWP`、`temp_dir`+`/bin/cp`、`SMJobBless`、`cmd_after_hosts_apply`（`/bin/sh -c`）、`:50761` TCP HTTP API、`file://` 远程源、`show_title_on_tray`、60s 空闲轮询、DoH 批量解析器、SQLite、遥测、WebView 编辑器。
