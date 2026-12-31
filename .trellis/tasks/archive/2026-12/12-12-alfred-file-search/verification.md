# 文件搜索验收记录

## 2026-12-13 安装版实机复验

macOS 27.3 arm64，Xcode 27.2。临时 XCUITest 连接 `/Applications/MacDevPilot.app` 0.1.1（2），进程 64155。`codesign --verify --strict --deep` 通过。主程序 SHA-256 `76b6c17ffc84dd578ccb4f0206541816e594f60e46c7fc862da6bbc16019dcf5` 和 helper 摘要均匹配 `PerfIdleRelease-20261213/release-provenance.json`。构建提交 `008ddff` 与验收时 `main` 的 `a6d2fa6` 在 `apps/mac-devpilot` 下无差异。

| 操作 | 安装版实测结果 | 判定 |
| --- | --- | --- |
| 设置 → 文件 → 启用 /find 文件搜索 → 添加搜索目录 | 通过系统目录选择器选中用户主目录内的单个测试文件夹 `~/alfred-live-search-fixture`。界面显示 1 个目录、4 项元数据，包含 3 个普通文件和 1 个子目录 | PASS |
| 菜单栏放大镜、XCUITest 发送 `⌥Space` | 两种入口均打开命令面板。输入 `/find invoice` 后模式显示「文件」，输入框保留 `invoice`，列表显示 `invoice.pdf` 与 `nested/invoice-notes.md` | PASS |
| 在文件模式更新查询 | `invoice.pdf` 和 `readme.txt` 各命中 1 项。相邻目录的 `invoice-out-of-scope.txt` 和根内的 `invoice-excluded.pem` 各为 0 项 | PASS |
| 点击「打开“完全磁盘访问”设置」 | 系统设置从「键盘」切换到「隐私与安全」。等待 5 秒后仍显示「完全磁盘访问权限」导航行，需再点该行才进入同名详情页 | PARTIAL |
| 返回后复查 | 同一测试目录仍为 4 项。`invoice` 再次命中上述 2 项，范围外文件和排除文件仍为 0 项 | PASS |
| 撤销唯一目录，再关闭开关 | 启用但无目录时提示「尚未添加搜索目录 — 按 ↩ 选择目录」。关闭后输入 `/find invoice.pdf` 显示「在剪贴板历史中搜索」提示，两种状态均无旧文件结果 | PASS |

以上观察来自安装版的原生控件、窗口标题和结果行。先前隔离测试 App 用直接调用补过部分操作，且撤销断言失败。安装版复测以重新打开面板后的查询结果验证撤销。自动输入期间临时切换到已有英文键盘，结束后恢复原输入法。清除临时排除样本和范围外样本，核对原测试文件摘要，恢复验收前的默认关闭、零目录配置。

本轮没有更改 macOS 权限。完全磁盘访问授权、受保护目录、物理按键、中文输入法组合、Finder 打开或定位、Spotlight 仍为 `NOT_RUN`。下文记录早期合成测试及静态检查当时的覆盖范围。

## 2026-12-13 合成目录与证据范围

P0 校验授权根、目录导航、元数据和文件动作。Core 用临时目录及注入的动作闭包，原生 Harness 用独立配置和临时目录。真实用户目录、Finder 交接、物理热键、中文输入法、VoiceOver、macOS 14 和 Intel 实机均为 `NOT_RUN`。

以下路径相对于 `apps/mac-devpilot/`。工作树内的 `build/phase1/core-integrated.log` 和 `build/phase1/native-alfred.log` 记录了先前的一轮合成验证。此后更新了目录导航、原生 Harness 和热键接入。下表只引用日志实际出现的断言。集成版本的命令结果需与执行时的提交、工作树状态、平台和日志一同记录。

