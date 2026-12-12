# 剪贴板验收独立检查

## 范围和当前结论

2026-12-12，原生 Codex trellis-check 独立检查 Carbon harness、marked-text 与同 App 回焦补强、interactive settings 验收入口，以及最终 ClipboardPanel.swift 和新增 preview harness/runner。

最终代码检查通过，当前没有剩余 Required 代码问题。检查期间发现的固定 8 位量化问题已由实现者修正，interactive 会话通过自然到期退出满足本轮清理边界。真实系统权限、全局按键、跨 App、IME、VoiceOver 和硬件门禁仍必须按实际结果记录。

## 已核对的行为

- NativeClipboardHotKeyHarness.swift:86–158 调用实际 SystemClipboardHotKey 与 Carbon 注册。独立 holder 先占 replacement，再验证产品适配器返回 conflict，原组合仍返回真实 eventHotKeyExistsErr；替换、stop 和移除后的零状态证明 owned 注册已释放。fixture 只使用四修饰键加 F17–F20，不注册生产 Cmd1。回调通过直接 Carbon event 验证，报告明确 physicalGlobalKeyPressVerified=false。OS 注册与合成回调未混成物理按键通过。
- NativeSettingsHarness.swift:437 先证明 named board 历史有两条有效文本，然后 :472–501 对真实 field editor 设置 marked text 并发送箭头、Command-1 和 Return，检查面板保留和板版本不变。marked query 匹配既有条目，正常 Return 路径紧接着验证实际正文回写。该断言不会由空历史自动通过。
- NativeSettingsHarness.swift:527 和 :546 附近检查 Return/Escape 回到同一 owned settings window。该结果只能支持同 App 回焦，报告字段使用 SameApp 名称，未声称跨 App 焦点通过。
- syntheticPNG 的 expected bytes 更新为 ClipboardImageSanitizer.strippingTextChunks 结果，适配 Phase 0 已引入的图片 metadata 清除语义。此处在验证面板回写/存储的 bytes 合同，sanitizer 自身的正确性由 Core 专项测试覆盖。
- verify-settings-window.py:122–147 现在同时要求 report 和 interactive-ready 存在。interactive 初始化未完成时，不会接受过早写出的 report 为成功。:174–178 要求独立 named board、三条合成历史和已注册的 fixture 热键。

## 检查期间修正的问题

初稿 materialize 固定使用 8 bitsPerComponent。独立探针生成 16 位 RGB PNG 后，原图 component precision 为 16，初稿输出为 8，绘到 16 位目标时最大量化差 128/65535。该事实已交给主会话，最终实现使用 max(8, image.bitsPerComponent)，并增加 RGB16、灰阶16 的精度断言。

最终 ClipboardPanel.swift SHA-256 为 `18e9e513da961c938d7495fb845108fb0ad0c9189201e9e98894a96c07eb0bf6`，preview harness 为 `286f81e449b9d749fb1e3c3a3ff7273ee7760723b0fbe978590e81207d150b22`。本检查未直接修改产品代码。

## 已核对的预览实现

- 解码器在 detached task 内先获得 ImageIO CGImage，再绘制到独立 CGContext，并返回 context.makeImage()。输出图像拥有已物化像素，首次 AppKit 绘制无需再读取 PNG provider。
- RGB 色彩空间保留原 profile，非 RGB 输入绘制到 sRGB。最终独立 runner 覆盖 sRGB、Display P3、透明度、RGB16、灰阶8、灰阶16 和 indexed provider。RGB16/灰阶16 精度断言通过，原尺寸保留。
- clearPreviews() 递增代次、取消旧任务、清空 pending 字典和预览缓存。旧回调先检查代次再移除 pending，因此旧任务无法抹去立即重开时创建的新代次任务。
- 同 run 首绘性能检查使用相同输入和惰性对照，避免把机器间绝对阈值当成正确性。恢复旧 lazy decoder 的 mutation 编译成功但命中首绘比例失败，恢复旧 pending 清理的 mutation 编译成功但命中立即重开不发布失败。

