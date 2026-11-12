# PORT-04 技术设计

遵循父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/design.md` 与原生视觉 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/ui-design.md`；所有新增名称均为拟议合同。

## 责任文件/扩展点

- NativeProcessInspector.swift（提取底层读取时保留dsh合同）
- ProcessDetailsProvider.swift（拟新增）
- ProcessArgumentRedactor.swift（拟新增）

除注明相对App路径外，Core源码位于 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`，测试位于同package的 `Tests/DevPilotCoreTests/`。禁止按原草案的未来Sources/Infrastructure路径另建未入target模块。

## 关键约束

完整身份与可见性分离，展示缓存不能授权动作；已知服务核验失败禁止通用终止兜底。真实读取前后复查identity，失败保留typed原因。跨任务共享类型由PORT-02冻结，冲突向主会话报告；Xcode仅UI owner编辑。

参数详情采用保守的数量展示：`KERN_PROCARGS2` 的 NUL padding 与空 `argv[0]` 不能可靠区分，逐项读取可能越过实际 argv 进入环境区。因此仅读取 native Int32 `argc` 头，接受 1–128 项，其余字节完全不解析；所有参数（包括原先允许展示的参数名）统一显示 `[已隐藏]`。64 KiB 内核返回缓冲区可能含环境字节，只在本次调用的有界存储中暂存，退出前清零，不进入模型、缓存、日志或审计。显式展开和前后身份校验保持不变；展示的是内核报告的数量，不声称已解析或验证参数字符串。

## 回退

保留旧服务/偏好与只读功能；关闭新能力不清理用户数据和外部进程。仅回收本次fixture拥有且实时身份匹配的资源。
