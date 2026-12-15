# Mac DevPilot 剪贴板资料库验收

2026-12-15，源代码基线 `0499b76`。开发与验证使用 macOS 27.3 (26C60) arm64、Swift 6.4.2 和 Xcode 27.2 (27B52)。[参考项目对照](research/pastememo.md)、[决策记录](design.md)、[存储独立审查](research/storage.md)、[面板调研](research/panel.md) 和 [使用说明](../../../../../apps/mac-devpilot/README.md) 随代码保存。审查记录基于当时工作树，下面记录集成结果。

## 分阶段结果

1. 设置中显示 SQLite 主文件的分配空间、文件长度和可复用页。条目按真实 UTF-8、PNG 字节计数，会话和落盘有独立计数。来源与内容类别均以全库为分母。刷新、访达定位、清理前影响提示已接入。
2. 磁盘模式支持永久保留和九档限时保留。使用 v3 同表标记保护永久库。旧版偏好回退后以磁盘保护状态为准。500 条以上、模拟经过 400 天、重开、固定变化、过期确认和回到 v2 已覆盖。使用合成 10,000 条数据验证达到上限后拒收、重复更新、读取、删除和重新写入。会话固定项与已满的磁盘固定集合可同时管理。
3. 面板采用来源、类型和时间菜单，组合固定状态和关键字。清除筛选一并重置。未知来源有独立分类。面板合成截图中，五个筛选及清除控件、搜索框、四条记录、PNG 预览和底部操作完整可见。分类为本地启发式识别，任意编程语言与非 HTTP(S) 地址可能归入文本。
4. [通用合同](../../../../spec/mac-devpilot/native/clipboard.md) 覆盖保留、磁盘计量、同一筛选结果、过期确认和故障边界。原生采集、权限、敏感信息过滤和已保存历史迁移纳入回归。

## 故障复核与修复

在 `1974887` 后对照存储审查进行故障注入。原实现面对未知版本和外部修改时，重复退出磁盘模式可能删除故障库。`core-fault-before.log` 记录了两组复现。修复后，普通退出始终检查数据库状态，原文件字节和可读快照保留。重试恢复永久库后，旧重置操作失效。

独立复核发现，偏好写入失败会让重启后的保留期缩短或恢复磁盘采集。现已在延长限时策略、退出永久策略以及清除磁盘库前保存并读回偏好。过期确认会恢复原偏好。永久库写入成功后若偏好未保存，界面显示生效策略并保留重试按钮。三次控制器初始化验证了拒写后重开、保留原 UUID、有效确认后重新采集仅写会话。偏好验证覆盖进程内读回及控制器重建，断电和进程崩溃时的写入顺序仍待验证。

## 可重复验证

本地日志目录 `apps/mac-devpilot/build/evidence/clipboard-library/`。日志首尾记录 UTC 命令及退出码。`sha256.txt` 绑定本次 Swift 源码、日志与面板截图。测试使用临时库、隔离偏好、假剪贴板或具名剪贴板。

|验证|结果|日志|
|---|---|---|
|`swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --filter Clipboard`|退出 0，4 套 60 项|`core-verified.log`|
|`python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py`|退出 0，76 项断言|`clipboard-sampler.log`|
|`python3 apps/mac-devpilot/scripts/verify-clipboard-preview.py`|退出 0，32 项断言|`clipboard-preview.log`|
|`python3 apps/mac-devpilot/scripts/verify-settings-window.py --output-dir apps/mac-devpilot/build/evidence/clipboard-library/settings`|退出 0，34 个合成预览，含图片、键盘、模拟组词和同应用回焦|`settings-window.log`、`settings/clipboard-panel-image.png`|
|`xcodebuild` MacDevPilot Debug arm64，禁用签名|退出 0|`debug-verified.log`|
|变更 Swift 文件 `xcrun swift-format lint --strict` 及 `git diff --check`|退出 0|终端验证|

## 交付边界

永久策略保留已经保存的条目。当前实现继续载入有界库，限制为 10,000 个已保存条目、24 MiB 文本、80 MiB 图片及 128 MiB 文件。页和索引开销可能先触及文件上限。达到上限后需自行清理。旧客户端无法读 v3。切回限时策略须确认删除范围。会话模式及默认采集关闭尊重本机选择。

本次完成本地 Debug 验证。新的筛选菜单逐项鼠标点击、真实跨应用快捷键、VoiceOver、Intel 运行、系统磁盘耗尽和用户真实数据恢复仍缺少现场证据。系统权限和当前运行的客户端由用户控制。后续大容量架构可独立评估分页和按需读取图片。备份、自动化、AI、MCP、文件采集的权限与恢复边界见调研矩阵。
