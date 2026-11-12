# PORT-08 技术设计

遵循父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/design.md` 与原生视觉 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/ui-design.md`；所有新增名称均为拟议合同。

## 责任文件/扩展点

- PortsPreferences.swift（拟新增或namespaced扩展）
- MaintenancePreferences.swift（仅必要接线）
- OperationJournal.swift（保留策略接口）

除注明相对App路径外，Core源码位于 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`，测试位于同package的 `Tests/DevPilotCoreTests/`。禁止按原草案的未来Sources/Infrastructure路径另建未入target模块。

## 关键约束

完整身份与可见性分离，展示缓存不能授权动作；已知服务核验失败禁止通用终止兜底。真实读取前后复查identity，失败保留typed原因。跨任务共享类型由PORT-02冻结，冲突向主会话报告；Xcode仅UI owner编辑。

## 回退

保留旧服务/偏好与只读功能；关闭新能力不清理用户数据和外部进程。仅回收本次fixture拥有且实时身份匹配的资源。


存储已冻结：单一 `devpilot.ports.preferences` Data(JSON)值，schemaVersion/settings/recoveryBackup envelope，defaults.enableTermination=false。严格字段/范围、invalid load零写入、内嵌binary-plist-base64原值备份、显式恢复顺序和64KiB上限见父research/contracts.md §B；不增第二个备份键、不伪称跨键原子性。
