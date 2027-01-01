# SwitchHosts v5 对标调研 — Domain 1：数据模型、树结构、聚合、历史、回收站与导入导出

> **基线说明**：
> - 对标仓库（只读）：`SwitchHosts` v5.0.4（Apache-2.0，`package.json:4,7`、`src-tauri/Cargo.toml:3`）
> - 目标仓库（只读研究）：`oh-my-tools-oss` / `apps/mac-devpilot`
> - 本文遵循 clean-room 原则：仅提炼行为契约、边界条件、并发/持久化教训与设计方案，不复制或改写对标仓库源码。
> - 证据标签约定：`[实测基线]` 表示本次直接阅读源码验证的事实；`[推导估算]` 表示工作量、风险等级或架构推演。

---

## 1. Executive Summary（Top-5 数据模型与正确性洞察）

1. **虚拟系统节点 + 双标记段 Append + 原始字节级漂移检测**：SwitchHosts v5 始终把系统 hosts 建模为**不落盘**的虚拟只读节点（`id = "0"`, `is_sys = true`），并在写入时通过独立行标记（`# --- SWITCHHOSTS_CONTENT_START ---` / `END`）切分 `head` / managed / `tail`；即使聚合结果为空，只要存在 `tail` 也保留空锚点，避免下次写入越过 `tail` 破坏 hosts 的 first-match-wins 语义 `[实测基线]`。漂移检测直接比对**磁盘原始字节**而非解码后的字符串，因此能捕获仅修改编码（UTF-16/BOM）或换行符（LF/CRLF）的外部变更 `[实测基线]`。
2. **文件存储 + 显式 Undo Journal 事务，而非 SQLite**：SwitchHosts v5 将树清单（`manifest.json`）、回收站（`trashcan.json`）、UI 折叠状态（`internal/state.json`）、应用历史（`internal/histories/system-hosts.json`）与单条正文（`entries/<id>.hosts`）拆分为独立原子文件，跨文件变更用 `internal/storage-transaction.json` 做写入前全量备份与启动幂等回滚 `[实测基线]`。MacDevPilot 已有非 SQLite 的 `CatalogPrivateDirectory`（`0700`/`0600`、`O_NOFOLLOW`、`st_nlink == 1`、`fstatat` 签名与 CAS `replace`），**无需为 Hosts 引入 SQLite**，可零 schema 迁移成本实现更强权限安全边界 `[实测基线]` / `[推导估算]`。
3. **两处真实语义缺陷值得我们在 clean-room 设计中提前修复**：
   - **回收站与 Group 引用脱节**：`move_ids_to_trashcan` 只从树中摘除节点并压入回收站，不提示或清理引用它的 Group；`aggregate.rs` 会静默跳过缺失 ID，而导入校验（`import_export/preview.rs`）却严格拒绝悬挂引用 `[实测基线]`。
   - **History 有快照但无一键回滚**：SwitchHosts v5 的历史抽屉（`History.tsx`）仅支持预览、删除单条、清空和缩减保留数确认，**并不提供 UI 一键回滚**；`restore_system_hosts` 仅是内部应用失败补偿命令 `[实测基线]`。MacDevPilot 应在 Wave 2 补齐带预览 Diff 与 CAS 校验的回滚动作 `[推导估算]`。
4. **“读/写规范化边界”必须严格区分源正文与系统文件**：SwitchHosts v5 在 `entries/*.hosts` 读写边界统一折叠 CRLF/CR → LF，但在聚合应用阶段才剥离每段开头的 BOM（不悄悄修改用户编辑器里正打开的文件），且在编码转换前强制写 `.bin` 原始字节备份、失败则中止写入 `[实测基线]`。这彻底消除了搜索偏移错位、重复写入弹窗和不可逆编码损坏 `[推导估算]`。
5. **导入预览的 CAS 会话与依赖级联模型极具参考价值**：导入流程采用“解析入内存 → 快照比对重复标题/内容 → 叶子节点选择状态机（取消叶子时传递性取消依赖它的 Group）→ `Snapshot` 相等性校验防止并发覆盖 → 全新 ID 重映射 → 保护回收站仍引用的旧文件 → Undo Journal 提交”的闭环 `[实测基线]`。同时，`MAX_IMPORT_DEPTH = 60` 与记忆化子图高度校验可防恶意深度链栈溢出 `[实测基线]`。

---

## 2. 结构化 Parity 对照表

> 分类定义：`Wave 1 MVP`（首期必做核心闭环）｜`Wave 2 Advanced`（高价值进阶能力）｜`Reject`（明确拒绝或不适合 MacDevPilot）。  
> 工作量估算（`[推导估算]`）：`S` ≤ 0.5 天｜`M` 1–2 天｜`L` 3+ 天。

