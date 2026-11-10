# 当前实现追溯

完整规划见 [原始追溯矩阵](../../../docs/mac-devpilot/planning/TRACEABILITY.md)。本文件记录各阶段实现；最新的已知服务启停、设置与自启配置见文末 ADR-007。

| 需求/门禁贡献 | 源码 | 自动验证 |
| --- | --- | --- |
| F-001 原生场景基建 | Apps/MacDevPilot/MacDevPilotApp.swift；Info.plist | 四组合构建、App 启动 smoke；点击交互待验 |
| G-01 Swift 6/macOS 14/双架构 | MacDevPilot.xcodeproj/project.pbxproj；Packages/DevPilotCore/Package.swift | Debug/Release × arm64/x86_64 |
| G-03 Helper 失败封闭局部合同 | Packages/DevPilotCore/Sources/DevPilotCore/RunnerRequest.swift；Tools/DevPilotRunner/main.swift | RunnerRequestTests.swift + smoke.py 拒绝/哨兵 |
| G-12 骨架证据 | scripts/record-command.py；scripts/verify.sh | 实际退出码、元数据、四组合失败模拟 |
| G-11 UI 局部证据 | App accessibility identifiers；Tests/UITests/MacDevPilotUITests.swift | XCUITest 启动/accessory 断言通过，菜单项 0×0/not hittable 导致 exit 65；设置交互未验 |

精确源码行号、hash 和命令结果在 [DP-01 evidence](evidence/DP-01/verification.json)。原始 T-COL/T-DSH/T-PORT/T-CONF/T-UX 用例尚未实现，不列为通过。


| DP-02 需求/门禁贡献 | 源码（Core target 内） | 自动验证 |
| --- | --- | --- |
| F-002/F-004，G-02 | DomainModels.swift、StateReducer.swift | DomainStateTests：独立证据、解析/所有权失败、状态矩阵、启动期限 |
| F-005，G-02/G-10 | OperationCoordinator.swift | DomainOperationTests：10 次同动作合并、冲突忙碌、配置变化、跨服务、只读恢复 |
| F-004，G-04/G-10 合同 | DomainModels.swift、ServiceContracts.swift | 授权 DTO 的 action/有效期/nonce 约束；真正 broker/所有权验证仍归 DP-05/06 |
| F-008，G-03/G-08 | ConfigurationModels.swift、ConfigurationValidation.swift、ConfigurationCodec.swift | ConfigSchemaTests：严格 YAML/schema、受限输入、token/URL、安全约束、digest |
| F-009，G-10 | ServiceContracts.swift ManagedWebPolicy | DomainStateTests：仅当前定义的已验证 Running 可取 loopback URL |

[DP-02 evidence](evidence/DP-02/verification.json) 包含上述文件的实际行号与内容 SHA-256。Yams 与 CYaml notices 随 App Resources 打包；源码版本固定在两个 Package.resolved 中。

| DP-03 需求/门禁贡献 | 源码（Core target 内） | 自动验证 |
| --- | --- | --- |
| F-002/F-009，G-03/G-09 | ToolLocator.swift、PathResolver.swift、CommandPolicy.swift | ToolLocatorTests：7 项工具/路径/环境/授权身份负向与字面参数 |
| F-002，G-03/G-07 | ProcessExecutor.swift、ServiceContracts.swift | ProcessExecutorTests：10 项真实有限 helper、双流/截断/取消/监督/后代/FD |
| F-010，G-09/G-12 | DiagnosticRedactor.swift、OperationJournal.swift | RedactionTests：14 项脱敏/权限/链接/轮转/截断；全部入口在落盘前脱敏 |
| 用户菜单栏空间约束 | Apps/MacDevPilot/MacDevPilotApp.swift | Image-only label、Release 通用包构建/签名/启动；实际点击仍属 DP-01 待验 |

[DP-03 evidence](evidence/DP-03/verification.json) 记录源码行/hash、全量 60 tests、四组合构建、独立复核和分开存放的新包。退出码不替代服务状态，`requiresReprobe` 仅为消费者提示；复探接线由服务 adapter 任务完成。

| DP-04 需求/门禁贡献 | 源码（Core target 内） | 自动验证 |
| --- | --- | --- |
| F-002，G-02/G-09 | ColimaAdapter.swift `ColimaListParser`、`ColimaStatusParser`、`ColimaProfileName` | ColimaAdapterTests：NDJSON/数组、坏数据、未知状态、重复/外部 profile 和完整 status 字段 |
| F-003，G-02/G-10 | ColimaAdapter.swift `ColimaAdapter`、`ColimaProfileLocks` | ColimaAdapterTests：不同 profile 并行、结构化 start/stop/restart、零退出码后复探、timeout/cancel 失败封闭 |
| F-002/F-003，G-09 | ColimaAdapter.swift `discover`/`probe` 错误映射 | ColimaAdapterTests：工具缺失 NotInstalled、非零 discover typed failure、坏 JSON Unknown |

