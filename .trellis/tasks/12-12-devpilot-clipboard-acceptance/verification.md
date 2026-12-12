# 剪贴板验收与修复记录

2026-12-12 在 macOS 27.3（26C5056a）、Apple Silicon 上完成本轮可执行检查和两项产品修复。代码与本地安装已经验证，完整真实验收仍为部分完成，任务保留 `in_progress`。机器记录见 [verification.json](verification.json)，独立检查见 [quality-review.md](research/quality-review.md)。

## 当前安装

- 运行位置为 `/Applications/MacDevPilot.app`，唯一安装实例 PID 75915。
- 候选源码为 `83f68afebfe40b4280bb8b9ecebf345a4a059163`，此前提交 `ec9e533` 修复预览，`4119ffb` 补充验收入口。
- 主程序 SHA-256 为 `709283f123f8797fec1b81e344e90f625979af08e46fdb2de6f723626505b6c1`。App 与 Runner 均含 arm64/x86_64，签名验证通过。版本保持 0.1.1/build 2，候选使用本地 ad-hoc 签名。
- 完成正常退出、`renamex_np(RENAME_SWAP)` 原子换包、安装摘要核对和后台启动。剪贴板偏好摘要前后一致，保留回滚包于 `~/Library/Application Support/MacDevPilot/Rollback/`。
- 最终实际设置页显示“正在记录之后复制的文本与图片”，退出后保留和 `⌘1` 已启用。SQLite quick_check 为 ok，元数据计数为 435 条文本、65 条图片。没有重置历史，也没有读取历史正文。
- 打包 provenance 的 `sourceDirty=true` 来自共享工作区文档和任务记录。产品修复已提交，最终构建包含当前 main 的 Phase 0 功能。默认 tmux socket 在安装前后均不存在，因此没有活跃 tmux 会话存续的验证结论。

## 已修复的问题

### 大图预览与立即重开

原来的 ImageIO CGImage 仍持有惰性 PNG provider。在后台创建它并不能保证像素已经解码，强制离屏 AppKit 首绘仍会读取 PNG。新代码在后台绘入自有 bitmap 后返回，保留源尺寸、RGB profile、alpha 和 16 位精度。关闭预览会取消并移除旧 pending，旧回调先检查 generation，避免立即重开后新预览无法发布。

同轮 3200×1800 合成图片首绘中位从 55.47 ms 降到 8.94 ms，独立复核为 52.46 ms 到 9.07 ms。23 条回归覆盖 16 位 RGB、灰阶、索引色、sRGB/P3、透明度、取消和缓存生命周期。两个临时源码 mutation 分别恢复惰性 provider 和旧 generation 处理，均触发预期失败。

真实 owned SwiftUI 面板在修复前后都没有主线程 PNG 解码帧，旧版由 SwiftUI.prepare-image 解码，主线程仍可能等待图片准备。修复后 PNG 解码移到产品后台任务，但窗口初始化和布局停顿仍存在。修复后冷启动主 actor 最大间隔约 1.45 秒，后续打开约 233–359 ms。这些混合观测不能用于声明整个面板已无卡顿。详见 [性能复核](research/preview-performance.md)。

### 扫描规则升级导致历史整库不可用

第一次安装 Phase 0 候选后，实际设置页出现“本地历史无法写入，采集已暂停”，重试没有恢复。存储权限、schema-v2 和 SQLite quick_check 正常，回滚旧版后立即恢复采集。

根因为磁盘读取把旧记录交给新扩大的敏感文本扫描器。以前合法保存的文本被新规则拒绝后，单行策略差异被解释为整库损坏。v1 迁移也受同一问题影响。

修复后读库校验稳定数据结构，保留非空、64 KiB、精确 UTF-8、hash、schema、字段、容量和私有文件边界。新采集和 `record(text:)` 继续调用严格扫描器。原始历史行不会因规则变化被跳过或删除。合成 v1/v2 夹具在修复前都复现 storageUnavailable，修复后迁移、重开和后续写入全部保留历史。独立 9 个参数化用例通过。最终重新安装后实际采集状态恢复正常。

