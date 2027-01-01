# SwitchHosts v5.0.4 vs MacDevPilot — 综合调研与安全架构方案

> **Phase 1 汇总产物**（基于 `/swarm` **Pattern 03 并行 + Pattern 09 蜂群**，1 轮交叉质疑收敛）  
> **对标仓库**：`SwitchHosts` v5.0.4（Apache-2.0，全程只读未改动）  
> **合规模板**：Clean-Room 设计；保留当前工作区未提交的 Pack B 改动不动。  
> **专题报告**：
> - Domain 1（数据模型 / 树结构 / 聚合 / 历史 / 回收站 / 导入导出）：[01-data-model-tree-history.md](01-data-model-tree-history.md)（`#105`、`#110`）
> - Domain 2（提权 / `/etc/hosts` 写入安全 / 守护进程 / `cmd_runner` / DNS 刷新）：[02-elevation-write-dns-security.md](02-elevation-write-dns-security.md)（`#106`、`#109`）
> - Domain 3（远程同步 / HTTP API / SSRF / Alfred 对齐）：[03-remote-sync-api-commands.md](03-remote-sync-api-commands.md)（`#104`、`#111`）
> - Domain 4（双栏编辑 UX / 语法高亮 / Diff / 托盘快捷切换 / 落点）：[04-ui-editor-tray-ergonomics.md](04-ui-editor-tray-ergonomics.md)（`#107`、`#112`）

---

## 1. 核心发现：SwitchHosts v5.0.4 值得借鉴 vs 必须修复/拒绝

### 最值得借鉴的 5 项设计亮点
1. **虚拟 `system` 节点 + `START/END` 托管区块标记 + 原始字节漂移检测**：保留系统基线、支持追加/覆盖两种模式、检测外部修改（含 BOM/行尾/编码变化）。
2. **扁平原子文件 + 单份 Undo Journal（零 SQLite）**：直接复用 MacDevPilot 既有 `CatalogPrivateDirectory`（`0700`/`0600`、`O_NOFOLLOW`、`st_nlink == 1`、`fstatat` 签名、CAS 原子替换）。
3. **草稿 → 显式应用（Draft-then-Apply）与持续状态条**：切换开关/编辑先落草稿，显式点击“应用”才触发提权写入，避免频繁弹出系统授权框。
4. **乐观开关回滚 + 结构化刷新失败提示**：失败时清晰回滚状态，展开失败详情时暂停自动关闭并提供诊断复制。
5. **非激活托盘面板手感与只读导入预览**：叶节点勾选 + 传递取消 Group 引用 + Snapshot CAS + 全新 UUID 重映射。

### 发现的 5 个 SwitchHosts 严重缺陷（必须在 MacDevPilot 中规避）
1. **提权路径高危漏洞（`02`）**：SwitchHosts 文档声称使用 `osascript` 回退，实际 `elevation.rs` 调用的是 macOS 10.7 已废弃的 `AEWP`，搭配可预测默认 `umask` 临时文件、跟随符号链接且非原子的 `/bin/cp` + 独立 `/bin/chmod`、缺失 macOS `dst == /etc/hosts` 校验、`static AuthorizationRef` 永不释放及 `libc::wait()` 子进程回收缺陷。
2. **特权 Helper 校验不闭环（`02`）**：`helper_client.rs:180` 存在客户端 fail-open pinning，且缺少 `beforeHash`、fd 级 `fchmod`/`fchown` 与 `/etc` 目录 `fsync`。
3. **危险的 `cmd_runner` 与明文 HTTP API（`02`、`03`）**：`cmd_runner` 通过 `/bin/sh -c` 执行任意命令（全环境变量、无输出上限、无 `pgid` 清理，甚至 `unchanged == true` 也执行）；HTTP API（`:50761` / `0.0.0.0`）零鉴权、零 CSRF、零 Host/CORS 校验且 `GET` 产生写副作用，存在 DNS rebinding 风险。
4. **缺失“应用前聚合 Diff”与“一键历史回滚 UI”（`01`、`04`）**：SwitchHosts v5.0.4 本身没有应用前 Unified Diff，也没有历史面板一键回滚按钮（`restore_system_hosts` 仅作内部失败补偿）。
5. **远程拉取与 DNS 误区（`02`、`03`）**：远程 `reqwest` 允许 `file://` 与 32 MiB 无 SSRF/重定向校验；`dns.rs` 实际上是 DoH 解析器，**全仓没有任何 `dscacheutil`/`mDNSResponder` 刷新调用**。

