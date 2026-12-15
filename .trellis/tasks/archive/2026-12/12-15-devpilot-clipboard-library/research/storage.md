# 剪贴板存储与控制器独立审查

2026-12-15，Mac DevPilot 基线 `0499b763`，对照本地 PasteMemo `8b8383fa`。审查了并行编辑中的 Core 工作树，存储及仓库文件 Git blob 分别为 `046e8d5`、`b1c5a4f`，统计类型为 `89e06c9`。当时 App 层仍是基线，控制器、偏好和设置页的发现应在接线后复核。以下路径相对于仓库根，Core 目录为 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`，App 目录为 `apps/mac-devpilot/Apps/MacDevPilot/`。优先级按数据删除、可用性和误报影响排序。

## 问题

| 优先级 | 发现与影响 | 修复验收与源码位置 |
| --- | --- | --- |
| P0 | **缩短有限保留期仍可绕过确认。** 设置页直接调用 setter，Core 对无预览调用仅拦截当前库处于永久磁盘模式的情况。`month → day` 可立即删除有效的磁盘行。启动用恢复出来的有限偏好打开 v2 也会写回裁剪结果，因此偏好回退有同类风险。 | 任何用户发起、会删行的保留策略变更都应提交已确认的预览。对已有库的启动恢复应遵循可验证的库状态或走明确的恢复路径。完成预览后改变时钟、固定状态或可清理对象，提交必须拒绝变更后的删除集合。Core `ClipboardHistoryRepository.swift:212,238,285,292`，App `ClipboardController.swift:109,333`、`ClipboardSettingsView.swift:187`。 |
| P0 | **故障库退出磁盘模式可以整库删除，影响不可得。** 当前确认仅给通用文字。只要库进入故障，Core 就走 `removeExisting`，逐个删除日志和数据库。拿一个有效 v3 库，注入一次读失败，使界面无行或只剩旧快照，再确认退出即可进入这条路径。当前永久转有限已有 ID 集合对比，永久转会话仍可绕过。多文件途中失败也可能只删了一部分。 | 正常换模式应在仓库事务里核对已预览的当前磁盘集合，含固定项及会话保留情况。数据不可用时禁止把未知影响当作空库，独立的显式重置沿用暂存、提交标记和恢复路径。Core `ClipboardHistoryRepository.swift:212,280,427`、`ClipboardDiskStorage.swift:306,316`，App `ClipboardSettingsView.swift:175,400,432`。 |
| P1 | **磁盘永久状态、偏好与界面可能分叉。** Core 在打开 v3 后强制 `forever`，基线 Controller 仍以偏好判定复制是否过期。给旧行和回退后的 `.disk/.week` 偏好，行可能显示却无法复制。缺失、损坏或回到默认 `.session/.week` 的偏好会绕过开库，永久历史暂时不可见。保留切换和模式切换均先提交仓库再写偏好，且忽略结果，模式成功文字能覆盖保存失败。如果确认的永久降级提交到 v2 以后偏好仍为 `forever`，下一次启动还可能把库改回永久，继续超期保存。 | 开库后把生效策略同步给列表、复制和设置。明确区分磁盘同意、有效策略和写偏好失败。存储策略需要可从数据库提交边界恢复。缺失或损坏偏好用只读识别既有库，捕获仍关闭，提供清晰的恢复入口。以假偏好层验证错误路径。`UserDefaults.set` 无错误返回，现有 `save` 仅能观测编码失败。Core `ClipboardHistoryRepository.swift:238,292`，App `ClipboardController.swift:109,281,311,333,429`、`ClipboardPreferences.swift:66,83`。 |
| P1 | **合法永久库可能被会话记录挡住。** 往磁盘模式切时，对已保存与会话记录的合并集合执行固定数、固定图片字节和永久容量检查。一个已有 50 个固定项的 v3 库加一个新会话固定项，或一个接近 64 MiB 的 v3 库加会话图片，会在发布已保存历史前失败。合并容量超限还会在 Core 锁存为 `storageFault`，而 Controller 的 `capacityExceeded` 视为普通拒收。 | 磁盘库合法性单独验证，已保存库优先且仍可读和管理。会话限额独立处理或明确提示无法合并，保留会话实际可用性。测试两类错误状态都能恢复。Core `ClipboardHistoryRepository.swift:238,249,264,464,541`，App `ClipboardController.swift:411`。 |
| P1 | **SQLite 达页上限后无法靠现有删除入口腾空间。** 所有 SQLite 结果统一映射为 `storageUnavailable`，已知的 `SQLITE_FULL` 也会经仓库锁存为存储故障。此后删除、手工清理和采集都被阻断。逻辑限制也需要验证产品预期，当前永久预算为 10,000 条、24 MiB 文本、64 MiB 图片，图片总字节与旧模式相同。 | 对受控页容量或逻辑容量拒收新内容，应保留最后历史和可用的删除入口。区分文件系统空间不足导致日志无法写入的真故障，对其同样保留旧库并宣告恢复条件。Core `ClipboardHistoryRepository.swift:186,464,524,541`、`ClipboardDiskStorage.swift:108,1082,1095`。 |
| P2 | **磁盘指标只覆盖数据库主文件，且没有与内容一起返回。** `usage()` 以正确的 `fstatat` 来源取得主文件逻辑长度和块占用，并读 freelist，当前可存在的 rollback journal 只有安全性检查。会话模式返回 nil 而已有但未打开库也可表现为 nil。若 App 分开取 `list()` 与 `diskUsage()`，两个 await 之间的采集、删除或切换可给出矛盾统计。另有 `list()` 调用可触发裁剪，不能作为只读统计入口。 | 明确主文件与临时文件的统计范围，标出未启用、现有库待恢复、空库和故障。统计用同一 actor 的同代数据或按 revision 丢弃旧结果。复用页使用 `freelist_count × page_size`，文件占用使用块数，内容体积使用 UTF-8/PNG 实际字节。按来源/类型汇总与会话/落盘量的统计口径须可核对。Core `ClipboardDiskStorage.swift:124,584,762`、`ClipboardHistoryRepository.swift:275,311`、`ClipboardLibrary.swift:42,66`，App `ClipboardController.swift:400`。 |

## PasteMemo 对照

- 保留项包括永久和 1、3、7、14、30、60、90、180、365 天。缺失的旧偏好在监控前补为永久，鲜装补为 90 天，历史计数不可读时按已有历史。永久关闭一般过期清理，另有敏感项时限和独立清理路径。DevPilot 默认会话和 7 天，沿用捕获前的权限、敏感过滤和显式落盘规则。PasteMemo `README_zh.md:67`、`Sources/App/AppDelegate.swift:54`、`Sources/Engine/ProManager.swift:12`、`Sources/Engine/ClipboardManager.swift:1452,1472,1494`。
- PasteMemo 缩短保留期提示预计删除条数，永久组和固定项受保护。Picker 已先写 `@AppStorage`，取消时恢复，确认时按新时间重算。采集本身可能触发一般过期清理，所以应用可能在用户确认前看到已缩短的保留期。DevPilot 的 SQLite 标记与删除同事务，预览以 UUID 集合核对，比仅检查条数稳健。PasteMemo `Sources/Views/Settings/SettingsView.swift:1025,1067,1086`、`Sources/Engine/ClipboardManager.swift:298,309`、`Sources/Engine/Storage/StorageCleaner.swift:27`。DevPilot Core `ClipboardHistoryRepository.swift:285`、`ClipboardDiskStorage.swift:235`。
- PasteMemo 只读扫描记录和自管文件，按来源和类型管理并单列可清理数，统计包含 WAL/SHM、外置数据、预览、原图和本地备份。批量删除后尝试整理 FTS、增量 vacuum 和截断 WAL。DevPilot 用 SQLite 内联 BLOB 和 DELETE 日志，按现有文件和页状态展示，删除后的可复用空间不能直接当作磁盘释放值。PasteMemo `Sources/Engine/Storage/StorageUsage.swift:145,175,268,305`、`Sources/Engine/Storage/StorageCleaner.swift:43,95`、`Sources/Views/Settings/Storage/StorageModel.swift:59,86`。

## 合成验收用例

| 优先级 | 输入与动作 | 通过条件 |
| --- | --- | --- |
| P0 | v1/v2 旧库含边界时间、固定项和历史上已接受的文本。进入永久，达到旧软阈值上方，拨钟超过一年，轮询、列表、未固定、重复复制，然后重启。分别恢复旧有限偏好、缺失或坏偏好。 | 已保存集合无自动删除，固定及去重身份符合既有契约。已有历史通过有效模式或明确恢复入口可读。权限和默认 capture-off 决定新采集。 |
| P0 | 永久转有限、30 天转 1 天、永久转会话，分别取消、确认，及在确认前跨时间边界、增删、改 pin、制造数量相同但 ID 不同的集合。再注入外部 SQLite 提交或数据库文件替换。 | 建预览和取消没有 DB/偏好修改。确认只提交同一删除集合，陈旧预览要求重新预览。会话切换的影响包含全部持久行和固定项，明确会话项后续命运。故障库保留原始文件。 |
| P0 | 迁移、确认降级及重置分别在 marker/行事务提交前后中断，模拟偏好写失败和旧应用读取 v3。 | 重新打开得到提交前或提交后的完整状态。保护标记不会抢先发布或丢失。旧应用普通开库失败且不改库。 |
| P1 | 逐项压到条数、文本、图片、SQLite 页边界，测试有界内存、会话与磁盘叠加、允许的去重与显式保存、拒绝及手动删除后重试。 | 新写拒收无同类/跨类淘汰，记录与现有统计仍可用，逻辑及页容量拒收不会永久阻断删除。打开合法 v3 不会因会话内容而失败。 |
| P1 | 坏 v1 偏好、可回退的旧偏好、假偏好层保存失败、DB 事务失败和采集并发，加一次锁冲突后的重试。 | 最后可用列表与成功状态一致，保存失败可见，重启生效模式与采集同意一致。存储与偏好故障的恢复不会产生未经确认的删除或持久化。 |
| P2 | 用 UTF-8 中多字节字符、有效 PNG、未知/大小写来源、新旧内容和固定项，制造 SQLite 可复用页、空库、已关闭库、不可用库和迟到的刷新。 | 聚合可与底层记录逐项对账。删除后内容下降、freelist 可上升，已分配块不保证下降。失败保留最后快照并标为过期或明确不可用。 |

## 验证边界

完成源码审读和一个无文件的 SQLite 3.51.0 合成实验，环境为 macOS 27.3。Python `sqlite3` 以 `:memory:`、512 B/page、`max_page_count = 8` 创建表，插入 1,900 B BLOB 后页数为 5。事务中的第二次插入返回 `SQLITE_FULL`，行数仍为 1，事务已退出。显式删除后页数仍为 5，freelist 从 0 增至 3，再插入后回到 0。本实验退出 0，验证 SQLite 页行为。表内应用问题为静态结论，Swift Core、AppKit 界面和集成故障注入用例待执行。
