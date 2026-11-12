# 服务路由设计

冻结合同：../11-10-devpilot-ports/research/contracts.md §C；父DP-06设计。

PortServiceStopRouter仅调用共享ServiceDashboardModel预留/准备/提交/释放接口，Dashboard的卡片canStart/canStop、startup、refresh均检查同一预留状态。Ports内层确认只保留在router，不写卡片pendingDshStop。锁以随机token校验，拒绝跨入口伪造/替换；公开token本身不授予进程权限。

外层private proof绑定目标native stamp、DshVerifiedAssociation.signature/config、affectedPIDs/identities、每个影响PID的fresh全端点、inner DshStopConfirmation、policy revision和30s期限。确认展示全端点（不受页面过滤影响）。每次确认consume，重新采集，写意图，freshSnapshot再次采集和策略/配置/关联复核，调用dashboard的同controller stop。所有退出释放预留；cancel不调用stop。结果存储异常不重发。

协议与PortActionConfirmation/Result复用普通动作DTO，但proof存储独立。一般结束开关不作为serviceStop权限；Ports.enabled/配置有效和protectedPorts仍适用。force不提供。

生产metadata/scan必须离开MainActor执行；UI桥仅持锁/发布状态。最终dsh实际发送由既有controller完成，不改其授权规则。
