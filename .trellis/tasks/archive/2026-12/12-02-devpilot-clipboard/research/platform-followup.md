# 剪贴板平台补充验收

2026-12-03 00:20–00:23（Asia/Shanghai），在 macOS 27.3（26C5047e）、Apple Silicon、Xcode 27.2 环境，用两段临时 Swift 夹具编译当前工作树的 AppKit 和 Carbon 适配源码。基线提交为 `de83c35`，当时功能代码尚未提交。采用 Swift 6、完全并发检查、warnings-as-errors 和 macOS 14 部署目标。两段运行均退出 0。

## AppKit 适配实测

通过 18 项断言，其中 4 项由独立写入子进程完成。夹具创建并清理唯一具名剪贴板，将它注入 `SystemClipboardPasteboard`。

| 场景 | 证据 |
| --- | --- |
| 空板和权限 | AppKit 权限映射为 `.allowed`。空板快照无 item 且无正文。 |
| 产品回写 | 回写保留 BOM、CRLF、组合字符、emoji 和空白，二进制自写标记也精确往返。返回版本号与板版本号相符，版本从 0 增至 1。 |
| 另一进程覆盖 | 子进程在同一具名板写入带合成保密标记的样本，版号由 1 增至 2。读已取得的旧快照时，旧正文不可取。新快照包含合成保密标记、新正文及空的自写标记。 |

本次夹具检查了 AppKit 元数据的可见性。控制器拒绝读取保密条目的既有断言见 [主验收记录](../verification.md)。本次夹具读取的所有正文均由测试生成。

## 热键配置实测

通过 8 项断言。macOS 常见粘贴组合、Control-Space、单独 Shift 和无效键码被拒绝。Caps Lock 修饰位被滤掉，合法组合的 Carbon 修饰位和显示名正确。关闭设置时适配器返回 `.disabled`。此前 Carbon 独占注册接口已经通过 arm64 与 x86_64 的 SDK 类型检查。[WP0 记录](platform-verification.md)

## 仍待实机的场景

当前命令位于日常 Aqua 会话，与物理控制台用户相同。只读检查只确认了一台停止中的 Linux Lima 实例、Colima 容器虚拟机和 iOS 模拟器。Apple Virtualization 服务正在运行，但没有可调用的独立 macOS 桌面证据。

- 通用剪贴板需在独立 macOS 会话验证首次权限提示、允许、拒绝及撤销，以及后台首次检测到变更后的实际表现。目前证据来自具名剪贴板和注入的权限状态。
- 全局热键仍需实测注册、竞争、退出释放及实际输入。原生面板的程序化按键证据已在主验收里。真实点击菜单、跨应用焦点恢复、中文输入法候选和 VoiceOver 仍待验证。
- 实际休眠、锁屏及唤醒时工作状态变化仍待验证。macOS 14 和 Intel 运行兼容性尚缺实机，现有证据覆盖编译目标。

夹具和数据当时写入 `/private/tmp/devpilot-clipboard-followup.kmD8Wh`，当前工作会话中该临时目录已不可用。下列命令记录原运行方式，`APP_SOURCES` 指向仓库的 `apps/mac-devpilot/Apps/MacDevPilot`。

```bash
xcrun swiftc -parse-as-library -O -g -swift-version 6 -strict-concurrency=complete -warnings-as-errors -target arm64-apple-macosx14.0 "$APP_SOURCES/ClipboardPasteboard.swift" followup.swift -o followup
"$PWD/followup"
xcrun swiftc -parse-as-library -O -g -swift-version 6 -strict-concurrency=complete -warnings-as-errors -target arm64-apple-macosx14.0 "$APP_SOURCES/ClipboardHotKey.swift" hotkey-fixture.swift -o hotkey-fixture
./hotkey-fixture
```

| 输入文件 | SHA-256 |
| --- | --- |
| `followup.swift` | `1408554792820b8cbf4c914802729f935a9b9729d6504e69112f79d2ba53dd50` |
| `ClipboardPasteboard.swift` | `0d051892dcc15facff10d29c48a60279c9b11e27781b566d8b224a80f0e5dfcf` |
| `hotkey-fixture.swift` | `68573543ff3d69bafd8aa94f3158dd30197417ba0cb751f1848ed7d955edd70a` |
| `ClipboardHotKey.swift` | `350036116ec69caedd8924dc8e36f3373e6be7354d8ddb2078e53354c11ce41a` |
