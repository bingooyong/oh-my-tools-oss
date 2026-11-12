# 通用服务目录与配置驱动设置：实施计划

截至 2026-11-12，代码实现、Core 与隔离运行时/原生 harness 验证已完成；最终 Debug/Release Universal、DMG、安装和交付证据均已完成。逐项映射见 [research/acceptance.md](research/acceptance.md)。勾选项只表示下述明确范围，不代表所有历史 DP 任务或未执行的实机验收通过。

## 前置

- [x] 用户已批准最终规划并运行`task.py start`，2026-11-11进入实施。
- [x] 读取现有 DP-08/DP-07 规划、ConfigurationCodec/Validator、Domain/Ports/tmux 合同；保留图标任务和已有 dirty worktree。
- [x] 建立 `config.yaml` 缺失、坏数据、未知版本、迁移和冲突夹具；运行时使用私有 tmux、动态端口及合成 Node/Python 服务，不操作真实 Colima/dsh/3080。

## 阶段 1：配置仓库与迁移（P0）

- [x] `ConfigRepository`：私有目录、原始字节/lastGood、revision/digest、备份、原子保存、外部冲突与候选热加载；watcher 不执行动作。last-good 仅供展示，不授权操作。
- [x] `ServiceCatalogPreferencesStore` 与偏好 envelope 按 serviceID 存 visible/autoStart/favorite/sort；迁移写入、回读和校验成功后才标记，保留旧 key、二进制备份和原始坏数据。
- [x] schema v1 分派与未知高版本只读；本次无 v2 数据合同。导入清除信任但不执行服务；导出禁用所有服务并替换全部参数/环境值，不包含授权、PID、nonce、ownership 或 UI 偏好。
- [x] `ConfigRepositoryTests`、`ServiceCatalogStorageTests` 覆盖损坏/未知数据、冲突、私有权限/链接、首次独占写入、迁移、授权失效与脱敏导出；包含于全量 462 项通过记录。

## 阶段 2：目录模型与内建分派（P0）

- [x] `ServiceCatalogModel` 从 active snapshot 按稳定 ID 生成目录、观察状态和动作；`LocalServiceCatalogRuntime` 用编译内置的 `ServiceKind` 分派 Colima 和 tmuxProcess。以实际实现替代设计草案的 Registry 协议。
- [x] `ServiceEditorDescriptor` 提供有限字段、敏感级别与编辑转换；未知驱动只读，不能注入新驱动或视图。
- [x] 精确 `dsh.web`、默认工具路径和完整配方才进入旧外部会话兼容流程；复制/编辑后的普通服务走通用托管驱动。
- [x] `ServiceCatalogModel` 维护按 ID 的状态/互斥动作；旧 `ServiceDashboardModel` 保留为精确 dsh 与 Ports 共享预约的内部桥，不作为生产菜单/设置的固定服务来源。
- [x] 多实例、稳定 ID/改名偏好、复制身份、未知驱动和配置摘要失效已有 Core 与 50 项合成目录验证。

## 阶段 3：动态Services设置（P1）

- [x] 移除 `SettingsPane.dsh`，顶层为通用/服务/端口；服务页为主从列表，支持搜索/类型过滤/收藏/排序和有界滚动。
- [x] 基于 descriptor 渲染字段校验、敏感遮罩、脱敏预览、每服务独立 draft、保存/复制/禁用/删除与冲突提示。
- [x] DeepSeek Harness 与 Colima 并列，工作目录/profile 使用通用字段；跳过构建控件仅适用于精确配方；未知 kind 不可执行。
- [x] `catalog-native-interactive.json` 的 50 项合成服务检查通过：独立草稿、筛选、保存零执行、外部冲突、窗口复用，以及程序化停止确认/取消/键盘检查；生成 11 个预览。
- [x] 主会话 CUA 实际观察到服务页、搜索后草稿仍在、参数遮罩和停止面板取消焦点。fixture 在尝试 Escape 前到期，该次 CUA 键盘操作不算通过；程序化键盘结果独立保留。

