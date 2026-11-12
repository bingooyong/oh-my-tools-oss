# 配置与UI现状审计

2026-11-11，只读源码。路径相对仓库根；行号是本轮快照。

| 已存在能力或缺口 | 源码证据 |
| --- | --- |
| services[]和两个强类型服务配置 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationModels.swift:249、284、346 |
| YAML大小/复杂度/alias/anchor与强类型校验 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationCodec.swift:5 |
| 唯一ID/实例身份、argv/env/path/端口/loopback和安全校验 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigurationValidation.swift:3、40、175 |
| 通用ServiceAdapter合同，配置/快照/执行摘要分离 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceContracts.swift:13；DomainModels.swift:7、87、127、150（同Core目录） |
| 专用show/autostart/dsh目录与skipBuild偏好 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/MaintenancePreferences.swift:5、123 |
| dsh专用顶层tab和表单 | apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:88、132、210、235 |
| 双服务Dashboard和固定runtime构造 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceDashboardModel.swift:6、398、474；apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:62 |
| 通用tmux仅支持refresh/details，生命周期拒绝 | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/TmuxProcessAdapter.swift:89、141 |
| 当前可用dsh生命周期依赖固定配方/session/port | apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DshLifecycleController.swift:5；DshLifecycleModels.swift:3 |
| 原PRD已要求新增配置无需编译，新增机制用Adapter | docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md:40、200 |

当前两条路径互不贯通：

- YAML → ConfigurationCodec → DevPilotConfiguration.services：领域基础，尚未成为生产配置来源。
- MaintenancePreferences → LocalMaintenanceRuntime → 双服务Dashboard → 专用Settings/Menu：当前真实产品路径。

新增**同一种驱动的实例**不需要新增ServiceKind；当前障碍在生产注册和专用UI。只有新增管理机制才扩展驱动/类型。不能把“给settings改名”当作解决双配置模型，也不能因通用DTO已存在宣称通用Runner已有真实启动能力。
