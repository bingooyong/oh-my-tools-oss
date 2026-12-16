# Mac DevPilot 剪贴板 P2 验收

2026-12-16，基线 `0fcd34e`，本地功能提交 `d442389`。macOS 27.3 arm64、Swift 6.4.2、Xcode 27.2。Orca `run_d5f2cef93aac` 分工实现 Core、面板和工作台，主控负责控制器与集成，另行独立审查。隔离偏好、临时库、假板与具名板仅使用合成内容。

## 分阶段结果

1. 纯文本粘贴支持选中文本与 OCR，队列按加入顺序保存最多 50 个条目标识及摘要。实测假投递拒绝、手动降级、写板及焦点变化、重试、待确认、过期、睡眠、删除与图片原字节恢复。新回归复现了面板关闭时清空队列仍会触发投递，补上关闭后队首复核，复跑通过。
2. 11 项本地转换支持预览和显式复制或粘贴。覆盖中英文、非法编码、64 KiB 输入输出边界、JSON 词法保留、解码后疑似凭据拦截和源记录保护。
3. 工作流使用显式授权与版本绑定。Bot 用独立单次草稿，编辑与更换目标需重新核对。工作流原文、组字、拒绝、取消、目标变化及模拟模型和网关均有隔离断言。现有生产网关缺少可信本机身份与禁止转发证明，提示后保留草稿。Apple 本机模型要求 macOS 26+ 和就绪设备，本机探针返回 `deviceNotEligible`。

独审五项已处理。网关提前拒绝，队列确认后再前进，⌘V 根据布局解析（US 与 Dvorak），Bot 在组字期间按下的点击无法触发核对，工作流提示指向实际「复制」按钮。

## 自动检查

| 范围 | 结果 |
| --- | --- |
| Core 剪贴板、工作流、网关与内置工具 | 14 套 167 项通过，含 12 项转换用例 |
| 原生采样与控制器 | 129 项通过，含关闭期间撤销队列 |
| 图片预览、Carbon | 分别通过 39、48 项。真实独占注册与定向回调 |
| `--clipboard-handoff-only` | 35 项通过，含模拟网关与注入的本机模型 |
| 离屏面板补测 | 36 项通过，含 560 × 360 页面、延迟读取、磁盘图片加载期间移除、失焦和重开。临时驱动位于 `races/` |
| 构建和静态检查 | arm64 Xcode Debug、Swift 6 macOS 14 编译目标、严格 swift-format、Python 语法、仓库内文档链接和 git diff --check 通过 |

## 首轮前台和设备边界

后续提交 `957cab9` 的 Settings 和 Alfred 完整窗口验收已通过，详见[回焦补验与设备结果](focus-acceptance.md)。

- 完整 Settings 与 Alfred 窗口脚本均退出 1。Settings 跑过 P2 快捷键、交接和复制队首回焦，随后 Esc 回焦时 Chrome 获得前台。较早重跑也记录了 Orca 激活时测试面板关闭。Alfred 最后一次通过 Esc 回焦与精确 UUID 复制，在复制后回到设置的断言失败。早先 `Alfred-isolated2` 通过这两条回焦断言，在外部测试窗口激活时失败。跨应用连续回焦的稳定性仍待确认。
- 当前运行探针的事件投递权限为 false。实际安装版权限、实体键盘与输入法、VoiceOver、目标应用真实消费、Apple 模型真机推理、Intel 和 macOS 14 真机均待现场核验。
- [使用说明](../../../../../apps/mac-devpilot/README.md)、[复现命令](../../../../../apps/mac-devpilot/Tests/README.md)、[剪贴板规范](../../../../spec/mac-devpilot/native/clipboard-library.md)、[交接规范](../../../../spec/mac-devpilot/native/alfred-assistant.md)。

## 本地收据

命令、UTC、退出码与报告位于 `apps/mac-devpilot/build/evidence/clipboard-p2/`。独审及修复前失败记录对应当时的工作树。

| 文件 | SHA-256 |
| --- | --- |
| `core-integration.log` | `5eef7eaec0e61e0c231d10c5a55337c3f0f4efd479dc4f932f04e4b0442cd3a6` |
| `sampler-accepted.log` | `cea0ed0ac07f68105774ae0a68228922434ee545493ef50c758e75db93b40558` |
| `queue-clear-before.log` | `4eb383aa6ad964c46c3989499436a184f884e019b2cebe8c216a2170ee5ccd19` |
| `preview-final.log` | `d792241e5a496bda62717425c91210b3b117a9afb5cb0fa254742f77ad95b9d9` |
| `hotkey-final.log` | `020ffa2ae44ba89ea33c75007c37a37e70ab538e27858d771a486c4e6fea3909` |
| `handoff-recheck.log` | `0ae8e95a0b661d08ce0d5a6b849ceca0db140879d63ce22f65a707b04b6f4c70` |
| `races-accepted.log` | `3d5a85f1e7d2fd850e86dbe6dbbde71f240bc47c86d22b878c5c14f3b6854704` |
| `debug-accepted.log` | `78538f0857e172f458ecd4eb45136500dd0916ad358ea556827976bd85a97f39` |
| `lint-accepted.log` | `a79d32394d63c3e2d3f8cb8780eceb47b071470bf7dd2598d9fb7132d070d8eb` |
| `lint-recheck.log` | `f14e2d9ab9f41cb64b54ba598113712f9ca2239b00a8e8caef3e7a32666034da` |
| `independent.md` | `86725876d43cc48931fef4ea6b08b32bea6ce89bcbcf6c050a359b5374e52d59` |
| `settings-accepted.log` | `a1559afb613c79667415d2dbeaf1585f65db460ed2872d77a2a07ccf25bb456e` |
| `settings-focus.txt` | `940f77059f4660b139600b05543b9c56b244b3a7b31596fe5d6bdc30324ab89c` |
| `alfred-recheck.log` | `3c93472263c97587efa12a0f6734f946a6191a643d3aa933d0677d0c1d421490` |
| `Alfred-isolated2/result.json` | `acc0e5695853bb3e446e1d0204080d72f031bcdfd40022d7981ac7caffebd19d` |
| `model-availability.log` | `b430b333b601910d1e72eceb124c173ff0d6d5fc3cafa7c8677bfcac850252e3` |
| `paste-preflight.log` | `1134d2db58d861ee075b49ae8665f276c595304e883625d761052524410518f7` |
