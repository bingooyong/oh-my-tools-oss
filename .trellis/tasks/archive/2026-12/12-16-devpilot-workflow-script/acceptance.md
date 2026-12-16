# 工作流 P0 实施与验收

2026-12-16，arm64，macOS 27.3，目标 macOS 14。证据目录为 apps/mac-devpilot/build/evidence/workflow-script/。三份 QA 原包通过本地只读链接提供。

## 已验证

- 运行 apps/mac-devpilot/scripts/verify.sh unit，设置 DEVPILOT_ALFRED_FIXTURE_DIR 指向 fixtures，使用仓库串行配置，补验后 761 项测试、69 个套件通过。完整收据见上级目录 unit.json。此前默认并发执行记录 29 个进程、时序及存储相关问题，见 all.log。
- 新增 invalidSourceOnlyBlocksItsOwnEntryAfterSaving，验证同一二进制 plist 中含 NUL 和超过 64 KiB 的脚本在保存与重开后仍为未兼容，正常入口经单独授权执行 Bash 并保留原始参数。
- 隔离 Carbon 夹具通过 79 项断言，覆盖两个 UUID、真实注册冲突与恢复、合成事件分发、独立注销和退出释放，见 carbon.json。分项归档解析 18 项、解释器 14 项与编辑器合成检查见 archive-tests.log、runner-tests.log 和 editor-tests.log。分项与整体验收有重叠。
- SwiftPM 聚焦 Workflow 的 74 项测试通过，见 core.log。覆盖已知 Base64 包与旧图迁移、脚本签名失效、stdin 和 argv、字节保真、取消、超时、输出限额及历史隐私。原版 Run Script 使用 {query}，迁移为可编辑的 Bash stdin 模板。两个 Terminal Command 保持原生兼容路径。
- verify-alfred-assistant.py --workflow-approval-only 复核通过 43 项，见 review-approval/result.json。真实 Python 和 Shell 进程，替身热键和通知回调。覆盖录制暂停与恢复、迟到事件、冲突、工作台无法展示及通知拒绝。--clipboard-handoff-only 通过 35 项，见 review-handoff/result.json。
- verify-alfred-assistant.py --workflow-window-only --alfred-packages 配合 Base64、UUID、Password Generator 原包通过 36 项，见 window-verified/result.json 和 workflow-run-script.png。覆盖 Settings 和独立编辑器、脚本编辑、取消、保存、等宽纯文本、智能标点关闭、全屏与草稿。
- MacDevPilot Debug 以 ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO 构建成功，见 build-review.log。严格 swift-format、git diff --check、Trellis 上下文校验通过。

## 待现场核验

扩展工作台验收通过原包导入、改名、授权、执行、精确复制与剪贴板字节往返。三轮完整 GUI 分别停在交接前 Settings 激活、独立编辑器获取焦点及复制后 Settings 回焦。首末两次焦点跟踪记录了第三方前台接管，最后一次有 230 项通过。详见 workbench、workbench-retry、workbench-idle 目录。实际物理快捷键、系统通知授权与投递、安装版体验待现场确认。

## 后续

P1 优先交付 Script Filter 的动态候选与 JSON 输出，再扩展条件、变量、延时、文件与应用动作。旧式通用 {query} 脚本可通过替换为运行脚本手动适配。
