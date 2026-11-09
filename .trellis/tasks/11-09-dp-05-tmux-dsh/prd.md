# DP-05 Runner、tmux 所有权与 dsh 生命周期

## 目标

以启动记录和实时身份双重证明管理 tmux 服务，并结合端口与 HTTP 判定健康。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：F-004, F-005, F-009。
- 前置依赖：DP-03, DP-06, DP-08。依赖验收完成后方可实施；父子链接不是执行排序。
- 门禁：G-02, G-03, G-04, G-05, G-09, G-10。
- 既有核心用例：T-DSH-01, T-DSH-02, T-DSH-03, T-DSH-04, T-DSH-05, T-DSH-06, T-DSH-07。
- 本轮状态：planning，尚未执行本机审计、产品实现或测试。

## 可观察验收标准

- [ ] **Given** 外部 listener 或同名/前缀相似 session 存在；**When** 请求启动或停止；**Then** 拒绝接管/覆盖/发信号；隔离测试中的外部替身保持存活。
- [ ] **Given** session、PID/端口和 HTTP 证据不一致；**When** 启动后探测；**Then** 只在全部匹配时 Running；HTTP 500 为 Unhealthy，归属不明为 External/Unknown。
- [ ] **Given** 旧 state.json 或身份变化且 App 重启/退出；**When** 恢复或停止；**Then** 重新核验，不能凭旧文件认领；退出不杀用户 dsh/Colima；残留端口不冒充已停止。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。
