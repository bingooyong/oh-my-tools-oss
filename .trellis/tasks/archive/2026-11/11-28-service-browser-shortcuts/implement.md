# Implementation

1. Core 端口/网页入口投影及针对性测试：真实端口、多个端口、默认端口、IPv6、health 路径、非法 URL 与 Colima。
2. App 控制层及卡片行；确保新源文件被 Xcode 与所有原生编译 harness 引用。
3. 隔离原生 harness 验证实际按钮动作目标、失败文案和禁止分支，不启动真实浏览器/服务。检查 light/dark 截图。
4. 运行 Core 全量、严格格式、Debug/Release universal、现有 native settings harness 与 bundle/helper 检查；独立 trellis-check 审查并修复问题。
5. 更新 catalog 规范、使用说明、HANDOFF 与任务验收记录。仅提交本次明确路径，保留既有未提交资料。

命令使用 `apps/mac-devpilot/scripts/record-command.py` 保存 UTC/退出状态；Core 使用既有 Xcode SwiftPM 测试方式；build-app.sh 负责 universal 构建。记录真实 UI/硬件与浏览器端到端验证限制，不以 mock 通过宣称真实 Chrome 已打开。