| 范围 | 已有证据 | 待补证据 |
| --- | --- | --- |
| 入口与授权 | `WorkflowContractsTests.swift` 中的 `defaultFlagsKeepNewModesDisabled`、`fileSearchAndWorkflowPrefixesRequireExplicitFlags`、`selectedModeOwnsAllInputAndMarkedTextDefersRouting`、`clipboardSearchLockKeepsCommandPrefixesLiteral`。旧原生日志记录了关闭时拒绝授权、保存原根 ID、撤销后重建配置和清除列表 | `QuickCommandPanel` 实际输入法组合、空格消歧、失焦与 Esc 恢复、`GlobalHotKeyRegistry` 物理快捷键和冲突回滚 |
| 确认与来源 | `WorkflowContractsTests.swift` 的 `confirmationArbiterEnforcesSingleSlotButtonApprovalAndCooldown`、`confirmationArbiterRejectsStaleAndSupportsExplicitCancel`、`fileSearchDTOsCarryFixedProvenanceAndRoundTrip`。`core-integrated.log` 也记录了文件来源的网关阻断测试 | 真实 App 多窗口并发确认和辅助功能行为 |
| 导航与查询 | `FileSearchTests.swift` 的 `virtualNavigationAndScopedSearchRespectDirectoryBoundaries` 覆盖 `/`、`~/Docs` 和 Unicode。`ranksNamesBeforePathsAndBoundsTheResultSet` 覆盖排序、过滤和结果上限 | 双根同名 `Docs` 的原生场景通过。选中 A 后只出现 A 的 `a.txt` 与 `子目录`。用户 Finder 联动待测 |
| 代次与动作 | `cancelAndRebuildRevokeOnlySupersededActions`、`partialResultsRemainQueryableAndClosingRevokesActions` 覆盖过时代次、重建、截断、关闭和复制失败。`actionsRevalidateIdentityAndRejectExecutableOrUnknownFiles` 以注入闭包验证打开、定位、复制与拒绝 | 关闭瞬间仍在运行的查询、系统应用交接与真实粘贴板回读。`NSWorkspace` 交接后的文件变化仍有竞态窗口 |

## 路径安全

详表位于 `build/evidence/FileSearch/security-matrix.json`。`PARTIAL` 表示已有相关行为断言，仍有子场景或字节计量缺口。`NOT_RUN` 表示缺少该场景的直接执行证据。Core 测试位于 `Packages/DevPilotCore/Tests/DevPilotCoreTests/`。读取量指被搜索文件正文，展示量指展示的正文，不含元数据和测试夹具写入。P0 两项期望均为零，现有断言未采集这两项计数，实测值保留 `null`。

| 编号 | 现有合成证据及范围 | 状态 |
| --- | --- | --- |
| FS-SEC-01 | 普通文件的两个硬链接名都从索引结果中排除。动作前新建第二链接待测 | PARTIAL |
| FS-SEC-02 | 目录访问集合按设备和 inode 去重。缺少同一目录身份二次入队夹具 | NOT_RUN |
| FS-SEC-03 | 既有符号链接根和祖先会被拒绝。选中后替换为链接的动作场景待测 | NOT_RUN |
| FS-SEC-04 | 替换授权根后拒绝旧查询、清空命中并拒绝原动作 | PARTIAL |
| FS-SEC-05 | 改写文件长度、改变目录时间和选中目录复核有断言。独立修改叶节点 mtime 或权限待测 | PARTIAL |
| FS-SEC-06 | 保留文件 inode、替换父目录后拒绝动作。单独改变叶节点 inode 或设备待测 | PARTIAL |
| FS-SEC-07 | `Docs` 与 `Docs-other` 的作用域、`Private` 与 `Private-more` 的排除边界 | PARTIAL |
| FS-SEC-08 | 结果 DTO 拒绝 NUL，查询与路径规范化拒绝 `../outside`。8 KiB 路径边界待测 | PARTIAL |
| FS-SEC-09 | 指向 `.` 的链接作为根或祖先时拒绝。性能树含指回当前目录的链接，计数按所有跳过项汇总 | PARTIAL |
| FS-SEC-10 | 代码检查设备和卷标志。跨卷及远程卷夹具待测 | NOT_RUN |
| FS-SEC-11 | 混合大小写排除、拒绝敏感子目录及保留相似名称。`Keychains` 等完整名单逐项执行待补 | PARTIAL |
| FS-SEC-12 | P1 文本预览读取中替换，需验证身份失效后丢弃缓冲并展示零字节 | NOT_RUN |

## 性能与资源

`FileSearchPerformanceTests.syntheticMetadataSearch` 需要 `DEVPILOT_FILE_SEARCH_BENCHMARK=1`。夹具固定种子 42、深度 8、最大扇出 256、1,024 个目录和 100,000 个叶条目，含 2,000 个目录符号链接、500 对硬链接、5,000 个硬排除项和 92,000 个普通文件。索引上限为 100,000 条或估算 64 MiB。另用小上限夹具验证截断仍可查询已核验部分。

`build/evidence/FileSearch/performance-debug-20261213.json` 保留早期 arm64 调试样本，首批和增量 Core 查询 p95 均超预算。`build/evidence/FileSearch/performance.json` 由每次单独运行覆盖，包含修订号、时间、CPU、操作系统、拓扑、原始毫秒序列、进程 `phys_footprint` 和主线程心跳。夹具生成后 OS 缓存已热，每进程只测一次空索引构建。Core 查询计时终点是交回 20 条结果，App 首屏提交仍待测。

验收要求每个平台独立收集 30 次新进程冷建、30 次首屏 20 条和 30 次增量查询，最近秩 p95 依次不超过 15 秒、300 毫秒、100 毫秒。主线程心跳周期为 100 毫秒，禁止连续丢失两次。macOS 14 arm64 与 Intel 分别留证。完整冷建、首屏和设备矩阵均为 `NOT_RUN`。

