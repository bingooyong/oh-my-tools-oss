# 服务目录验收映射

记录日期：2026-11-12。实现与隔离验证已完成；最终构建、DMG、安装和交付均通过，证据见 E9。本记录不把代码存在、历史 Ports 验收或单次构建成功当作所有平台/原生交互通过。

## 实际实现裁决

- 数据流为 `ConfigRepository → ConfigSnapshot → ServiceCatalogModel → LocalServiceCatalogRuntime`；使用编译内置 `ServiceKind` 分派及 `ServiceEditorDescriptor`。设计草案中的 `ServiceDriverRegistry` / `ServiceRegistry` 协议不是最终实现。
- `ServiceCatalogModel` 按 ID 管理目录、偏好、观察与动作；旧 `ServiceDashboardModel` 仅作为精确 `dsh.web` 外部会话控制与 Ports 共享预约的内部兼容桥。生产菜单/设置的固定服务行和 dsh 顶层 tab 已移除。
- 通用生命周期由 `ManagedTmuxController` 和受认证 Runner 提供；原 `TmuxProcessAdapter` 保持只读。通用托管 Stop 只在服务卡片提供，Ports 仅保护其进程，包括已删除/禁用但仍留有 ownership 的实例，不以普通 TERM 代替服务停止。
- 本次 schema 仍为 v1。旧 UserDefaults 到服务目录的迁移经过备份、独占写入/回读和完成标记；没有虚构 v2 迁移。未知高版本/驱动/字段及坏文档只读保留。

## 当前证据索引

所有链接指向本地交付证据目录 `apps/mac-devpilot/build/evidence/`。该目录是构建产物；发布或归档前由主会话保存所需副本。

| 编号 | 证据 | 已证明的范围 |
| --- | --- | --- |
| E1 | [catalog-final-core.json](../../../../../../apps/mac-devpilot/build/evidence/catalog-final-core.json) | 2026-11-11 09:59 UTC，arm64/macOS 26.6.2，Swift 6 warnings-as-errors 全量 462 tests / 44 suites，退出 0。 |
| E2 | [managed-runtime/result.json](../../../../../../apps/mac-devpilot/build/evidence/managed-runtime/result.json) | 私有 tmux、动态端口的 Node/Python 启停；重复/重放拒绝、配置撤销确认、字面参数、ownership 恢复、移除后保护、同级服务存活、延迟健康/超时、错误 host 拒绝。`real-user-services-touched=false`。 |
| E3 | [catalog-native-interactive.json](../../../../../../apps/mac-devpilot/build/evidence/catalog-native-interactive.json)、[settings-window-result.json](../../../../../../apps/mac-devpilot/build/evidence/catalog-native-interactive/settings-window-result.json) | 2026-11-12 01:48 UTC，50 项服务，独立草稿/类型过滤/保存零执行/冲突/窗口复用与程序化停止确认、取消、键盘检查通过；11 个合成预览。`menuClickAutomated=false`，无真实登录/服务动作。 |
| E4 | [catalog-ports-harness.json](../../../../../../apps/mac-devpilot/build/evidence/catalog-ports-harness.json)、[ports-native-result.json](../../../../../../apps/mac-devpilot/build/evidence/catalog-ports-ui/ports-native-result.json) | 2026-11-12 02:01 UTC，自动化检查通过；`catalogConflictProjectionVerified=true`、`catalogConflictNavigationVerified=true`，原生按钮 hit-test/确认取消/取消焦点通过。`menuHitTest=false`、`keyboardVerified=false`、`voiceOverVerified=false`，状态仍为 `AUTOMATED_CHECKS_PASS_INTERACTION_PENDING`。 |
| E5 | [catalog-final-format.json](../../../../../../apps/mac-devpilot/build/evidence/catalog-final-format.json) | 2026-11-12 02:03 UTC，App/Core/Tests 严格 swift-format 检查退出 0。 |
| E6 | [catalog-distribution-codec.json](../../../../../../apps/mac-devpilot/build/evidence/catalog-distribution-codec.json) | 2026-11-12 02:03 UTC，生产 codec 接受分发 YAML 的 4 个服务及提示词中的 1 个服务，均 schema v1 且禁用；DeepSeek Harness 显示名正确。 |
| E7 | [catalog-app-debug-rerun.json](../../../../../../apps/mac-devpilot/build/evidence/catalog-app-debug-rerun.json) | 2026-11-11 09:35 UTC，目录实现阶段 Debug 同时构建 arm64/x86_64 通过；不替代后续最终交付构建。 |
| E8 | [实际 CUA 观察](../../../../../../apps/mac-devpilot/docs/evidence/ServiceCatalog/native-interaction.md) | 看到了服务 UI、搜索后仍保留的草稿、参数遮罩和停止面板取消焦点。fixture 在 CUA 尝试 Escape 前到期，不声称该次 Escape/键盘完成，也不声称真实菜单栏 hit-test。 |