## 清理边界

### interactive fixture 提前终止时的清理边界

NativeSettingsHarness.swift:317–334 把 named board 释放、defaults 清理、panel.close 和 controller.shutdown 放在 verify() 的 defer，:407 等待 600 秒后正常返回。SIGTERM 或默认 NSApp.terminate 会直接结束进程，无法执行这些 Swift defer，独立 preferences/temp 目录以及 named board 的显式清理也不会发生。生产数据不受影响，测试收尾仍不能记为已清理。

主会话保留 fixture 至自然 600 秒结束。interactive-cleanup.json 记录 processExited=true、terminationRequestedByAgent=false、namedBoardSyntheticPayloadRemoved=true、restoreMarkerPresent=false。本轮不需要新增提前结束入口。defaults 清理为正常 defer 路径和源码审阅证据，报告未伪称精确 suite 文件的独立持久化比对。

## 验证

- xcrun swift-format lint --strict 对 NativeClipboardHotKeyHarness.swift、NativeSettingsHarness.swift 退出 0。
- ruff check 与 ruff format --check 对 verify-clipboard-hotkey.py、verify-settings-window.py 退出 0。
- git diff --check 退出 0。
- 使用 interactive-compile/command.json 的同一组源文件、Swift 6、完整严格并发、warnings-as-errors，改为 -typecheck，退出 0，耗时 7.805 秒，诊断为空。
- 本检查未运行 GUI harness，避免和主会话正在执行的验收争夺焦点。Carbon 29 条断言、marked-input-final-command.json 的运行结果是已核对的实现者机器证据，独立类型和格式检查另行执行。
- 最终 independently run `verify-clipboard-preview.py` 退出 0，23 条断言通过，原始机器结果在 `apps/mac-devpilot/build/evidence/clipboard-acceptance-20261212/preview-independent-final23/clipboard-preview-result.json`。当前 3200×1800 合成图片的离屏首次绘制 lazy 中位 52.460125 ms，prepared 中位 9.070042 ms，比例 0.172894。该结果限定于离屏 AppKit 路径。
- 独立灰阶探针确认 8 位和 16 位灰阶 PNG 均可处理，灰阶16 渲染到相同 sRGB16 目标逐样本差为 0。8 位灰阶的 RGB 转换量化差小于一个 8 位阶。
- 对最终 ClipboardPanel.swift、新 preview harness 和 runner 再执行 strict swift-format、Ruff check/format，均退出 0；git diff --check 退出 0。preview runner 自身以 Swift 6、完整严格并发、warnings-as-errors 编译全部所需 AppKit 源文件后执行。

## 最终报告复核

已只读核对 verification.md/json 和 research/evidence-manifest.json。整体为 PARTIAL_REAL_GUI_ACCEPTANCE、任务为 in_progress，真实全局按键、跨 App activation、拼音候选、VoiceOver 听觉、物理睡眠/锁屏和缺少硬件均保留未完成状态。

报告明确实际 owned SwiftUI 面板在修复前后主线程 PNG 解码帧均为零，并披露修复后冷打开约 1.45 秒、后续打开约 233–359 ms 的主 actor 最大间隔，没有把离屏首次绘制改善写成整体窗口已无卡顿。历史 env 快照包含原来的 PID/摘要并有独立观测时间，最终安装和 GUI 字段另行记录当前 `83f68af` / PID75915 / executable `709283f123f8797fec1b81e344e90f625979af08e46fdb2de6f723626505b6c1`。

安装记录、最终 GUI 和私有库元数据与报告一致。正文未读取、未重置，schema-v2/quick_check=ok，435 text/65 image。clipboard preference hash 一致。tmux 前后 socket 均不存在，报告将 preserved 设为 null 并明确没有活跃会话存续结论。sourceDirty=true 与共享文档/任务改动均已披露。

