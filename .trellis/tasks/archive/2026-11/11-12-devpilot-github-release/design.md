# 发布设计

复用 build-app.sh（Release universal + ad-hoc签名）、smoke.py 和 Core tests。新增固定 Mac DevPilot 发布打包脚本，仅读构建产物及四份随包文档；源目录不得包含用户 config/trust/ownership/log/rollback。通过显式清单生成DMG和SHA256SUMS，记录Git提交并验证包内签名/架构/内容。不新增依赖。

新增独立 mac-devpilot-release.yml，以 mac-devpilot-v* tag触发；限制 contents权限、设置并发避免相同tag竞争；检查tag版本与Info.plist一致，构建/校验后上传Artifacts并发布Release，不修改ToolDock v*流程，不覆盖已有正式Release资产。main推送继续原生CI。

先检查并提交此前已授权功能与Trellis记录，再提交本次发布脚本/说明。远端main未分叉则fast-forward；分叉在隔离工作树合并并验证。用户明确授权push和Release，无额外确认；禁止force-push/移动已发布tag。若CI因基础环境失败，在main修复并用未发布标签或手动工作流重试，保留失败证据。Developer ID与公证未配置，不索取或读取凭据。

2026-11-12发现GitHub之前的jobs因账号付款/消费额度被拒绝启动。仍触发本次工作流记录实际结果；如相同问题继续，从准确干净标签本地重跑Core/build/package并验证下载附件后发布，Release明确local build，hosted CI unavailable，仓库保持private。