| E9 | [最终交付汇总](../../../../../../apps/mac-devpilot/docs/evidence/ServiceCatalog/verification.json) | 2026-11-12：最终 Debug/Release × arm64/x86_64、DMG 内容/挂载/签名/hash、安装和偏好/配置保留通过。本地 ad-hoc，未公证。 |

## SC-01～SC-14

下表源码简称：`Core/` 为 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`，`App/` 为 `apps/mac-devpilot/Apps/MacDevPilot/`，`Tests/` 为 Core 对应 `Tests/DevPilotCoreTests/`。验证引用 E1～E8，避免把单测、程序化原生检查和实际 CUA 混为一种证据。

| ID | 当前实现与源码映射 | 验证与状态 |
| --- | --- | --- |
| SC-01 | `App/SettingsWindowController.swift` 的顶层通用/服务/端口；`App/ServicesSettingsView.swift` 的统一列表/详情及逐服务显示/自启。DeepSeek Harness 与 Colima 并列。 | E3、E8：实现与合成原生设置验证通过。 |
| SC-02 | `Core/ConfigRepository.swift`、`Core/ServiceCatalogModel.swift`、`Core/ServiceEditorDescriptor.swift` / `Core/ServiceEditorDraft.swift`、`App/ServiceMenuView.swift` 从文档加载任意同驱动实例，不为实例编译专用视图。 | E1 中模型/编辑器回归，E2 两种普通服务与 E3 的 50 条目；E6 分发配置。实现与隔离验证通过。 |
| SC-03 | `Core/ManagedTmuxController.swift`、`Core/LocalServiceCatalogRuntime.swift` 与 Runner 通过受认证结构化计划提供通用启停，精确旧 dsh 路径单独分派。 | E2 的 `fixture.node-running/stopped`、`fixture.python-running/stopped` 及 sibling/重复/重放检查均 true；真实用户服务未触碰。通过。 |
| SC-04 | `App/ServicesSettingsView.swift` 的搜索、类型/启用/收藏筛选、顺序、每服务草稿；`App/ServiceMenuView.swift` 有界列表。加载设置不逐项执行服务命令。 | E3 50 条目、独立草稿、类型过滤、保存零执行与 E1 偏好排序；E8 实际搜索/草稿观察。实现与合成验证通过；未声称真实菜单栏点击。 |
| SC-05 | `Core/ServiceCatalogPreferences.swift` 按 ID 保留选择，`Core/ServiceEditorDescriptor.swift` / `Core/ServiceEditorDraft.swift` 复制新 ID/profile/session 并默认禁用；目录删除不发 Stop。 | E1 的 `ServiceCatalogStorageTests`、`ServiceEditorTests`、`ServiceCatalogModelTests`，E2 removed-services-protected/sibling-survived；通过。 |
| SC-06 | `Core/ConfigRepository.swift` 共用 codec/validator、revision 冲突检查、原文/last-good 保存；UI 草稿独立保留。 | E1 的 `ConfigRepositoryTests`（未知数据、stale revision、外部修改、权限/链接等）和 E3 configurationConflictVerified；通过。last-good 不授权运行。 |
| SC-07 | `Core/ServiceCatalogMigration.swift` 与偏好 store 保留旧 key/完整备份；仅缺失配置时独占初始化，回读匹配才标记。schema v1 支持、高版本只读。 | E1 的 `ServiceCatalogStorageTests` / `ConfigRepositoryTests` 覆盖已有值保护、迁移备份过大、损坏/未来值与首写冲突；通过当前 v1/旧偏好迁移范围，没有 v2 升级声明。 |
| SC-08 | `Core/ServiceCatalogModel.swift`、App watcher 分离加载与动作；自启只捕获一次已启用/选择/信任的 ID，普通保存/导入/批准不执行。系统登录项仍独立。 | E1 的零探测/零执行、一次自启候选、初始加载等待与启动中配置变化测试；E3 saveDoesNotExecuteVerified，realLoginActions=false；通过。 |
| SC-09 | `Core/ServiceCatalogMigration.swift` 中的 `ServiceExecutionDigest` 与 repository 本机信任绑定执行内容；model/runtime 用不可变快照、revision/代次拒绝过期动作和乱序观察。 | E1 的 cosmetic/执行变更、信任弹窗/导入竞争、过期确认、外部修改及 stale operation 测试；E2 configuration-revoked-confirmation；通过。 |
| SC-10 | `Core/ManagedTmuxController.swift`、`Core/ManagedOwnershipStore.swift`、Runner IPC 复核 peer、出生身份、pane/进程链/监听，单次确认与审计后发送一次 C-c；旧 dsh 仅完整配方匹配。 | E1 `ManagedRuntimeTests` 与既有 dsh/Ports 回归，E2 所有权恢复/错误 host/重放/删除后保护；通过隔离通用生命周期范围，不授权真实外部会话的泛化停止。 |
| SC-11 | `Core/ServiceEditorDescriptor.swift` / `Core/ServiceEditorDraft.swift` 的编译内置 descriptor、强类型 draft/转换，`Core/ConfigurationValidation.swift` 的结构化 argv/path/env 安全约束。 | E1 `ServiceEditorTests` 的类型/字段/重复项/健康地址与字面参数；E2 literal-argv；E8 参数遮罩观察。通过；无运行时驱动/视图注入。 |
| SC-12 | `Core/ConfigRepository.swift` 导出禁用服务，替换全部参数/环境值；未知驱动摘要只读，不激活其他条目。 | E1 的 exportRedactsAllArgumentAndEnvironmentValuesAndDisablesServices / unsupportedVersionsDriversAndFieldsPreserveRawDocument；E6。通过；路径/名称仍可能包含用户信息，导出不是完整备份。 |
| SC-13 | `Core/LocalServiceCatalogRuntime.swift` 保留 Colima 与精确 dsh 兼容；`Core/CatalogServiceAssociations.swift` 保护通用托管 footprint；`App/MacDevPilotApp.swift`/菜单维持纯图标与统一设置。 | E1、E2、E3、E4 的 Core/隔离运行时/原生程序化回归通过，含目录冲突投影与导航。真实菜单栏点击及新的 CUA 键盘未覆盖；既有 Ports 原生验收只作历史参考。 |
| SC-14 | 生产 App 使用目录模型，固定服务行/状态投影/专用 tab 已移除；旧 Dashboard/偏好仅限兼容和迁移。安装、服务配置、AI 提示词、迁移回退文档已补齐。 | E1～E8 与本映射支持实现阶段完成。E9：最终 Debug/Release Universal、bundle/helper、DMG 只读挂载/签名/hash、备份/安装与完整偏好/配置不变均通过；本地交付已关闭。 |

## 剩余交付与验证边界

- E9 已补齐最终源代码对应的构建、App/Runner 架构与签名、bundle/helper smoke、DMG 内容与只读挂载、私有旧 App/配置/偏好备份及本地安装证据；保持用户数据与自启偏好不变。
- E3 的程序化键盘检查已经通过；E4 的 `keyboardVerified=false` 与 E8 未完成的 CUA Escape 是不同检查，不能相互改写成 PASS。真实菜单栏 hit-test、新一轮完整 CUA 键盘与 Intel/macOS 14 实机没有本次通过证据。
- VoiceOver 实际播报验收由用户明确暂缓，不要求用户开启旁白，不记录为通过。
- [check-review.md](check-review.md) 中“主会话尚需运行 harness”是审查当时状态；现已有 E3/E4，交付构建与安装也已由 E9 补齐。该审查留下的日志父目录替换与同 UID POSIX 检查到提交之间的竞态限制仍保留，不能声称完全消除。
- 当前交付范围不自动关闭原 DP-05/DP-07/DP-08 的所有历史要求；测试保持私有 fixture 和动态端口，不操作用户真实 Colima、DeepSeek Harness 或 3080。