验证报告里的所有命令 artifact 路径和 SHA-256，15 项 evidence manifest 路径及摘要均匹配，Markdown 相对链接均存在。Core 全量原始尾部确认 595 tests/54 suites 通过，聚合结果与各独立 fixture 的证据类别一致。最终报告没有剩余 Required 问题，具备提交条件。

## 更新安装后发现的历史策略兼容性阻塞

主会话安装当前候选后发现原先可用的磁盘历史变为 storageUnavailable。主会话另行只读核对生产文件权限、schema、quick_check 和锁，本检查只读分析源码并使用纯合成临时 v2 数据库复现，全程未读取生产历史正文或图片。

根因路径是 ClipboardDiskStorage.readEntries():165 和 readV1Entries():660 重新调用当前 ClipboardCapturePolicy.permitsText。Phase 0 将其从旧六条 regex 换为更严格的 ClipboardSecretScanner，旧版可合法记录的文本在新版可能被判为不可采集，readEntries 把该策略拒绝升级为整个库的 storageUnavailable，ClipboardHistoryRepository.setMode(.disk):222 因此无法打开已有历史并令控制器暂停采集。

独立临时探针使用标准 v2 schema、普通合法行和一个明显测试假值 password=correcthorsebatterystaple。探针打印 oldPermitsText=true、currentPermitsText=false。随后新实例 setMode(.disk) 失败为 storageUnavailable，databaseBytesPreserved=true。没有读取或改变任何生产历史内容。旧 PNG metadata 不走同类路径，disk image read 仅检查 permitsImage，不调用新 sanitizer。

最小无损修复是将持久化结构验证与新采集策略解耦。disk load/v1 migration 保留非空、64KiB、精确 UTF8、schema/hash、ID、时间、来源、尺寸、数量与容量校验，已有行按原始字节加载。capture 和 record 继续使用当前 scanner。冻结旧 regex 会反过来拒绝 Phase 0 现在合法的 username-only clone URL，old/new union 也会让未来规则继续影响可读性。

现有 ClipboardHistoryTests 没有要求磁盘行必须按当前 credential 规则拒绝的断言。相应 credential 测试集中在 capture/record，与上述解耦兼容。

## 历史策略修复最终复核

最终 ClipboardDiskStorage 差异仅将 v2 read 和 v1 migrate 的文本验证稳定为非空、64KiB、精确 UTF8，原有 schema、content hash、ID、时间、来源、尺寸、数量、容量及文件身份校验保留。新 capture 和 repository.record 仍调用当前 permitsText，loader 改动无法把新的采集写入绕过 scanner。image read 继续保持原 permitsImage 行为。

新增 storedTextSurvivesCapturePolicyChanges 对 v1/v2 直接构造旧行，包括 assignment、Basic 和 DSN 形式的新规则拒绝样本，以及当前允许而旧规则拒绝的 username-only clone URL。断言保留 ID、正文原字节、时间、来源、pin 和迁移结果，v2 只读打开 bytes 完整不变。前三种样本再次 record 必须抛 invalidText，safe 新写入后旧行和再次 reopen 保持一致。坏 UTF8、空文本、oversize 以及错误 v2 hash 仍失败并保留原字节。

本检查独立运行新三条测试入口，Swift 6 warnings-as-errors 退出 0。结果为 3 tests/1 suite，其中 schema 保留 2 cases、坏 body 6 cases、错误 hash 1 case 均通过。机器证据为 `apps/mac-devpilot/build/evidence/clipboard-acceptance-20261212/history-policy-independent.json`。两份 Core Swift 文件 strict swift-format 与 git diff --check 也退出 0。

历史策略修复无剩余 Required 代码问题，代码具备提交条件。生产安装恢复仍由主会话以最新安装包实际 GUI monitoring/存储状态确认，合成升级回归不能代签该门禁。
