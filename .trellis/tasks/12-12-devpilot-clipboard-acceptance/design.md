# 剪贴板验收技术设计

## 执行对象与隔离

首先以摘要、签名、运行路径和打包来源定位安装包。当前工作树和其他并行分支的功能必须分别标识，只有实际构建并运行的版本才计入对应结果。

现有 Core、sampler 和 NativeSettingsHarness 使用具名剪贴板、独立 defaults 和临时存储。GUI 检查优先驱动这些合成窗口，生产安装包仅做已授权的正常入口核对和限定范围性能观测。所有原始图像仅包含合成色块，报告只保存样本 ID 和状态。

## 验收矩阵

| 门禁 | 方法与证据 |
| --- | --- |
| G1 权限 | 分别记录 allowed/ask/denied/retry。具名板结果标为适配器结果，系统提示需要独立身份实际操作。 |
| G2 快捷键 | 使用真实 Carbon 注册验证冲突和释放，真实按键触发另记。 |
| G3 面板和焦点 | 可控窗口验证菜单打开、搜索焦点、Return/快捷复制、Escape 以及回焦，跨 App 与同 App 分开记录。 |
| G4 输入法和辅助功能 | marked text 可在 AppKit 夹具补强，真实拼音候选和 VoiceOver 听觉反馈各需实际观测。 |
| G5 生命周期 | 注入通知和物理睡眠/锁屏各记独立结果。 |
| G6 硬件 | 当前系统与架构实测，macOS 14/Intel 保留各自设备条件。 |
| G7 性能 | CPU/RSS 时间序列与 sample 栈采样，区分空闲、图片采集、面板显示。 |

## 结果结构

verification.json 保存 schemaVersion、task、source、environment、commands、gates 和 overall。gates 使用 status、evidenceClass、observations、artifacts、limitations，具体子项 status 为 PASS、FAIL、BLOCKED 或 NOT_RUN。包含多个子项的门禁组可聚合为 PARTIAL，并列出所有未通过子项。

overall 保留未通过的实际门禁。每条 PASS 都关联观测，测试进程退出码和构建结果通过记录工具保留。隐私原始数据和未经脱敏的桌面截图不入库。

## 交付与恢复

只在产品代码变化时重新构建、打包和安装，遵循 native/contracts.md 的安装来源契约。临时资源各由创建者清理，测试结束保留用户应用可用。确认问题后修复和相关回归必须在重新验收之前完成。

## 2026-12-12 大图首绘缺陷

独立性能复核发现现有 `ClipboardImageDecoder.decode` 使用 `kCGImageSourceShouldCache: false`，返回的 `CGImage` 保留 PNG 惰性 provider。3200×1800 图片的后台包装中位约 0.254 ms，在强制离屏 `NSImage.draw` 路径中主线程首绘中位 58.67 ms，心跳最大间隔 68.63 ms，sample 出现 `PNGReadPlugin::decodeImageImp`。单设 `kCGImageSourceShouldCacheImmediately` 的对照仍出现主线程读取，需要实测拥有像素存储的 bitmap 预渲染方案。

随后真实 AppKit 面板采样显示当前 macOS 27.3 的 SwiftUI 会把该惰性 PNG provider 解码派发到 `com.apple.SwiftUI.prepare-image` 后台，主线程 PNG 解码帧为零。离屏首绘反证证明解码器未持有完整像素，不能外推为本次生产面板已复现同等阻塞。修复和报告同时保留两个绘制路径的区别。

此结果扩大 CA-06 的执行范围，要求修复实际首绘延迟并对透明度、颜色、尺寸及真实面板重复开关进行回归。修复写入点为 ClipboardPanel.swift，独立预览 harness 和 runner 承担该具体回归。

## 2026-12-12 安装后的历史升级兼容性

第一次安装候选 4119ffb 后，实际设置页显示本地历史无法写入，重试无变化。文件所有权、0700/0600 权限、schema-v2、application_id 和 SQLite quick_check 正常，且旧版本回滚后立即恢复采集。`ClipboardDiskStorage.readEntries` 和 v1 迁移把旧记录交给新扩大的 `permitsText` 规则，单行策略差异被解释为整库损坏。

新增兼容修复保持旧行字节和结构约束，采集/record 仍使用当前规则，读库只检查稳定的数据表示与完整性。由纯合成 v1/v2 夹具验证重新打开、迁移和后续写入，禁止通过跳过行或重置历史恢复。第一次被拒候选完整保留，最终修复重建后重新安装并核对设置状态。