| 能力域 | 能力项 | SwitchHosts v5 基线 (`file:line`) | MacDevPilot 现状 (`file:line`) | 分类 | 工作量 `[推导估算]` | 决策依据与 clean-room 要点 |
|---|---|---|---|---|---|---|
| **Profile 类型** | 系统 hosts 虚拟只读节点 | `src/renderer/components/List/index.tsx:43-46,193-196`; `src-tauri/src/hosts_apply/aggregate.rs:47-49`; `src-tauri/src/commands.rs:480-487` | `NetworkProxySnapshot.swift:114-135,237-244`（仅只读快照 `HostsFileSnapshot`，最多 256 KiB / 200 条） | `Wave 1 MVP` | `S` | `[实测基线]` 系统节点不写入 manifest、不可拖拽/编辑/删除；`aggregate` 与导入导出恒跳过 `is_sys` / `id == "0"`。MacDevPilot 可直接复用现有只读 `/etc/hosts` 视图作为虚拟置顶节点。 |
| **Profile 类型** | Local 本地配置节点 | `src/common/data.d.ts:3,15-19`; `src-tauri/src/storage/entries.rs:1-73`; `src-tauri/src/storage/tree_format.rs:152-160` | 无持久化 Profile 概念 | `Wave 1 MVP` | `M` | `[实测基线]` 元数据与正文分离（树清单仅存 `contentFile` 引用，正文按 `<uuid>.hosts` 存独立文件），重命名/移动不改文件名。 |
| **Profile 类型** | Remote（URL 订阅）节点 | `src/common/data.d.ts:21-31`; `src-tauri/src/storage/tree_format.rs:76-85,162-191` | 无 | `Wave 2 Advanced` | `M` | `[实测基线]` 支持 `url`/`refresh_interval`/`last_attempt`/`last_refresh`；**注意拒绝** `ignore_certificate_errors` 默认开启，`custom_ca_pem` 须显式 opt-in。 |
| **Profile 类型** | Remote（批量 DoH 域名解析） | `src/common/data.d.ts:6-13,22,26-28`; `src/common/hostsFn.ts:226-267`; `src-tauri/src/import_export.rs:85-145` | 无 | `Reject` | `L` | `[推导估算]` DoH 批量解析引入外部网络、私有端点泄漏风险（SwitchHosts 甚至需专测防泄漏 `import_export.rs:85-145`），超出 MacDevPilot 本地 hosts 管理 MVP 边界。若未来确有需求，单独立项。 |
| **Profile 类型** | Group 组合节点（`include` 引用列表） | `src/common/data.d.ts:33-34`; `src-tauri/src/hosts_apply/aggregate.rs:51-59,245-261` | 无 | `Wave 2 Advanced` | `M` | `[实测基线]` Group 引用目标的**自身开关状态不影响**已启用 Group 的内容，按 `include` 顺序展平并打破环引用、去重叶子 ID。需在 UI 上显式标明成员来源，并在删除成员时警告悬挂引用。 |
| **Profile 类型** | Folder 文件夹节点（层级容器 + 折叠态分离） | `src/common/data.d.ts:36-40`; `src-tauri/src/storage/state.rs:24-45`; `src-tauri/src/storage/manifest.rs:86-118` | 无 | `Wave 1 MVP` | `M` | `[实测基线]` `is_collapsed` 独立存机器本地状态文件而非数据清单，避免多机同步 UI 状态抖动。 |
| **切换语义** | 文件夹单选 vs 多选（`folder_mode`: 0/1/2）与全局默认继承 | `src/common/data.d.ts:4`; `src/common/hostsFn.ts:71-125`; `src-tauri/src/storage/manifest.rs:274-399` | 无 | `Wave 1 MVP` | `S` | `[实测基线]` `0`/缺省 = 继承全局 `choiceMode`；`1` = 互斥单选；`2` = 自由多选。关闭操作从不强制开启其他节点。 |
| **切换语义** | 多选文件夹联动全选（`multi_chose_folder_switch_all`） | `src/common/hostsFn.ts:86-89,127-175`; `src-tauri/src/storage/manifest.rs:288-354` | 无 | `Wave 2 Advanced` | `S` | `[实测基线]` 单选文件夹永不级联全开子节点；多选模式下关一个子节点会关父节点，全开子节点才开父节点。UI 易引起误解，Wave 2 作为可选开关。 |
| **聚合与写入** | Marker 段格式与 `head`/managed/`tail` 切片（Append 模式） | `src-tauri/src/hosts_apply/write.rs:35-36,402-490` | 无写入能力 | `Wave 1 MVP` | `M` | `[实测基线]` 仅整行 trim 后完全匹配 marker 才算边界（行内注释引用不算）；内文含 marker 行自动剔除防止提前闭合；聚合为空但有 `tail` 时保留空锚点；`head`/`tail` 边界空白归一化保证幂等字节相等。 |
| **聚合与写入** | 聚合顺序与跨节点去重 | `src-tauri/src/hosts_apply/aggregate.rs:23-105` | 无 | `Wave 1 MVP` | `S` | `[实测基线]` 按树遍历顺序 + 启用 Group 的 `include` 顺序收集唯一叶子 ID，以 `\n\n` 连接；重复开启或被 Group 多次引用的源只输出一次。 |
| **文本规范化** | LF 统一、BOM 剥离、严格编码解码、NUL 拒绝 | `src/common/newlines.ts:5-25`; `src-tauri/src/storage/entries.rs:25-27,57-73`; `src-tauri/src/hosts_text.rs:8-79` | `NetworkProxySnapshot.swift:262`（有损 UTF-8 解码 `String(decoding:as:)`，会静默替换非法字节！） | `Wave 1 MVP` | `S` | `[实测基线]` macOS 上 `/etc/hosts` 仅允许严格 UTF-8（可选 BOM）与 UTF-16（含 BOM 检查），拒绝 UTF-32、NUL 与无效字节序列（**绝不做有损替换**）；Windows ANSI code page 回退 (`hosts_text.rs:55-63`) 可 `Reject`。 |
| **文本规范化** | 编码转换前 `.bin` 原始字节备份 | `src-tauri/src/hosts_apply/write.rs:133-138,256-297` | 无 | `Wave 1 MVP` | `S` | `[实测基线]` 即使关闭历史记录，只要解码文本与磁盘原始字节不同（如 UTF-16 → UTF-8 或 CRLF → LF），写入前必须原子落盘原始 `.bin` 备份并 `fsync`；备份失败则中止写入。 |
| **基线与漂移** | 字节级 no-op 短路与外部修改漂移检测 | `src-tauri/src/hosts_apply/write.rs:124-131,203-223`; `src-tauri/src/hosts_apply/write_encoding_tests.rs:163-195` | `ConfigRepositoryStorage.swift:59-88`（已有 `fstatat` `FileStatSignature` 无打开读取模式可复用！） | `Wave 1 MVP` | `S` | `[实测基线]` 写入前若目标字节与预期逐字节一致则短路（避免无意义提权弹窗与历史刷屏）；外部仅改编码/BOM/换行同样视为已漂移。 |
| **基线与漂移** | Apply 状态机 / `generation` 令牌 / 失败补偿 `restore` | `src-tauri/src/hosts_apply/recovery.rs:10-247`; `src-tauri/src/commands.rs:1095-1120`; `src-tauri/src/hosts_apply/write.rs:164-200` | 无 | `Wave 1 MVP` | `M` | `[实测基线]` 单调递增 `generation` 防止旧窗口/慢任务在内容相同时误清较新状态；恢复时校验磁盘当前字节仍等于 `expected`（CAS），防止覆盖外部并发编辑。 |
| **基线与漂移** | 后台内容同步意图持久化（`pending-content-sync.json`） | `src-tauri/src/hosts_apply/content_sync.rs:64-121,155-182,277-390` | 无 | `Wave 2 Advanced` | `M` | `[实测基线]` 批量查找替换或后台刷新时，先落盘待同步 ID 集合再改源文件；崩溃重启后自动续传；记录损坏时隔离重命名而不是丢弃意图。Wave 1 仅本地手动编辑+显式 Apply，可暂缓。 |
| **历史记录** | Apply 历史快照（prev + next 去重记录 + 损坏 fail-closed） | `src-tauri/src/hosts_apply/history.rs:34-110`; `src-tauri/src/commands.rs:1391-1425` | 无 | `Wave 1 MVP` | `S` | `[实测基线]` 每次实际修改记录 `previous` 与 `next`，与尾条内容相同则跳过；**解析失败时拒绝覆盖**（不像 `config.json` 那样回退内存默认）。 |
| **历史记录** | 保留上限缩减预览与二次确认 | `src-tauri/src/hosts_apply/history.rs:112-174`; `src/renderer/components/History.tsx:210-235` | 无 | `Wave 1 MVP` | `S` | `[实测基线]` `update_limit` 先返回 `delete_count`/`previous_limit`，确认时在同锁内复核计数未变，避免误删新产生的历史。 |
| **历史记录** | 历史快照 UI 一键回滚（含 Diff 预览） | SwitchHosts v5 **缺失**（`src/renderer/components/History.tsx:251-452` 仅预览/删除/清空/改上限） | 无 | `Wave 2 Advanced` | `M` | `[实测基线]` 对标基线缺口！MacDevPilot 可提供“对比当前 `/etc/hosts` 并以 CAS 方式回滚”动作，回滚前仍生成新历史条目。 |
| **回收站** | 软删除保留 `parent_id`、原位还原、彻底删除/清空 | `src-tauri/src/storage/trashcan.rs:21-97`; `src-tauri/src/commands.rs:642-777` | 无 | `Wave 1 MVP` | `M` | `[实测基线]` 还原时若原 `parent_id` 文件夹已不存在则降级回顶层；彻底删除/清空通过 Undo Journal 联动删除 `entries/<id>.hosts`。**改进点**：删除时显式提示/标记引用该节点的 Group，防止悬挂引用。 |
| **导入导出** | JSON 备份导出（含 `format`/`schemaVersion` 信封、跳过敏感与系统节点） | `src-tauri/src/import_export.rs:18-62,85-145` | `ClipboardBackup.swift` 已有 `0700`/`0600` 安全导出惯例（可借鉴） | `Wave 2 Advanced` | `S` | `[实测基线]` 导出的备份标记 `format` + `schemaVersion` + `exportedAt`，并确保不写入自定义 DoH token/私有端点错误细节。 |
| **导入导出** | 交互式导入预览、选择树、Group 依赖联动、CAS 提交、ID 重映射 | `src/common/import.ts:3-105`; `src-tauri/src/import_export/preview.rs:48,70-182,401-458,526-662,718-750` | 无 | `Wave 2 Advanced` | `L` | `[实测基线]` 预览时基于叶子集合管理勾选态、排除依赖自动级联取消 Group；提交前比对 `Snapshot` 防止并发漂移；Replace 模式保护回收站仍持有的 entry 文件；深度上限 `MAX_IMPORT_DEPTH = 60` + 节点上限 `10_000`。 |
| **导入导出** | 兼容 SwitchHosts v3/v4 遗留备份导入 | `src-tauri/src/import_export/preview.rs:101-161,328-383` | 无 | `Wave 2 Advanced` | `S` | `[推导估算]` 仅在用户明确需要从老版本 SwitchHosts 迁移时增加纯只读解析器（`v3`: `refresh_interval` 小时→秒；`v4`: 稀疏空记录补空字符串）；`v5` 优先支持。 |
| **跨文件搜索** | 跨 Profile 搜索（字面量/正则、忽略大小写、行列与高亮片段） | `src/common/types.d.ts:28-46`; `src-tauri/src/find.rs:86-257` | 无 | `Wave 2 Advanced` | `M` | `[实测基线]` 仅搜索 `local`/`remote`，跳过 `folder`/`group`；预计算行索引避免高命中 O(N²)。Swift 原生需注意 `String.Index` / UTF-16 `NSRange` 对齐 `NSTextView`。 |
| **跨文件搜索** | 跨 Profile 批量查找替换 + 搜索历史（上限 20） | `src-tauri/src/find.rs:354-466,543-623` | 无 | `Wave 2 Advanced` | `M` | `[实测基线]` 仅允许替换 `local`（远端只读）；替换采用**字面量替换**不展开 `$1`；先全量读入计算再写盘，避免中途读错留下半成品。**注意**：SwitchHosts `find.rs:612` 对损坏搜索历史静默清空，MacDevPilot 应改为保留原文件并提示或仅对非关键历史明确降级。 |
| **诊断** | 重复/冲突域名诊断与可选去重 | `src/common/normalize.ts:22-82`; `src-tauri/src/hosts_apply/aggregate.rs:158-226` | `NetworkProxySnapshot.swift:269-302,336-352`（已实现基础 `duplicateHostnames`，但**未区分 IPv4/IPv6**，且截断于 256 KiB / 200 条） | `Wave 1 MVP` | `S` | `[实测基线]` SwitchHosts 正确区分 IPv4 与 IPv6 命名空间（同域名同时指向 v4 和 v6 不算重复），去重时将重复项改写为 `# invalid hosts (repeated): ...`。MacDevPilot 应先**只读诊断**（区分同族重复 vs 跨 Profile 冲突 vs 不同 IP 覆盖），Wave 2 再提供显式“一键注释去重”。 |
| **多端/外部目录** | 自定义数据目录指针（`data_dir.json`）与恢复弹窗 | `src-tauri/src/storage/paths.rs:133-209`; `src-tauri/src/storage/data_dir_pointer.rs:1-150` | 固定 Application Support 私有目录（`ClipboardDiskStorage` / `ConfigRepositoryStorage` 约定） | `Reject` | `L` | `[推导估算]` MacDevPilot 是单一原生菜单栏工具箱，用户自定义外部目录会破坏 `0700`/`0600` 私有目录与 iCloud/symlink 安全边界；应改用导入/导出备份满足迁移需求。 |
| **杂项** | `config.json` 未知字段静默忽略 / HTTP API 端口容错 | `src-tauri/src/storage/config.rs:84-96,148-193` | `ClipboardPreferences.swift:161-200`（严格 fail-closed，`needsReset: true` 不覆写损坏文件） | `Reject` | — | `[实测基线]` 遵从 MacDevPilot 既有契约：配置文件损坏时进入 recovery 并保留原文件，不默默混用内存默认值覆写用户配置。 |
| **杂项** | `extras` 任意 JSON 字段透传 | `src-tauri/src/storage/tree_format.rs:226-237,358-365` | 强类型 `Codable` + `schemaVersion` | `Reject` | — | `[推导估算]` Swift 强类型模型不应保留无边界 `[String: Any]`；仅在导入 SwitchHosts v5 JSON 时识别已建模字段并在预览中报告被忽略的未知字段。 |

