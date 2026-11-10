# DP-06 TCP 监听识别与安全终止

## 目标

可靠显示 TCP listener 与进程身份，并将信号限制在再次核验且已确认的目标。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：F-006, F-007。
- 前置依赖：DP-03。依赖验收完成后方可实施；父子链接不是执行排序。
- 贡献门禁证据：G-04, G-06, G-07。
- 既有核心用例：T-PORT-01, T-PORT-02, T-PORT-03, T-PORT-04。
- 本轮状态：planning，尚未执行本机审计、产品实现或测试。

## 可观察验收标准

- [ ] **Given** 同 PID 多端口、同端口多 IPv4/IPv6 listener；**When** 扫描与选中进程；**Then** 保留独立 listener 并汇总所有受影响端口，信号最多一次。
- [ ] **Given** 确认后任一身份字段变化或无权限；**When** 发信号前再次查询；**Then** 失败封闭，signal sender 调用次数为零。
- [ ] **Given** TERM 后仍监听或 PID 已重用；**When** 请求升级终止；**Then** 默认禁用 KILL；启用仍须新确认和新指纹验证，重生明确标注。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。
