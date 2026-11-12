# Mac DevPilot GitHub release

用户已授权：合并到 main、推送并构建 GitHub Release；同时同意创建发布任务并继续。无需再次询问这些动作。

交付：提交此前完整验收的 Ports、图标、通用服务目录及文档；保留无关改动；main 与 origin/main 对齐；独立 Mac DevPilot v0.1.0 标签和已发布 GitHub Release（保留仓库私有可见性），包含 GitHub Actions 构建的 arm64+x86_64 DMG、独立 AI 配置提示词、安装说明、示例和校验和。应用仍本地 ad-hoc，明确未 Developer ID 签名/公证，不触碰用户服务或安装偏好。

验收：新增发布脚本/workflow审查通过；工作流在所发布提交上执行测试、双架构构建、bundle/helper/DMG校验；远端 main 和 tag 可核对，Release 附件可下载且 checksum一致。已有通用仓库 web/rust CI 若失败，明确诊断和记录，不宣称绿灯。版本使用 mac-devpilot-v0.1.0，避免 ToolDock 的 v* 流程。