---

## 3. 核心专题深度分析

### 3.1 Profile 分类与树模型不变量
- **五种节点语义** `[实测基线]`：
  - `system`（虚拟只读，`id = "0"`, `is_sys = true`）：仅在 UI 注入，永远不出现在 `manifest.json`、备份导出或 `entries/` 目录中；在草稿校验和聚合遍历里被显式跳过（`commands.rs:480-487`、`aggregate.rs:47-49`）。
  - `local`：拥有独立文件 `entries/<id>.hosts`，可编辑、可搜索替换。
  - `remote`：Wave 2 预留；`source = "url"` 时拉取并写入只读缓存文件（查找替换跳过远端 `find.rs:372,418`）。
  - `group`：无自身正文文件，通过 `include: [UUID]` 引用其他 `local`/`remote`/`group` 节点。
  - `folder`：无自身正文文件，承载 `children` 与 `folderMode`（`0` 继承 / `1` 单选 / `2` 多选）；折叠状态分离至机器本地 `state.json`。
- **关键 ID 安全校验** `[实测基线]`：SwitchHosts `entries.rs:38-50` 禁止空串、`/`、`\`、`\0`、`..`。MacDevPilot 可进一步收紧为**严格 `UUID` 小写标准格式**（`id == uuid.uuidString.lowercased()`），彻底杜绝路径穿越与大小写不敏感文件系统（macOS APFS）碰撞。

### 3.2 `folder_mode` 与聚合顺序
- **切换状态机** `[实测基线]`：
  - `folderMode == 0`（或缺失）回退全局 `defaultChoiceMode`（SwitchHosts 默认 `2` 多选，`config.rs:110`）。
  - 当开启（`on = true`）某节点时，若所属作用域（顶层或父文件夹）解析为 `1`（单选），则同级其他节点强制置 `false`；关闭操作从不反向开启任何节点（`manifest.rs:342-345`）。
  - 仅在 `multiChoseFolderSwitchAll == true` 时，多选文件夹开关级联子节点，且父节点按“全开则开、任一关则关”向上收敛；**单选文件夹绝不级联全开**（`manifest.rs:297-299,319-321`）。
- **聚合遍历与去重** `[实测基线]`：
  - 遍历所有 `on == true` 的节点，遇 `group` 递归展开其 `include` 列表（忽略被引用节点自身的 `on` 标志），遇 `local`/`remote` 且未访问过则追加到结果序列。
  - 用 `visited` 集合同时完成**去重**与**环中断**（`aggregate.rs:41-59`）。
  - 源文本之间以 `\n\n` 连接；可选去重在聚合后执行。

### 3.3 Append Marker 格式与系统基线保护
- **Marker 设计** `[实测基线]`：SwitchHosts 使用独立行 `# --- SWITCHHOSTS_CONTENT_START ---` 与 `# --- SWITCHHOSTS_CONTENT_END ---`（`write.rs:35-36`）。
  -  clean-room MacDevPilot **建议采用自有命名空间 marker**：
    `# --- MACDEVPILOT_HOSTS_START ---` / `# --- MACDEVPILOT_HOSTS_END ---`
    若检测到旧的 SwitchHosts marker，可在 UI 中提示用户选择“仅追加在尾部”或“接管（仅一次性迁移）”，避免两个工具互相覆盖彼此托管段 `[推导估算]`。
