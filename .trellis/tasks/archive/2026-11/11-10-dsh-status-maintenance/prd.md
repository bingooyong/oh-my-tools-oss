# dsh 现有服务状态

现有dshweb、3080监听、HTTP响应独立刷新；维护工作目录和用户给出的参数说明。

用户2026-11-10明确要求规划并实现。保留菜单栏仅图标。

## 验收
- [x] 菜单展示真实数据并可手动刷新，最近更新时间可见。
- [x] 正常、缺工具、未知/失败、进行中状态可区分，测试覆盖。
- [x] 具体行为见 design.md；无自动启动，dsh 不自动接管或终止。
- [x] 两个功能在同一可运行App中，完整构建、单元测试、打包、review证据齐全。

## 完成证据

2026-11-10：Core 144 tests/14 suites；定向56/6；Debug/Release×arm64/x86_64；UITests仅编译；bundle、真实只读状态、独立ATS探测、通用包签名校验、4张离屏预览及独立review通过。

证据：`apps/mac-devpilot/docs/evidence/Maintenance/verification.json`。菜单仅图标；新包已作为本地交付启动（PID4754），旧包保留。原生菜单点击/VoiceOver/Intel实机未验；完整DP05等未完成。