---

## 2. 四位专家 100% 收敛的核心架构决策

### A. 治理红线与 `/etc/hosts` 提权写入方案（`SECURITY.md:7` 例外 ADR）
- `docs/mac-devpilot/planning/SECURITY.md:7` 当前规定 **“不提权”**。落地 `/etc/hosts` 写入前**必须先记录一条极窄范围的 ADR 例外**：仅允许显式按钮触发的单次原子 `/etc/hosts` 替换与可选 `killall -HUP mDNSResponder`；**严禁 `sudoers`、严禁保存密码、严禁 `cmd_runner`、Wave 1 严禁常驻 LaunchDaemon**。
- **Wave 1 MVP（适配 ad-hoc/本地签名 `MacDevPilot`）**：
  1. 绝不直接从 `MenuBarExtra` 弹窗拉起 `osascript`（抢焦点会导致菜单瞬闭）；所有提权 Apply / Rollback 一律路由至 `SettingsWindowController` 的 `.hosts` 面板 + `ConfirmationArbiterStore` **Unified Diff 显式按钮确认**。
  2. 写入 `0700` 私有暂存目录中的 `0600` 文件（`O_CREAT | O_EXCL | O_NOFOLLOW`），计算 `stagedHash` 与 `beforeHash`（严格未截断读取，上限 `5 MiB`）。
  3. 仅调用常量 AppleScript（stdin + `on run argv` + `quoted form of (item i of argv as text)`，零用户内容插值）：
     - root 先将暂存内容经有界读取（`/usr/bin/dd if="$staged" bs=65536 count=81` 或 `head -c 5242881` 并核验 `<= 5 MiB`）写入同文件系统 `/etc/.macdevpilot-hosts.XXXXXX`（`mktemp`），**先校验 `SHA-256 == stagedHash`**（使用 `/usr/bin/openssl dgst -sha256 -r`，避免 Perl 依赖与 same-UID 替换 TOCTOU）；
     - 校验 `/etc/hosts` 非符号链接、无 `UF_IMMUTABLE`/`SF_IMMUTABLE` 且 **`SHA-256 == beforeHash`**（防外部漂移覆盖）；
     - 首次写入前保留不可变 `0400` `hosts-backups/original.hosts`（独立备份目录规则，不与 `0600` `CatalogPrivateDirectory` 冲突）及编码转换前 `.bin` 备份；
     - `chown 0:0` + `chmod 0644` + 原子 `mv -f` 替换；
     - 按需执行白名单 DNS 刷新（root 事务内软警告式 `/usr/bin/killall -HUP mDNSResponder` + 非特权 `/usr/bin/dscacheutil -flushcache`；注意对 `osascript` 返回的 `\r` 分隔输出做 `trim`）。
- **Wave 2（仅 Developer ID 签名发布版）**：评估收紧后的 `SMAppService.daemon` XPC Helper（双向 fail-closed pinning、`beforeHash`、fd 级 `fchmod`/`fchown`、`/etc` 目录 `fsync`）。

### B. 统一大小上限、存储与严格解码
- **统一上限**：单条 `.hosts` 方案 / 单次远程拉取 **`1 MiB`** ｜ 聚合与系统 `/etc/hosts` 读/写/快照 **`5 MiB`** ｜ 实时语法高亮 **`128 KiB`**（超过则降级视口/异步）｜ 导入导出备份 JSON **`16 MiB`**。
- **严格解码**：保持 `NetworkProxySnapshot.swift:262` 只读快查 API 不变，新增严格 `HostsBaselineReader`（拒绝 NUL、UTF-32 与非法 UTF-8，支持按 IPv4/IPv6 分桶检测重复域名冲突，不截断 256 KiB/200 行）。
- **存储布局**：复用 `CatalogPrivateDirectory`（`0700`/`0600`，`O_NOFOLLOW`，`st_nlink == 1`，零 SQLite），`hosts-backups/original.hosts` 单独按 `0400` 不可变规则管理；`history/index.json` + `.snapshot` 分片。

### C. UI 落点（零膨胀、严守 `ui-design-system.md`）
- **主工作区**：`SettingsWindowController` 新增 `.hosts` 侧栏页（`paneOwnsChrome` 模式），默认双栏（方案树 + 编辑器，右侧检查器可折叠），复用 `DevPilotAppearance` 4 套主题与 `ClipboardCodeSyntaxPalette`（≥ 5.73:1 对比度）。
- **菜单栏快捷入口**：复用 `ServiceMenuView` 现有 `networkSnapshotStrip` 展开区提供方案状态与一键跳转（**不加第 4 个 `MenuTab`，不加第 2 个菜单栏图标，拒绝 `show_title_on_tray` 保护刘海屏**）。
- **命令工作台**：**原地扩展**既有 `AlfredCommandCoordinator.swift:1476-1481,1760-1776` 的 `/hosts` 只读路由（不新建重复 `PanelMode`）。