- **边界规则** `[实测基线]`：
  1. 仅当整行 `trim` 后**完全等于** marker 时才视为边界，行内注释中的引用不影响切片。
  2. `END` 仅在 `START` 之后搜索；有 `START` 无 `END` 时向后吞并至 EOF（兼容旧格式）。
  3. 写入前从新聚合内容中过滤掉任何等于 marker 的行，防自我注入破坏下次解析。
  4. 若聚合结果为空但 `tail` 非空，**保留空 `START\n\nEND` 锚点**，防止后续启用时新段落跑到 `tail` 之后导致 DNS 优先级倒置。
  5. 拼装时规范化 `head` 尾空白、`tail` 首尾空白并以 `\n\n` 连接 + 末尾单 `\n`，确保重复 Apply 严格**逐字节幂等**。

### 3.4 换行符、BOM 与严格编码边界
- **内部存储与展示** `[实测基线]`：全部托管条目文件在读写边界统一为 UTF-8 + LF（`entries.rs:25-27,57-73`）。
- **BOM 处理细节** `[实测基线]`：仅在**聚合输出**阶段剥离每行前导空白与连续 `\u{feff}` 中的 BOM（保留缩进与注释内字符，`hosts_text.rs:8-18`），**不静默改写编辑器里打开的源文件**，以免字符偏移突变。
- **系统 `/etc/hosts` 读取改进** `[实测基线]`：
  - MacDevPilot 现有 `NetworkProxySnapshot.swift:262` 使用 `String(decoding: cappedData, as: UTF8.self)`，会对非法 UTF-8 字节静默填充 `U+FFFD`。作为只读诊断可接受，但**作为写入基线极其危险**——写回时会永久损坏非 UTF-8 注释。
  - 新 Hosts 引擎必须严格解码（UTF-8 无替换，或带 BOM 的 UTF-16 LE/BE；拒绝 UTF-32 与任何 `\0` 字节），并在原始字节与解码结果 UTF-8 字节不一致时强制先创建 `.bin` 原始备份并 `fsync`。

