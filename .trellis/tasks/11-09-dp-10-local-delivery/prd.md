# DP-10 本地应用交付与条件发布

## 目标

先交付本地可运行 .app、构建/诊断指南；签名、公证和 DMG 作为显式条件分发项。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：本地交付, 条件分发。
- 前置依赖：DP-09。依赖验收完成后方可实施；父子链接不是执行排序。
- 贡献门禁证据：G-01, G-10, G-12。
- 既有核心用例：以本任务 Given/When/Then 验收。
- 本轮状态：planning，尚未执行本机审计、产品实现或测试。

## 可观察验收标准

- [ ] **Given** 本地包已生成；**When** 在目标 Mac 启动并诊断；**Then** 菜单栏、helper、配置和 Quit 符合门禁；签名方式真实记录。
- [ ] **Given** 没有签名材料/外部发布授权；**When** 运行本地交付流程；**Then** 仍能验证本地包；公证/上传项 BLOCKED，不调用远端服务或 push/tag。
- [ ] **Given** 需要回滚版本；**When** 按 README 操作；**Then** 保留用户 config/state/log，不结束未知服务。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。
