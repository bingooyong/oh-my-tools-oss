# 剪贴板预览首次绘制与窗口生命周期复核

在 macOS 27.3（26C5056a）/arm64 上，修复前真实 ClipboardPanel 的主线程没有采到 PNG 解码帧，SwiftUI 将惰性像素读取派发到了 `com.apple.SwiftUI.prepare-image`。相同产品 decoder 返回的 CGImage 在离屏 AppKit 首绘时仍触发主线程 PNG 解码，3200×1800 PNG 绘到 800×450 的中位耗时约 59 ms。因此已证实“返回 CGImage 就完成像素解码”的合同不成立，但没有把该离屏结果冒充已安装生产面板的直接卡顿复现。

## 问题与修复

1. `ClipboardImageDecoder.decode` 原来使用 `kCGImageSourceShouldCache = false`，后台 CGImage 创建中位仅 0.254 ms。离屏主线程首次 `NSImage.draw` 中位 58.67 ms、峰值 66.47 ms，主 actor 心跳最大间隔 68.63 ms。sample 栈含 `IIOReadPlugin::callDecodeImage`、`PNGReadPlugin::decodeImageImp`、`PNGReadPlugin::DecodeFrameStandard`。仅开启 ShouldCacheImmediately 的对照仍会在本实验的主线程绘制路径读取 PNG，不能用该选项替代绘制验证。
2. 后台现在将 ImageIO image 绘入独立 CGContext，并返回其自有位图 CGImage。RGB 保留源 profile，灰阶/索引色按色彩管理转为 sRGB，保留完整源尺寸和 alpha。context 的 bitsPerComponent 取 `max(8, source.bitsPerComponent)`，保留 16-bit PNG 色阶精度。取消的任务在昂贵处理前和返回前检查 cancellation。
3. `clearPreviews()` 原来只提升 generation，旧 pending 仍挡住立即重开时的新请求。旧任务落地后丢弃结果而不发布，可能留下空预览。现在取消并移除旧 pending，旧回调先检查 generation，再清除该 generation 的 pending。重复命中的 NSImage 保持对象身份，现有 NSCache 的 16/120 条目上限保持。
4. Decoder 和 cache 的可见性从 file-private 调整为同模块 internal，供独立 harness 直接验证产品逻辑。没有新增外部接口或第三方依赖。

## 可重复回归

入口为 `python3 apps/mac-devpilot/scripts/verify-clipboard-preview.py --output-dir apps/mac-devpilot/build/evidence/clipboard-acceptance-20261212/preview-performance/regression`。它只做离屏 AppKit 和独立 cache 操作，不打开窗口或读取 pasteboard。

最终 23 条断言通过，覆盖 sRGB、Display P3、透明像素、16-bit RGB 连续色阶、8/16-bit 灰阶、索引色、非法数据、取消、立即关闭重开和 cache 命中。RGB16 与灰阶16 的转换结果按 16-bit 渲染缓冲逐值比较，容忍差不超过两个 16-bit level。普通 RGBA 比较容忍两个 8-bit level。

3200×1800 半透明合成 PNG（423,215 bytes）共 7 次同轮对照。原始惰性控制首绘中位 55.47 ms，产品处理后首绘中位 8.94 ms，比例 0.161。性能断言使用同一轮惰性控制的 60% 比例门槛，减少全局负载对绝对毫秒阈值的影响。

两个独立临时源码副本的 mutation 均失败，未修改共享产品工作树。

| Mutation | 退出码 | 失败断言 |
| --- | --- | --- |
| 恢复惰性 CGImage 返回 | 1 | 首绘低于同轮惰性控制的 60% |
| 恢复旧 pending/generation 清理 | 1 | 立即重开能发布新 generation |

## 真实面板采样