### D. 远程订阅与 SSRF 策略（Wave 2）
- 默认 **Public HTTPS-only**（复用 `PetMarketController` 临时 `URLSession`、逐跳重定向校验与非代理公网 IP 检查）。
- 企业内网场景提供**两个独立显式 opt-in 开关**：`allowPrivateNetwork`（保持 HTTPS）与 `allowInsecureHTTP`；永久禁止 `169.254.0.0/16`、`0.0.0.0/8`、`file://` 与 HTTPS→HTTP 降级；**若开启内网且系统代理激活，绝不自动应用，强制走 Unified Diff 人工确认**。备份导入时强制重置所有信任开关且 `isEnabled = false`。

---

## 3. 分期路线图与 Trellis 子任务建议

### Wave 1 MVP（本地优先、安全闭环、补齐 SwitchHosts 两大 UX 短板）
- **T0 (`hosts-adr-elevation-spec`)**：在 `docs/mac-devpilot/planning/SECURITY.md` 新增极窄范围 `/etc/hosts` 提权例外 ADR 与 `.trellis/spec/mac-devpilot/native/hosts-manager.md` 规范。
- **T1 (`hosts-core-store`)**：`DevPilotCore` 数据模型（树结构 day-1 支持 `local`/`folder`/`group`/`remote` schema 免迁移）、`HostsPrivateDirectory`（`0700`/`0600` + Undo Journal）、`HostsBaselineReader`（≤5 MiB 严格 UTF-8 + IPv4/v6 冲突诊断）、`MACDEVPILOT_HOSTS_START/END` 聚合引擎（追加/覆盖/BOM 剥离/幂等）与 `original.hosts`（`0400`）管理。
- **T2 (`hosts-elevated-writer`)**：`HostsPrivilegedWriter` actor（`0600` `O_EXCL|O_NOFOLLOW` 暂存、常量 `osascript` `on run argv`、有界拷贝 + `openssl` SHA-256 + `beforeHash` + 原子 `mv -f` + `original.hosts` 回滚 + 白名单 DNS 刷新开关）及非 root 隔离负向安全单测。
- **T3 (`hosts-ui-workspace`)**：`.hosts` `paneOwnsChrome` 界面（`local` + 单层 `folder` + 虚拟 `system`、草稿/应用状态条、`HostsSyntaxHighlighter` + 无效行诊断、`⌘/`/`⌘S`/`⌘F`、**应用前 Unified Diff + `ConfirmationArbiterStore`** 与一键回滚原始基线）+ `ServiceMenuView` `networkSnapshotStrip` 快捷区 + 既有 `/hosts` 只读增强。

### Wave 2 Advanced（按需演进）
- **T4 (`hosts-group-trash-history`)**：`group` 组合节点与回收站（含 Group 悬空引用告警）、拖拽排序、完整多版本 History 时间轴浏览与 Diff-to-Draft 回滚、跨方案字面量搜索/替换、JSON 导入导出预览（叶节点选择/CAS/UUID 重映射）。
- **T5 (`hosts-remote-sync`)**：`HostsRemoteFetcher`（HTTPS-only 默认 + `ETag`/`304` + 内容校验 + 过期缓存回退 + opt-in 内网/HTTP/64 KiB 私有 CA + 单 `nextDue` 定时器）与失败通知条。
- **T6 (`hosts-helper-mcp`)**：仅限 Developer ID 构建的加固版 `SMAppService.daemon` XPC Helper + 可选默认关闭的只读 `hosts_*` UDS MCP 工具。

### 明确拒绝（Reject）
`AEWP` 提权、可预测临时目录 `/bin/cp`、`SMJobBless`、`cmd_after_hosts_apply`（`/bin/sh -c`）、明文 TCP HTTP API（`:50761`/`0.0.0.0`）、`file://` 远程源、外部 `curl`/JXA Alfred 脚本、`show_title_on_tray`、60s 空闲轮询、DoH 批量解析器、遥测、WebView 编辑器、SQLite、外部自定义 `data_dir.json`、与主 App 耦合的自动更新。