### 3.5 漂移检测、History 与回滚契约
- **两层漂移检测** `[推导估算]`：
  - **快速层**：复用 `CatalogPrivateDirectory.FileStatSignature`（`ConfigRepositoryStorage.swift:59-88`），通过 `fstatat` 零打开检测 `(st_dev, st_ino, st_size, mtime, ctime)` 变化（适合 UI 焦点切换或低频轮询）。
  - **精确层**：写入/恢复/Apply 前，在受保护锁内读取 `/etc/hosts` 原始字节做逐字节/SHA-256 比对（`write.rs:215-223`），绝不只比较解码文本。
- **History 记录策略** `[实测基线]`：
  - 仅在 `previousBytes != nextBytes` 时写入；若 `previous` 与上一条历史内容相同则去重只追加 `next`（`history.rs:92-96`）。
  - **损坏保护**：历史 JSON 解析失败时**硬报错拒绝写入**，防止下一次 Apply 覆盖掉用户已有历史（`history.rs:50-52`）。
  - **缩减确认**：修改 `historyLimit`（默认 `50`，`0` 表示不限制但 MacDevPilot 建议设硬上限如 `500` 防磁盘膨胀 `[推导估算]`）若会导致删除条目，先返回待删数量，二次确认时在锁内重新校验 `previousLimit` 与 `deleteCount` 未变。
  - **补齐回滚**：SwitchHosts v5 缺 UI 回滚；MacDevPilot Wave 2 应提供“对比 Diff → 二次确认 → CAS 校验当前 `/etc/hosts` → 写入并新增一条回滚历史记录”。

