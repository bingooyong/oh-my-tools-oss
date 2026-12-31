# Mac DevPilot — 产品需求与规划边界

## 目标与用户价值

在 macOS 菜单栏两次点击内查看 Colima、dsh 和端口状态；通过可解释、可核验的本地动作管理服务，减少终端切换并避免误杀。

## 输入与已确认事实

权威输入均在 `docs/mac-devpilot/`：

1. `Mac-DevPilot-PRD-SDD-V1.0.md`：产品需求、技术架构、DP 任务、G 门禁和 T 用例。
2. `Mac-DevPilot-Codex-Trellis-Execution-Prompt.md`：执行与安全边界。
3. `Mac-DevPilot-Stitch-Design-Prompt.md`：视觉任务书；没有现成 Stitch 画板。
4. `devpilot.example.yaml`：配置实例；参数、路径和端口并非已验证运行事实。

冲突顺序：安全边界 > PRD/SDD > 验收门禁 > 视觉任务书 > 实现偏好，差异必须落 ADR。
仓库现有产品是 Vue/Tauri ToolDock，且有未提交的 2FA/converter 等工作。规划已建立；用户于 2026-11-09 要求 review and start，DP-00 已完成、DP-01 进入本地实施。

## P0 需求

- F-001：原生菜单栏、服务/端口视图、设置窗口与可访问状态。
- F-002/F-003：工具发现、多 profile Colima 状态与受控 start/stop/refresh；以实际复探决定结果。
- F-004/F-005：受管 tmux/dsh 启动、停止、重启、日志、打开 Web；session/PID/port/HTTP 分别验证，外部占用拒绝。
- F-006/F-007：TCP LISTEN（IPv4/IPv6）查询与安全单进程终止；权限不足和身份变化失败封闭。
- F-008：严格 YAML 配置、已知服务编辑、导入/可移植导出、迁移分派、热加载、备份、原子保存、未知版本只读；导入不自动执行。
- F-009：有界日志、错误详情、脱敏操作历史和诊断预览。
- F-010 的基础部分：GUI 工具路径覆盖、手动/可见时自动刷新；登录项注册为 P1。
- 默认不启动任何服务，退出不停止 dsh/Colima，崩溃恢复先只读协调。

## 不在本轮/MVP 内

前一轮完成规划；本次授权本地审计与实施。Stitch 生成、真实服务动作和外部发布不在本次已执行范围。
MVP 不含 F-011 通用 command 模板、登录启动、F-012～F-014 编排/额外适配器/CLI、远程服务、云依赖或提权。
不改 deepseek-harness 源码，不将用户示例绝对路径当所有机器默认值。

## 产品验收标准

- [ ] US-01～US-06、US-08 有对应可观察路径与证据；US-07 仅覆盖 P0 已知服务编辑，通用命令归 P1。
- [ ] G-01～G-12 逐项通过；18 个原始核心用例和补充安全负向用例都有执行证据。
- [ ] Debug/Release 双架构可编译；最低系统/实际架构的运行验证如实记录，不能用交叉编译代替实机。
- [ ] 原生界面覆盖加载、空、失败、未知和部分可见；键盘/VoiceOver、多屏边缘、明暗/紧凑版可用。
- [ ] 性能目标按目标 Mac 采样：缓存首屏 p95 <250ms、100 listener 扫描 p95 <2s、空闲 CPU <2%、10min 稳态内存 <120MB。
- [ ] 本地可运行 .app、Runner、示例配置、构建/诊断脚本、README 和证据账本齐全；条件分发另报。

有任何 P0 FAIL 则最终 FAIL；无 FAIL 但必需证据缺失则 BLOCKED。规划检查通过不等于产品通过。

## 本轮规划完成标准

- [x] 父任务及 DP-00～DP-10 均有 prd/design/implement 与有效 implement/check JSONL。
- [x] 依赖无环，每项有 Given/When/Then、测试方法、未来产物、回滚；门禁和原始用例不遗漏。
- [x] 规划阶段原始四份文档与既有工作树得到保护；当前已按后续 review and start 指令启动本地实施，真实服务动作仍未执行。

技术未知与风险集中见 `docs/mac-devpilot/TRELLIS-PLAN.md`；它们有负责 DP 任务，不需要为了完成本轮规划扩大产品范围。