资源项依照 [资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md) 采集。表中 `—` 表示缺少同一平台、配置、构建类型和观察窗口下的成对实测。CPU 按进程累计时间差除以单调墙钟差，RSS 与 `phys_footprint` 分列。

| 项目 | 采样与判据 | 基线 | 实测 | 差值 | 状态 |
| --- | --- | --- | --- | --- | --- |
| R-01 | 启动前 60 秒与稳定后 30 分钟，至少 3 轮，测 CPU、内存、线程和 FD | — | — | — | NOT_RUN |
| R-02 | Smart Break 开关各 30 分钟，核对传感器、窗口与观察者 | — | — | — | NOT_RUN |
| R-03 | 菜单、设置及面板各开关至少 10 次，关闭后观察任务、FD 和 CPU 回落 5 分钟 | — | — | — | NOT_RUN |
| R-04 | 权限拒绝、超时、取消后观察 5 分钟，核对并发与重试 | — | — | — | NOT_RUN |
| R-05 | 大列表与流式日志合成会话 3–5 组，测背压、截断、内存峰值和延迟。另有单进程 Core 数据 | — | — | — | NOT_RUN |
| R-06 | 稳定性 2 小时、持续性 8 小时，睡眠及唤醒另记 | — | — | — | NOT_RUN |
| R-07 | 索引活跃时退出及停用后复测，核对任务、窗口、订阅与 FD 释放 | — | — | — | NOT_RUN |

## 2026-12-13 工作台合并复验

`b91a616` 后的集成版本保留了同一工作台的 `⌥Space` 热键。`/find ` 与 `/wf ` 分别由设置页启用。文件模式启用后只索引用户在选择器中指定的目录。多根场景中，进入某个目录只显示该根的直接子项，切换模式、撤销或关闭会清理旧查询。`build/phase1/alfred-routing/result.json` 的 41 项断言通过，包含这一路径以及模态选择器、面板失焦、撤销和重启。

在 M1 Pro arm64 上以相同的六个生产源文件和两个测试文件构建独立 SwiftPM Release 夹具。完整包的独立 Release 构建曾在生成依赖文件时失败。下表来自 `build/evidence/FileSearch/performance-release-{baseline,optimized}-20261213.json`。两轮均收录 93,024 项、跳过 8,000 项，估算索引 47,638,688 字节。使用相邻目录匹配复用与 ASCII 快速匹配，Unicode 保留原匹配规则。

| 指标 | 基线 | 优化后 | 目标 |
| --- | ---: | ---: | ---: |
| 返回 20 项的 Core p95，30 次 | 336.64 ms | 88.50 ms | 300 ms |
| 增量查询 p95，30 次 | 365.32 ms | 55.96 ms | 100 ms |
| 空索引构建，单样本 | 19.68 s | 18.06 s | 15 s |
| 主线程心跳最大间隔 | 319.40 ms | 168.32 ms | 周期 100 ms |

查询两项达到目标。空索引单样本超过预算。多进程冷建与真实窗口首屏仍需采样。

2026-12-13 独立原生测试向文件模式输入 `invoice.pdf` 与 `/svc demo`，两者各触发一次文件查询回调，保留完整文本，提交回调均为零。Core 串行运行 652 项通过，Debug 和 Release 双架构均构建成功。完整记录见[工作台集成回归](../12-12-alfred-workflows-openai-gateway/verification.md)。

## 2026-12-13 目录授权、内存索引与完全磁盘访问入口

- PASS（静态实现）— `FileSearchRoot.authorize(directory:)` 通过 `NSOpenPanel` 选择目录后保存 root ID、规范化路径和身份快照。启动、重建、查询和动作前会重新验证根及祖先身份。
- PASS（静态实现）— `FileSearchIndex` 和 `FileSearchCatalog` 提供每个授权根的内存元数据索引。索引只保存名称、相对路径、类型、时间和身份快照，不读取正文，不持久化索引，退出时关闭并清空。
- PASS（静态实现）— `FileSearchCatalog` 使用有界目录枚举、`openat`、`O_NOFOLLOW`、`fstat`、设备/inode 校验和不可移除的敏感硬排除。索引范围不会因为 `/`、`~`、Spotlight 或完全磁盘访问而自动扩大。
- PASS（静态实现）— 设置页加入“打开完全磁盘访问设置”按钮。它只打开 `Privacy_AllFiles` 系统设置入口，不能自动授予权限、不能自动添加全盘或主目录，也不会关闭敏感排除。
- NOT_RUN — 独立 GUI 点击、用户在系统设置中实际授予权限、真实用户目录搜索、Spotlight 查询和 Finder 交接。历史安装哈希和旧进程记录未用于证明本轮入口已安装。