### 3.6 回收站与引用完整性
- **SwitchHosts 做法** `[实测基线]`：
  - `trashcan.json` 每条保存 `{ data, add_time_ms, parent_id }`；节点移入回收站时不删 `entries/<id>.hosts`，因此还原是 O(1) 纯元数据操作。
  - 还原时原 `parent_id` 若已被删或不是文件夹，则回退挂载到顶层。
  - 彻底删除 / 清空时通过 Undo Journal 联动删除对应 `entries/<id>.hosts`（包括被删除文件夹子树下的所有叶子 ID）。
- **必须修复的边界** `[推导估算]`：
  - 软删除节点（或整个文件夹）时，若存在**未删除的 Group** 引用其中节点，应在 UI 弹窗明确列出受影响的 Group，并提供选项：① 保留引用（在 Group 中显示“已移入回收站”标记，聚合时跳过）或 ② 同步从 Group `include` 中移除。
  - 执行 Import Replace 时，必须像 SwitchHosts `preview.rs:718-723` 一样保护回收站节点仍引用的 `entries/<id>.hosts`，防止误删导致回收站还原出空文件。

### 3.7 导入导出预览、搜索与重复诊断
- **导入导出**：
  - 导出统一包含 `format`、`schemaVersion`、`exportedAt`、`tree`、`entries`（内联）、`trashcan`（可选导出开关，默认不带历史以免体积过大 `[推导估算]`）。
  - 交互导入全程持有内存 draft 与导入前 `Snapshot`（或 SHA-256 摘要）；**仅选中节点为叶子集合**，半选父文件夹仅用于 UI indeterminate 显示；取消某节点时传递性取消所有依赖它的 Group（`import.ts:53-73`）。
  - Commit 时重映射全部节点 ID（及 `include` 引用）为全新 UUID，全部节点强制 `on = false`（防止导入即触发意外系统修改！），冲突标题自动加 ` (2)`、` (3)`。
- **跨 Profile 搜索 (`find`)**：
  - 默认字面量搜索（转义正则元字符），可选正则（须防 ReDoS / 超时或限制长度）与忽略大小写；仅搜索 `local` / `remote`；批量替换仅限 `local` 且采用字面量替换（不解释 `$1`）。
  - 偏移统一转换并对齐 Swift `String` ↔ `NSRange` (UTF-16)，杜绝中文/Emoji 跳行错位。
- **重复/冲突域名诊断**：
  - 复用 `NetworkProxyInspector.parseHosts` 结构并增强：
    1. **按地址族分桶**：`(hostname.lowercased(), ipFamily)`（IPv4 vs IPv6 独立命名空间，修复现有 `NetworkProxySnapshot.swift:289` 把 v4+v6 误报为重复的问题！）。
    2. **区分三类告警**：同 Profile 内同族重复、跨已启用 Profile 冲突（标注胜出者 — first-match-wins！）、以及被系统基础段（`head`）遮蔽的托管条目。
    3. **Wave 1 仅诊断展示，Wave 2 提供显式“一键注释重复项”预览**（不自动静默修改用户输入）。

