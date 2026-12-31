# DP-06 技术设计

## 模块与边界

lsof 字段是否足以区分 FD/address family 必须在 macOS 验证，可扩展字段或系统 API。查询失败不得等同空列表。身份不足拒绝动作；托管端口优先走 Stop Service。检查与发信号仍有微小 TOCTOU 窗口，文档如实说明。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
现有生产源码根为 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`，测试根为同package的 `Tests/DevPilotCoreTests/`。原稿的Sources/Infrastructure/Security路径已纠正。复用 `ServiceContracts.swift` 的ProcessIdentity/PortListener/ConfirmationProof；拟新增SafeProcessTerminator.swift/ProcessProtectionPolicy.swift，在现有OperationJournal中兼容扩展typed端口审计。不要另建同名ProcessIdentity或重写执行器。

监听/scan由PORT-02/03交付，详情身份底层由PORT-04负责，服务关联由PORT-05负责；本任务拥有策略、proof消费、信号、结果归约和审计接线。现有dsh NativeProcessInspector的terminal proof不得为通用详情而放宽。

## 依赖与失败语义

前置：DP-03及新Ports的PORT-03/04/05/08。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

关闭终止入口、保留只读扫描；只回收本次测试创建且身份未变的资源。

## 保护进程分类器

ProcessProtectionPolicy 独立于 View/信号实现。拒绝 PID<=1、当前 App/控制进程、不同 UID、身份不完整；拒绝 realpath 位于受保护系统目录（至少 /System/Library、/usr/libexec）的关键服务和已核验的系统服务标识。不能仅用可伪造进程名判断允许。
分类输出 protected/unprotected/unknown 及原因；unknown 不可终止。测试 fixtures 覆盖当前 App、同 UID 系统路径、其他 UID、路径不可见、伪装名字、普通用户测试 helper；安全允许用例必须显式可证明。运行中的服务 Runner 走管理器 Stop，通用端口面板不绕过此路由。
X-PROTECT-01 验证拒绝分支信号调用为零；集成只使用测试 helper，不向真实系统进程发送信号。


## Ports统一状态机与平台门禁

以 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/design.md` §7为本次实施合同：fresh目标和全部端点→policy→用户确认→单次消费→fresh复查→完整append意图→检查取消→第二次fresh复查→同步正PID SIGTERM（最后native stamp与signal间无await）→等待/复探→结果审计。保留正PID和精确身份，无组信号、无批量、无自动KILL。真实/有效UID不一致、当前App祖先与未知元数据拒绝。

macOS14未证明公开原子身份绑定signal；`proc_signal_with_audittoken`在当前SDK存在不代表最低部署系统可用，也未建立任意listener的可信token获取途径。禁止copy私有proc flavors。force capability需独立研究/fixture门禁，未通过时即使allowForceKill=true也拒绝。普通TERM残余TOCTOU明确记录。

同一个scope查询不会替换全局inventory；所有动作需fresh target证据；重生/仍占用与原目标退出分开报告。OperationJournal扩展有界结构化ports/pid/identityDigest/duration字段，不能把元数据塞stdout或伪造服务ID。


审计提交精确定义见Ports research/contracts.md §C：完整write返回，不宣称fsync/断电durable。服务Stop由共享router记录typed意图/拒绝/结果，外层proof绑定socket+association/config+内层Dsh确认；意图失败零service action。旧OperationDiagnosticEvent兼容，终止结果write失败从不重发。