## 本轮验证

| 检查 | 结果与范围 |
| --- | --- |
| Core 全量 | 595 tests / 54 suites，通过 |
| Clipboard 定向 | 52 tests / 3 suites，通过，含 scanner corpus 和性能门槛 |
| Sampler | 53 条断言通过，使用 fake/具名板 |
| Carbon | 29 条断言通过，真实 exclusive 注册、-9878 冲突、替换和释放，回调为直接合成 Carbon event |
| 预览 | 23 条回归通过，独立复跑和两项 mutation 已验证 |
| 原生设置/面板 | 最终脚本退出 0，marked text 不复制、Return/Escape 同 App 回焦、图片与同步关闭通过 |
| 实际 GUI | 合成菜单点击打开面板、搜索获焦、中文筛选、Return 回写、Escape 关闭通过 |
| Release 与包 | 双架构构建、签名、DMG 只读挂载和 payload 一致性通过 |
| 代码检查 | Swift 6 complete concurrency、warnings-as-errors、swift-format、Ruff 和 diff 检查通过 |

实际 GUI 中直接 typeText 中文未改变查询，改用可设置的搜索框值后筛选正确。通过 GUI 发出的四修饰键加 F17 没有触发面板，因此未声明真实全局按键通过。Return 后独立检查具名板，合成正文完全匹配且自写标记存在。交互夹具在 600 秒后自然退出，未发送强制结束，退出后具名板正文和标记均清除。

## 真实门禁状态

| 门禁 | 状态 | 本轮证据及剩余条件 |
| --- | --- | --- |
| G1 权限 | PARTIAL | 实际安装监控正常，注入 allowed/ask/denied 通过。首次系统提示、拒绝及撤销需要全新受控 GUI 身份 |
| G2 热键 | PARTIAL | 真正 Carbon 注册、冲突和释放通过。物理按键派发尚未验证 |
| G3 面板与焦点 | PARTIAL | 合成菜单和同 App 回焦通过。生产菜单栏 hit-test、跨 App activation 尚未验证 |
| G4 中文与 VoiceOver | PARTIAL | marked text 路由与中文搜索通过。真实拼音候选、VoiceOver 导航及听觉播报尚未验证 |
| G5 睡眠和锁屏 | NOT_RUN | 现有注入会话回归通过。物理锁屏、睡眠/唤醒和账户切换未执行 |
| G6 硬件 | PARTIAL | 当前 Apple Silicon 实测通过，双架构编译通过。macOS 14/Intel 实机缺席 |
| G7 性能 | PARTIAL | 像素首绘和缓存问题修复并回归。完整窗口打开/关闭仍有可观测停顿 |
| 历史升级兼容性 | PASS | 实际故障、无损回滚、合成复现、独立回归和最终安装恢复均有证据 |

`PARTIAL` 用于门禁组的聚合状态，组内已执行行为和未通过项分别记录。具体未运行条件不由静态或合成结果补签。

## 证据与继续入口

原始命令、退出码、时间、源码摘要、栈采样及合成工件位于 `apps/mac-devpilot/build/evidence/clipboard-acceptance-20261212/`。摘要索引见 [evidence-manifest.json](research/evidence-manifest.json)，可重复测试入口已经提交到 `apps/mac-devpilot/scripts/`。

首次存储故障和回滚候选保留，最终安装证据为 `installation.json` 与 `installed-gui-final.json`。下一轮可按原任务 [G1–G6 操作步骤](../archive/2026-12/12-02-devpilot-clipboard/research/manual-gui-acceptance.md) 在受控会话继续物理键盘、输入法、VoiceOver、睡眠及对应硬件验证。其 G3 历史“约半秒关闭”描述已由同步即时关闭契约替代。
