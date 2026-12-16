# Mac DevPilot 剪贴板 P1 验收

2026-12-16，基线 f0a9c23，实施 c70df0e。macOS 27.3 arm64、Swift 6.4.2，最低部署版本 macOS 14。使用临时库、独立偏好、假板与具名板、合成图文。Orca 运行 run_d5f2cef93aac，四路实现后独立复核并复测。

## 分阶段结果

1. 收藏与固定独立。自定义分组支持创建、改名与解散，标签与备注参与全库检索。首次保存整理信息时按保留策略升级为 v4/v5。实测旧库、去重、成员变更、跨页筛选和重启。分组编辑时确认成员集，失焦或会话关闭后撤下编辑页。离屏夹具覆盖模拟输入法组词、Escape、Return 及 Command-1。
2. `.dpclip` 以独立盐派生密钥、AES-GCM 分帧认证并以新文件独占发布。合并保留本机重复内容，替换前核对已保存集合，始终保留会话。覆盖密码错误、损坏、重排、截断、并发导出、配额回滚、旧库敏感记录显式同意。设置页持有并在离开时取消任务，写入调度夹具覆盖提交前后取消。实际导入预览在内存中持有解密记录，大备份内存峰值待测。
3. 本机 Vision 对合成中英文 PNG 完成实际单图、批量与自动识别。支持查看、清除、取消和按文字找回原图。自动识别默认关闭。串行准入在读取图片前完成，写回前核对原身份，取消后拦截过期提示。覆盖空白、超长、敏感文字拒收，原 PNG 恢复一致。

## 回归结果

- 8 套剪贴板 Core 共 83 项通过。49,999 条压力库含 160 MiB 图片，开库 1384 ms，100 条分页 P95 0.531 ms，尾部搜索 127.72 ms。
- 原生采集与联调 106 项、预览 39 项、Carbon 48 项通过。Carbon 使用独占注册和定向事件。设置窗口 34 个合成预览，7 个具名剪贴板断言通过。11 个 V2.1 剪贴板场景截图生成及尺寸校验通过。
- arm64 Debug 构建和 15 个 Swift 文件严格格式检查退出 0。现场验证仍包括实际文件对话框逐项操作、实体输入法、跨应用物理快捷键、VoiceOver、Intel 以及真实 macOS 14。截图未作逐像素批准。

## 本地收据

命令、UTC 和退出码保存在 `apps/mac-devpilot/build/evidence/clipboard-p1/`。独立复核文件对应修正前工作树。复现入口见 [测试说明](../../../../../apps/mac-devpilot/Tests/README.md)，行为约束见 [资料库规范](../../../../spec/mac-devpilot/native/clipboard-library.md)。

| 文件 | SHA-256 |
| --- | --- |
| `core-final.log` | `efdaafd3f18e4b1932e510511a7c30ccaaa40986cb84620c55046b034eaaf11f` |
| `sampler-final.log` | `be14a816d799a8b56a1b3da3df111ece802766aaac8c4a6fa4129ebfafc15b18` |
| `preview-final.log` | `d23c6942c955fafbf61dd2fec0923027c659f88efdba8677cefda7d4fa3888bd` |
| `hotkey-final.log` | `7c27985f34d9b9364c270e38d992f7a01f69ea4a0b522abae1ec20247984feff` |
| `settings-final.log` | `f48f1fe1cc826a512cc1b040aef7a040c37ae183d91e08ad454c875f8343e27f` |
| `visual-final.log` | `b38314fbbb4278fc80fc85778ecd884d763d89630bcb4441cf6551e8287b8fbc` |
| `final-visual/provenance.json` | `8b740dc0a35d6cf0f308127a5e6bc40a02ca5ec7e593db9c5931c3f3ac945b95` |
| `debug-final.log` | `9976f7dab77404eb8c37aa2836ac87e11f2d9fa17ca1bcbc5e6072938601e118` |
| `lint-final.log` | `66ac4b2ba466ca3b0a70e3b48a87627a949f8e34f321a2cb054625d48603953a` |
| `independent.md` | `8a337af38093b26f500cd239d9dfa4c89a9a1f65f39508ea8a98f4cbe0c4d87e` |
| `panel/review-fixes/report.md` | `c40631b7e2f9110fd0cf79ab39a7d91cb543f49ccce930b49e89c6d6ccc0ab1d` |
| `settings/review-report.md` | `e905aa7579dc5a7b71cd663060ec4ebc2c641be24393a75fcfecfbc60f873bb9` |
| `archive/verification-findings-2-4.md` | `ef36673e8696654cd0a4acdec199751d25f9b856797255264a4b0a9c18529e6f` |