## 阶段 4：菜单与运行时迁移（P0/P1）

- [x] `ServiceMenuView` 按 serviceID 投影卡片，保留纯图标菜单及旧精确 dsh 的 Ports 预约；生产 UI 不再固定两行。
- [x] 启动只使用已信任快照，按 ID 互斥；加载/保存/导入/热加载/批准不启动；自启默认关闭，下一次 App 启动捕获一次符合条件的候选。
- [x] 通用 managed-tmux 的双向 peer 认证、结构化 Runner IPC、持久 ownership、单次确认与审计已实现。隔离 Node/Python Start/Stop、复用拒绝、配置撤销、恢复记录、超时和同级服务存活均有实测。
- [x] 通用服务只从卡片 Stop；`CatalogServiceAssociations` 在 Ports 保护含删除/禁用条目的存量托管进程，不提供通用 Stop 路由或普通 TERM 兜底。
- [x] Colima/dsh 与 Ports 的 Core 回归通过；`catalog-ports-harness.json` 通过且明确记录目录冲突投影、导航。新一轮真实菜单栏 hit-test/CUA 键盘与 VoiceOver 不在该 PASS 范围。

## 阶段 5：清理与交付

- [x] 从生产菜单/设置移除固定服务行与专用显示/自启表单；旧偏好字段只用于兼容/迁移，旧 Dashboard 仅保留精确 dsh/Ports 内部桥，不以删除安全兼容层作为完成条件。
- [x] 更新当前 PRD 状态、SC-01～SC-14 映射、实际服务目录合同、使用/安装/AI 配置文档及迁移回退说明；原生预览与实际 CUA 观察分开记录。
- [x] 全量 Swift 6：`catalog-final-core.json`，462 项/44 suites；严格格式检查：`catalog-final-format.json`；分发 YAML 与提示词示例生产 codec 校验：`catalog-distribution-codec.json`。
- [x] 目录实现阶段 Debug 双架构构建：`catalog-app-debug-rerun.json` 通过。此记录不替代最终交付源代码的构建证据。
- [x] 主会话完成最终 Debug/Release 双架构或对应 Universal 交付构建，核对 bundle/Runner、签名与 helper smoke，并记录精确产物证据。
- [x] 主会话完成 DMG 内容/挂载校验、安装前旧 App 与配置/偏好回退备份、本地安装和最终运行结果。安装不应开启自启、注册登录项或操作真实服务。
- [x] 主会话完成最终交付证据与任务状态；不以历史 Ports 原生验收替代本次新增目录 UI 验收，不自动关闭原 DP-05/07/08。

用户已暂缓 VoiceOver 实际播报验收；Intel/macOS 14 实机、新一轮真实菜单栏点击和未完成的 CUA 键盘操作均不得记为 PASS。

## 主要验证命令

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel
xcrun swift-format lint --strict --recursive apps/mac-devpilot/Apps apps/mac-devpilot/Packages/DevPilotCore/Sources apps/mac-devpilot/Packages/DevPilotCore/Tests apps/mac-devpilot/Tests
python3 apps/mac-devpilot/scripts/verify-settings-window.py --interactive --output-dir apps/mac-devpilot/build/evidence/catalog-native-interactive
python3 apps/mac-devpilot/scripts/verify-ports-ui.py --output-dir apps/mac-devpilot/build/evidence/catalog-ports-ui
python3 apps/mac-devpilot/scripts/smoke.py --bundle-only apps/mac-devpilot/build/MacDevPilot.app
git diff --check
```

命令列表是复验入口，实际执行结果见 `apps/mac-devpilot/docs/evidence/ServiceCatalog/verification.json`。每阶段继续使用动态端口、私有 tmux socket、有限 helper 和合成配置，保护真实 dsh/Colima/3080。

本地交付结果：`apps/mac-devpilot/docs/evidence/ServiceCatalog/verification.json`；本次保持既有混合 dirty worktree，无 commit/push，任务按已有本地交付约定使用 `--no-commit` 归档。