Probe 直接编译产品 ClipboardController、ClipboardPasteboard、ClipboardHotKey、ClipboardPreferences、ClipboardPanel，使用独立 defaults、临时目录、具名 pasteboard、合成 3200×1800 PNG（199,058 bytes）及无注册 hotkey。它显示并关闭 6 次实际 NSPanel。sample 仅指向自有 PID，窗口结束后进程正常退出。生产安装包及真实历史未访问。

| 观测 | 修复前 | 修复后（8-bit 合成图） |
| --- | --- | --- |
| 进程退出码 / sample 退出码 | 0 / 0 | 0 / 0 |
| 主线程 PNG decode 栈帧 | 0 | 0 |
| PNG 解码队列 | SwiftUI.prepare-image 及 user-initiated | user-initiated cooperative |
| `_SwiftUIProxyImage.finish` 等待样本 | 126 | 96 |
| 第一次打开主 actor 最大间隔 | 4253.25 ms | 1449.60 ms |
| 后续打开主 actor 最大间隔范围 | 129.83–336.74 ms | 232.90–358.97 ms |
| 关闭主 actor 最大间隔范围 | 27.34–82.82 ms | 32.33–92.70 ms |

修复后后台 PNG 解码来自产品 detached 任务，SwiftUI.prepare-image 不再读取原始 PNG。不过窗口构建、布局、图层提交和图片准备等待仍产生明显主 actor 间隔。冷启动差异含系统缓存、SwiftUI 初始化和调度负载，无法把 4.25 s 到 1.45 s 的变化全部归因于本修复，也不能由主线程 ImageIO 帧数为 0 推断面板完全不卡顿。

修复后资源观测共 46 次，RSS 范围 42.36–278.91 MiB，ps `%cpu` 中位 13.8%、最大 67.5%。这是短时窗口创建/销毁和图片处理混合场景，ps CPU 是进程生命周期平均，不代表空闲 CPU 门槛。

## 来源与检查

- 基线 commit 为 `3f03e4b3c317a8ad06a39cdf9bcc3837613e81cf`。
- 修复前 ClipboardPanel SHA-256 为 `b971c4b4863461fdeff6267d1a3e933ad1e49109d9ddc1f46ab6dfc2c92285b6`。
- 窗口 after 采样 SHA-256 为 `db25c4de00b0881cea35ec2e3f4123e6c6c875d7e14b53a4a41defea334d66e1`，当时修复已 materialize 且清理 pending，8-bit 合成路径与最终一致。之后增加了保留源16-bit精度的 context 参数，由最终离屏回归覆盖。
- 最终产品 ClipboardPanel SHA-256 为 `18e9e513da961c938d7495fb845108fb0ad0c9189201e9e98894a96c07eb0bf6`。
- 最终 harness SHA-256 为 `286f81e449b9d749fb1e3c3a3ff7273ee7760723b0fbe978590e81207d150b22`。
- Swift 6 / strict-concurrency complete / warnings-as-errors 优化编译、strict swift-format、Python Ruff check/format、git diff --check 均通过。

## 证据位置

忽略目录 `apps/mac-devpilot/build/evidence/clipboard-acceptance-20261212/preview-performance/` 保存原始探针和结果。

- `lazy.json`、`lazy.sample.txt` 记录原 decoder 的离屏反证，`materialized.json`、`materialized.sample.txt` 为独立位图对照。
- `panel-before.json` / `panel-before.sample.txt` 和 `panel-after.json` / `panel-after.sample.txt` 为实际 owned panel 的开关与采样结果。
- `panel-after-resources.json` / `panel-summary.json` 保存资源时间序列与栈帧统计。
- `regression/clipboard-preview-result.json` 为最终 23 条回归与来源摘要。
- `mutation-results.json` 及 `mutation-*.txt` 保留两项旧逻辑恢复后的失败断言。

本次结论覆盖当前 macOS 27.3、Apple Silicon、自有具名剪贴板窗口和离屏 AppKit 绘制。真实全局按键、跨 App 焦点、TCC 提示、VoiceOver 播报、Intel/macOS14、生产安装实例整体交互时延仍由主任务分别验收。
