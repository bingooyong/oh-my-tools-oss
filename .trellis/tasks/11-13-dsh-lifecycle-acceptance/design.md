# 设计及边界

最小行为差距：已有启停核心和严格信任/所有权验证，但未信任服务隐藏启动入口；菜单配置跳转不携带服务ID；设置页缺少启停入口，用户不能完成就近操作。

复用 ServiceCatalogModel.start / prepareStop / confirmStop / cancelStop / approve 与现有 ServiceStopConfirmationOverlay。保持所有运行时授权边界，不增加通用Shell或放宽停止证明。

菜单对未信任服务显示“启动…”，导航调用传递稳定服务ID。SettingsWindowController 持有同一 ServicesSettingsEditor 和导航状态，定位服务并切换Services页，保留其他服务草稿和现有窗口复用。服务详情增加当前状态/说明、刷新及Start/Stop；脏草稿/禁用/只读/忙时按契约阻止动作。确认使用同窗口覆盖层，绑定发起表面和目标；导航/关闭/配置变化取消陈旧确认。

预计修改 ServiceMenuView.swift、ServicesSettingsView.swift、SettingsWindowController.swift、MacDevPilotApp.swift 及原生设置Harness；必要的模型小改仅用于可靠导航/单一确认所有者，须有回归。UI变更适用于所有服务，dsh只是当前验收实例。

本机验收由主会话经真实UI发起，独立CLI只读核验session/PID/端口/HTTP状态；不以手动终端启动代替App启动。配置审查只输出已知字段是否匹配，不记录argv/env/token/log内容。旧App/config/偏好私有备份；安装时正常退出旧App。

## 实际验收发现的启动诊断缺口

第一轮实际Start成功、取消Stop保持、确认Stop释放均通过；App重开后的第二次Start实际创建会话并监听3080，但返回笼统失败。手动刷新后HTTP401被正确识别，旧失败文案仍在。现有LocalServiceCatalogRuntime丢弃DshLifecycleError，不能据此认定具体根因。先保留类型化失败信息与安全说明，再真实复现；任何启动等待重试调整必须有确定错误/独立回归证据，不得降低新创建pane/server/进程身份核验。


## 现场诊断的进一步证据

只保留通用错误码后，真实重启返回 `unsafeSession`。增加不改变验证条件的固定阶段码后，下一次返回 `unsafeStartFinalRecheck`：初始pane/root/listener/ancestry/group检查已通过，最终再次读取进程/组时失败。当前稳定根进程通过libproc分类为受控Node而非外部standalone pnpm。正在确认原生错误子类；尚未授权放宽校验，修复需保持单次创建、原始deadline、原始pane/server/root出生身份及最终完整证明。禁止重试错UID/cwd/executable/ancestor等策略失败，Stop仍立即拒绝变化。


## 有界启动稳定核验修复

后续真实Start又返回identityChanged，同时已启动服务持续响应。无需遍历所有失败时序；代码已明确在首次监听出现后马上进行多次非原子复核，任何瞬态都提前结束等待。修复局限于Start的最终复核阶段：初始完整策略验证通过后，如果附属进程/组/socket快照发生变化，或已经验证的附属进程通过独立原生证据确实退出，则丢弃整份快照，在原始deadline内重新获取完整证明。不能把所有unsafeSession/queryFailed/native unavailable笼统重试。未证明已退出的权限/可见性/cwd问题继续拒绝。

每次重试绑定最初创建的pane、完整server记录与root PID/UID/parent/出生时间，不得重认领替代进程。每轮要求safeLayout、未dead；最终仍须完整允许的执行文件、cwd、terminal、祖先、监听和组证明通过。仅提交一次new-session，不自动清理/强杀，不重置deadline。Stop和association维持原有fail-fast行为。删除仅用于定位且无最终支持价值的临时公开阶段枚举，保留固定安全错误说明。

回归必须覆盖附属进程退出、组/socket变化后稳定、持续不稳定超时、root/server/pane替换、权限或仍活着的不可见进程拒绝，以及零重复创建/清理。
