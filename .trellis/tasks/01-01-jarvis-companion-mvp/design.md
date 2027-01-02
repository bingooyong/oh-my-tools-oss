# 设计边界
JEV 判定与代价见 PRD §9。Swift 宿主唯一拥有 SQLite、会话污点、凭据和生命周期。网关改动限 WorkflowContracts、GatewayContracts、GatewayTransport、GatewayTLSTransport、GatewayHTTPReader 及其调用点，复用现有连接校验。独立 Companion 文件承载风险、调度、封包、人设、记忆和决策。App 在 Settings、QuickCommand、菜单栏和组合根注入，可选回调保护独立 harness。通过现有网关回归和独立 UI 回归校验兼容性。
