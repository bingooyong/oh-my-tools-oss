DevPilot 是 macOS 菜单栏服务管理工具；本版本独立于仓库中的 ToolDock（Vue/Tauri）。

- 统一“通用 / 服务 / 端口”设置，配置文件动态生成服务列表与编辑页面。
- 管理 Colima、DeepSeek Harness，以及配置添加的 Node/Python 后台服务；支持启动、健康状态、确认停止、菜单显示与逐服务自启。
- 查看端口监听与服务归属；普通进程结束默认关闭，通用托管服务从服务卡片停止。
- 菜单栏仅显示图标。附独立 AI 配置提示词、禁用示例 YAML、安装说明及 SHA-256 校验和。

下载 `MacDevPilot-0.1.0-macos-universal.dmg`，将 `MacDevPilot.app` 拖到 Applications。要求 macOS 14+；App 与 Runner 均含 Apple Silicon（arm64）和 Intel（x86_64）。tmux、Colima、Node/Python/pnpm 及项目依赖需另行安装。配置导入会替换整个目录，已有服务请先合并；详细步骤见 `INSTALL.md` 和 AI 提示词。

本版本为 **ad-hoc 签名，未 Developer ID 签名或 Apple 公证**。首次打开请参照安装说明。双架构编译不代表所有 Intel/macOS 14 实机或 VoiceOver 均已验收。

构建来源：从干净的 `mac-devpilot-v0.1.0` 标签（提交 `443fd12894fcea073e2ac4c8c0f536d2139f4448`）在本地重新运行 Swift 6 核心测试（462 项 / 44 套件通过）与 universal Release 构建，再通过签名、helper 拒绝、DMG 只读挂载、包内容和哈希检查。源码与产物信息见 `release-provenance.json`；下载后可运行 `shasum -a 256 -c SHA256SUMS.txt`。

GitHub Actions 因账号付款/消费额度限制未能启动任何步骤，本次附件由上述本地构建上传，**不声称托管 CI 通过**。独立云端发布流程已提交，账户限制解除后可用于后续版本：[本次工作流记录](https://github.com/bingooyong/oh-my-tools/actions/runs/43165362827)。

附件不包含用户配置、信任或所有权记录、业务日志、回退包及凭据。仓库可见性保持私有。

复测记录：首次完整测试中一个旧 Dashboard 并发测试超时；保持相同源码，两个参数场景定点重跑及完整 462 项重跑均通过。已保留失败与复测证据，未把偶发超时宣称为已修复。