---

## 4. Clean-Room Swift 6 数据模型与 `0700`/`0600` 私有存储设计

### 4.1 为什么不引入 SQLite？（零 SQLite Churn 结论）
`[实测基线]` & `[推导估算]`：
- MacDevPilot 中使用 SQLite 的 `ClipboardDiskStorage.swift`（1402 行）是为**上万条图文 BLOB 去重、分页索引、MB 级磁盘上限与 WAL/journal 恢复**设计的。
- Hosts 管理属于典型**低频写、小数据量**场景：通常 5–50 个 Profile、单文件几 KiB 到数十 KiB、历史 ≤ 50–500 条（总计通常 < 5 MiB `[推导估算]`）。
- MacDevPilot **已经拥有**非 SQLite 的私有目录原语 `CatalogPrivateDirectory`（`ConfigRepositoryStorage.swift:6-193`），完整具备：
  - 目录 `0o700`、文件 `0o600`、`st_uid == getuid()`、`st_nlink == 1` 强制校验
  - `O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK` 打开与 `lstat`/`fstat` 身份复核
  - `FileStatSignature`（`fstatat` 无打开快速漂移检测）
  - 基于 `linkat`/`renameat` + `fsync(fd)` + `fsync(dirfd)` + 读回校验的 CAS `replace(..., expected:)`
- **建议**：在 `DevPilotCore` 中抽出或复用同类 `HostsPrivateDirectory`（可评估将 `CatalogPrivateDirectory` 泛化为共享原语），采用**独立目录 + 版本化 JSON + `.hosts` 文本文件 + 单文件 Undo Journal**，**零 SQLite 引入、零迁移 churn**。

### 4.2 目录布局（`~/Library/Application Support/MacDevPilot/hosts/`）
全部目录权限 `0o700`，全部文件权限 `0o600`，且启动时持有 `.lock`（`flock(LOCK_EX | LOCK_NB)`，借鉴 `ClipboardDiskStorage.swift:956-967`）：

```text
hosts/                              (0700)
├── .lock                           (0600, flock EX|NB)
├── manifest.json                   (0600, format="devpilot-hosts-manifest", schemaVersion=1)
├── state.json                      (0600, 机器本地 UI 状态：折叠 ID、上次选中、窗口态)
├── trashcan.json                   (0600, 软删除记录列表)
├── preferences.json                (0600, writeMode, defaultChoiceMode, historyEnabled/Limit 等)
├── entries/                        (0700)
│   └── <uuid-lowercase>.hosts      (0600, 严格 UTF-8 + LF, 单文件 ≤ 1 MiB)
├── history/                        (0700)
│   ├── index.json                  (0600, 轻量元数据索引，不含正文，秒开列表)
│   └── <id>.snapshot               (0600, 单条历史快照正文，避免单大 JSON 反复全量重写)
├── backups/                        (0700, 编码转换前或首次接管 /etc/hosts 的原始 .bin 快照)
│   └── baseline-<stamp>-<seq>.bin  (0600, 原样字节)
└── internal/                       (0700)
    └── transaction.json            (0600, 写入前 Undo Journal；删除该文件即为提交点)
```

> **相比 SwitchHosts 的 2 项架构升级** `[推导估算]`：
> 1. **历史正文分片**（`history/index.json` + `<id>.snapshot`）：SwitchHosts 把 50–500 条完整正文塞进同一个 `system-hosts.json`（`history.rs:1-14`），每次 Apply 都全量 `pretty` 序列化与 Undo 备份；分片后列表加载只读数 KiB 索引，Undo 日志体积降 1–2 个数量级。
> 2. **严格的权限与链接防护**：SwitchHosts `atomic.rs` 未显式设置 `0o600` 也未做 `O_NOFOLLOW` / `st_nlink == 1` 校验；本方案原生复用 MacDevPilot `0700`/`0600` fail-closed 标准。

### 4.3 Swift 6 `Sendable` + `Codable` 核心 Schema（clean-room 草案）

