# SwitchHosts Wave 1 MVP 技术设计（design.md）

## 1. 统一上限与存储
- 单条方案：`1 MiB`（`1_048_576` B）｜ 聚合/系统 `/etc/hosts` 读/写/备份：`5 MiB`（`5_242_880` B）｜ 实时语法高亮：`128 KiB`（`131_072` B）。
- 存储：私有 `0700` 目录 + `0600` 原子 CAS（`O_NOFOLLOW`, `st_nlink == 1`，零 SQLite）；独立 `backups/` 子目录（`0700`）存不可变 `0400` `original.hosts`（首次修改前写入一次，永不覆盖/清理）与可选 `.bin` 编码转换前备份。

## 2. 写入与提权链路（`ADR-HOSTS-01`）
1. 严格读取基线 `HostsBaselineReader`（拒绝 NUL/UTF-32/非法 UTF-8/符号链接/`>5 MiB`）计算 `beforeHash`。
2. `HostsAggregator` 生成聚合结果（`# --- MACDEVPILOT_HOSTS_START ---` / `END`），支持 `.append`（保留尾行锚点）/ `.overwrite`。
3. `HostsUnifiedDiff` 交由 `ConfirmationArbiterStore` 在 `.hosts` 面板以显式按钮确认（不绑定 Return）。
4. `HostsPrivilegedWriter` 先在非特权侧复核目标文件与 `beforeHash`，再以 `O_CREAT|O_EXCL|O_NOFOLLOW` 写 `0600` 暂存文件并计算 `stagedHash`。
5. 通过 stdin 向 `/usr/bin/osascript - <5 args>` 传入常量 AppleScript（`on run argv` + `quoted form of (item i of argv as text)`，零动态插值）：校验非符号链接/非常规/不可变/`beforeHash` → `mktemp /etc/.macdevpilot-hosts.XXXXXX` → `dd bs=65536 count=81` 有界复制并核验 `<= 5 MiB` → `/usr/bin/openssl dgst -sha256 -r` 核验 `stagedHash` → `chown 0:0` + `chmod 0644` + `mv -f` → 可选 `killall -HUP mDNSResponder`（软警告）+ 非特权 `dscacheutil -flushcache`。
6. `defer` 无条件清理暂存文件。

## 3. UI 挂载（零既有 Harness 漂移）
- `SettingsWindowController` 新增可选 `hostsSettingsBuilder: (() -> AnyView)? = nil` 与 `.hosts`（`paneOwnsChrome`）。
- `ServiceMenuView` 在既有 `networkSnapshotStrip` 内新增可选 `hostsQuickSummary` / `onOpenHosts`（默认 `nil`，无第 4 Tab，无 `osascript`）。
- `AlfredCommandCoordinator` 原地扩展既有 `/hosts` 路由（可选 `hostsSummaryProvider` / `onOpenHostsManager`，不改 `init` 签名）。
- 仅 `hosts-shell-wiring-impl` 编辑 `project.pbxproj` 新增 `HostsManagerController.swift` 与 `HostsManagerViews.swift`。
