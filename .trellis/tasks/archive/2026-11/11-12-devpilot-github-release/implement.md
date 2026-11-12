# 发布执行

- [x] 用户批准任务创建、合并、推送和发布；检查分支、工具与远端现有标签。
- [x] 核对待提交文件范围与敏感内容，记录原HEAD与已验收产物源码对应。
- [x] 实现通用发布打包脚本、独立tag workflow和发布说明；独立检查。
- [x] 本地脚本校验、包内容/schema/signature/hash检查；复用已通过的Core462/44与最终Debug/Release证据，CI在发布提交重跑。
- [x] scoped提交、快进合并main、推送main及mac-devpilot-v0.1.0（443fd12）。
- [x] 核对托管运行因billing/额度零步骤拒绝启动；精确干净tag本地Core462/44和双架构Release/DMG通过，7附件下载及服务端hash一致，正式发布。
- [x] 发布证据、HANDOFF/spec已更新；任务归档与session提交随后推送。