```swift
import Foundation

public enum HostsProfileKind: String, Codable, Sendable {
  case local
  case remote   // Wave 2
  case group    // Wave 2
  case folder
}

public enum HostsFolderChoiceMode: Int, Codable, Sendable {
  case inherit = 0
  case single = 1
  case multiple = 2
}

public enum HostsWriteMode: String, Codable, Sendable {
  case append   // 默认安全模式：仅管理 marker 段，保留 head 与 tail
  case overwrite
}

public struct HostsProfileNode: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID                 // 落盘使用 id.uuidString.lowercased()
  public var title: String
  public var kind: HostsProfileKind
  public var isEnabled: Bool
  public var createdAt: Date
  public var updatedAt: Date

  // Folder 专有
  public var folderMode: HostsFolderChoiceMode?
  public var children: [HostsProfileNode]?

  // Group 专有 (Wave 2)
  public var includeIDs: [UUID]?

  // Remote 专有 (Wave 2，仅 URL 订阅)
  public var remoteConfig: HostsRemoteConfig?
}

public struct HostsRemoteConfig: Codable, Equatable, Sendable {
  public var urlString: String
  public var refreshIntervalSeconds: Int?
  public var lastAttemptAt: Date?
  public var lastSuccessAt: Date?
  public var lastErrorSummary: String? // 已脱敏，不含凭据或响应体片段
}

public struct HostsManifest: Codable, Equatable, Sendable {
  public static let formatName = "devpilot-hosts-manifest"
  public static let currentSchemaVersion = 1

  public var format: String = formatName
  public var schemaVersion: Int = currentSchemaVersion
  public var nodes: [HostsProfileNode]
}

public struct HostsTrashEntry: Codable, Identifiable, Equatable, Sendable {
  public var id: UUID { node.id }
  public var node: HostsProfileNode
  public var parentFolderID: UUID?
  public var deletedAt: Date
}

public struct HostsHistoryEntryMeta: Codable, Identifiable, Equatable, Sendable {
  public let id: UUID
  public let capturedAt: Date
  public let source: Reason           // .apply | .rollback | .baselineCapture
  public let byteCount: Int
  public let lineCount: Int
  public let sha256Hex: String
  public let label: String?

  public enum Reason: String, Codable, Sendable {
    case apply
    case rollback
    case baselineCapture
  }
}

public struct HostsUIState: Codable, Equatable, Sendable {
  public var collapsedFolderIDs: Set<UUID> = []
  public var lastSelectedProfileID: UUID?
}

public enum HostsRecoveryState: Equatable, Sendable {
  case idle
  case pendingApply(generation: UInt64)
  case driftDetected(expectedSHA256: String, observedSHA256: String?)
  case storageUnavailable(reason: String)
}
```

### 4.4 Fail-Closed 与事务不变量（Wave 1 验收底线）
1. **严格解码与版本守卫**：`format` 不匹配或 `schemaVersion > currentSchemaVersion` 时，立即进入 `.storageUnavailable`（只读阻塞写入），**绝不**用默认值覆写原文件（对齐 `ClipboardPreferences.swift:165-179`）。
2. **多文件原子事务**：凡涉及 2+ 文件的变更（如移动至回收站、还原、彻底删除、History 限额裁剪、Import 提交），必须先写入 `internal/transaction.json`（含受影响文件的 `absent | present(bytes)` 快照）并 `fsync`；执行完成后**删除 `transaction.json` 即为提交点**；启动或下次获取 store actor 锁前先执行幂等 `recover()`。
3. **单文件大小与树规模硬上限** `[推导估算]`：
   - 单 `.hosts` 文件 ≤ `1 MiB`（与 `CatalogPrivateDirectory.maximumBytes` 对齐）
   - 总节点数 ≤ `10_000`、树深度 / Group 嵌套深度 ≤ `60`
   - 备份导入 JSON ≤ `16 MiB`
   - 单个历史快照 ≤ `2 MiB`、`historyLimit` 默认 `50`（可选 `10/50/100/200/500`，取消“无限”以防磁盘失控）
4. **并发与 Actor 隔离**：以单个 `actor HostsStore` 串行化全部磁盘 I/O 与状态机迁移，满足 Swift 6 `-warnings-as-errors` 严格并发；UI 层仅持有只读值类型快照。

---

## 5. 推荐落地分期

- **Wave 1 MVP**（预计总工期 `[推导估算]`：~4–6 人日）：
  - 私有 `0700`/`0600` 目录存储 + Undo Journal + `HostsStore` actor
  - 虚拟只读系统节点（复用 `NetworkProxyInspector` 并升级为严格解码读路径）+ `local` + `folder`（`folderMode` 0/1/2）
  - 聚合引擎 + `MACDEVPILOT_HOSTS_START/END` Marker Append/Overwrite 模式 + 空锚点保护 + 字节级幂等与 `.bin` 编码备份
  - `HostsRecoveryState` + `generation` 令牌 + CAS 恢复
  - 历史分片记录（prev/next 去重、损坏 fail-closed、限额缩减预览确认）
  - 回收站（软删/还原/彻底删/清空，含 Group 预留钩子）
  - 区分 IPv4/IPv6 的重复/冲突域名只读诊断
- **Wave 2 Advanced**（按需推进）：
  - `group` 节点（含删除悬挂引用提醒）与 `multi_chose_folder_switch_all`
  - `remote`（仅 URL 订阅，严格 TLS 与凭据脱敏）
  - 历史 Diff 预览与 CAS 一键回滚
  - JSON 备份导出 + 交互式导入预览（叶子选择、Group 依赖级联、CAS、ID 重映射、回收站保护、可选 v3/v4/v5 迁移读取）
  - 跨 Profile 搜索/字面量替换（UTF-16 对齐、仅限 `local`）与显式一键注释去重
