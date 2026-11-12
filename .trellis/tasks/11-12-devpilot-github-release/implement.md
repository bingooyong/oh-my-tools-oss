# 发布执行

- [x] 用户批准任务创建、合并、推送和发布；检查分支、工具与远端现有标签。
- [x] 核对待提交文件范围与敏感内容，记录原HEAD与已验收产物源码对应。
- [x] 实现通用发布打包脚本、独立tag workflow和发布说明；独立检查。
- [x] 本地脚本校验、包内容/schema/signature/hash检查；复用已通过的Core462/44与最终Debug/Release证据，CI在发布提交重跑。
- [ ] scoped提交、合并main、推送main及独立tag。
- [ ] 等待GitHub测试/构建/Release完成，核对tag/main提交和下载附件checksum；必要时诊断修复。
- [ ] 更新发布证据、HANDOFF/spec和Trellis状态，给出Release链接。