[DP-04 evidence](evidence/DP-04/verification.json)记录 72 tests/7 suites、Colima 12/12、四组合构建和独立复核。真实 Colima 生命周期与外部工作区仍需后续授权验收，不能由 fake executor 证据替代。


| DP-05 局部贡献（非完整门禁） | 源码 | 验证 |
| --- | --- | --- |
| X-AUTH-01 内存授权核心 | LaunchAuthorizationBroker.swift | 13 tests：peer、nonce、实例、配置撤销、原子消费和等待期间失效；未覆盖真实 IPC/spawn |
| G-02/G-04 只读证据与失败封闭 | TmuxProcessAdapter.swift | 14 tests：严格 ID/name、坏/部分输出 Unknown、外部不认领、生命周期零执行 |
| G-03/G-05 命令边界 | scripts/verify-tmux-argv.py；Tests/Fixtures/Runner/argv_fixture.py | 独立 socket 9 checks：实际 argv、pane PID、重复/前缀、分号解释和自然清理 |
| DP-03 验证回归 | ProcessExecutor.swift；PathResolver.swift | 执行器 10 tests 内新增逐次 pipe FD 检查；工具/路径 8 tests 含编码 NUL/字面百分号 |

[当前切片证据](evidence/DP-05/verification.json)记录最终 100 tests、四组合构建及独立复核。Runner 生命周期、持久所有权、health transport、退出/恢复仍待 DP-06/DP-08 前置完成后实现。DP-05 保持 in_progress。

## 两项可用维护功能（ADR-006）

| 用户需求 | 源码 | 验证 |
| --- | --- | --- |
| Colima default 状态与启动 | ColimaMaintenance.swift、ColimaAdapter.swift | 首次空列表、缺工具、字段类型、运行时跳过、重复启动合并、完成后复探 |
| dsh 现有服务状态 | DshStatusMonitor.swift、LoopbackHTTPProbe.swift | 精确会话、完整 lsof 字段、独立观测、HEAD/401/405、禁止重定向、无正文、取消与超时 |
| 可见时刷新与明确用户动作 | ServiceDashboardModel.swift | 初始化不执行、刷新合并、取消/重开、启动独立于菜单生命周期、错误状态 |
| 工作目录与可靠配方 | DshLaunchRecipe、App SettingsView | 绝对 patch 路径、引号和控制字符、失败即停止的 cd/unset 链、非执行偏好 |
| 用户参考图要求的紧凑原生界面 | App ServiceMenuView、SettingsView、Info.plist | 真实 SwiftUI 浅/深色离屏预览、四组合编译；实际菜单点击另验 |

Core 全量 **144 tests / 14 suites** 通过。真实只读运行时 smoke 读到 Colima Running、dsh 会话与 TCP 监听存在、HTTP 401；独立 bundle 中携带生产 ATS 配置的 HEAD 检查返回 200。未启动/停止真实服务，未读取日志/token。此功能切片不补签完整 DP-05/06/08 或 G-01～G-12 门禁。


## 已知服务启停、设置与自启配置（ADR-007）

| 用户需求 | 源码 | 验证 |
| --- | --- | --- |
| Colima 启动/停止 | ColimaMaintenance.swift、ServiceDashboardModel.swift | 已达目标状态幂等、重复操作防护、错误反馈与复探 |
| dsh 固定模板启动 | DshLifecycleController.swift、DshLifecycleModels.swift | 干净环境、精确 argv、目录/补丁/工具验证、端口和会话冲突；隔离真实 tmux 生命周期 |
| dsh 精确确认停止 | NativeProcessInspector.swift、DshLifecycleController.swift | 单次限时确认、PID/start/UID/cwd/前台组/listener 父链与文件身份复验；共享/attached/未知目标拒绝；旁路会话保留 |
| 设置可打开和复用 | SettingsWindowController.swift、ServiceMenuView.swift | 独立 fake-backed App 实际窗口检查与 Stop/Cancel 原生按钮检查；菜单栏点击仍另验 |
| 登录启动 | SystemLoginItemController、LoginItemModel.swift | fake 状态/批准/失败/重复请求；生产使用 SMAppService，未注册真实登录项 |
| 组件选择与服务自启 | MaintenancePreferences.swift、ServiceDashboardModel.swift、MacDevPilotApp.swift | 默认关闭自启、持久化/无效数据保护、全部隐藏、启动只执行一次、刷新/取消竞态 |
| 受控用户工具发现 | LocalMaintenanceRuntime | HOME/NVM 有界目录扫描、排除链接/非稳定版本、PATH 一致性；本机只读确认既有 dsh 可准备 Stop |

全量 Core **196 tests / 20 suites**、定向 **100 tests / 11 suites** 通过。真实现有 dsh 仅执行只读 `prepareStop`，结果 ready，未提交停止。最新构建、UI 和安装结果见 [Lifecycle evidence](evidence/Lifecycle/verification.json)。此范围不补签通用 Runner/IPC、DP-05/06/08 或全部产品门禁。
