# Execution

1. 检查全部dirty资料、远端tag/main、GitHub认证与workflow；审阅Qoder/CRM资料并按用户授权提交全部内容。
2. trellis-implement仅更新App0.1.1/build2与版本文案/发布notes；trellis-check独立核验发布元数据和workflow。
3. 清理任务内未提交内容，通过正常commit/main整合；创建不可变新tag并push，观察GitHub jobs实际结果。
4. 取得准确tag验证构建和8附件；必要时执行既有明确fallback。验证远端digest及下载哈希后才计发布完成。
5. 备份并正常替换/启动已验证App，核对进程/bundle/prefs/support数据及服务继续运行；保存sanitized证据。
6. 更新HANDOFF、release docs与验收记录，提交并推送记录，归档任务、记录journal。

Checks: Core532基线及本tag全量复测、Swift6、universal Release、签名/helper拒绝、package-release只读DMG/checksum、远端下载checksum、配置与偏好快照比较。GitHub/Intel/实际UI状态独立记录，不提升为未证明PASS。
