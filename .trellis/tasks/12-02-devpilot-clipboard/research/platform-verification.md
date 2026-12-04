# WP0 macOS 剪贴板平台验证

2026-12-02 15:02–15:04 UTC，在 MacDevPilot 基线 `de83c35` 上运行独立 Swift 夹具。主机为 macOS 27.3（26C5047e）、Apple Silicon，Xcode 27.2（27B52）、SDK 27.2、Swift 6.4.2。未运行产品 App，夹具通过 `NSPasteboard.withUniqueName()` 创建并释放具名剪贴板，使用合成文本和标记，无 defaults 或产品存储访问。

| 项目 | 状态 | 证据及实施约束 |
| --- | --- | --- |
| 具名板权限接口 | 实测通过 | `accessBehavior.rawValue=2`（`.alwaysAllow`）。可用它验证 AppKit 适配的正常路径。SDK 声明 macOS 15.4 起提供此属性。 |
| 元数据与延迟正文 | 实测通过 | 将合成正文声明为延迟提供，保密标记立即提供。依次读取 `changeCount`、`types`、`pasteboardItems`、item `types` 时，正文请求数保持 0。随后调用 item `data(forType: .string)`，请求数升为 1，版本数不变，含中文、emoji、组合字符、空白与 CRLF 的 UTF-8 字节完整保留。多项夹具实测可看见第二项的保密标记。采用任何正文前检查数量和类型，并在读取后复核版本数。 |
| 具名板版本与自写标记 | 实测通过 | `clearContents()` 后写 item 的版本序列为 `[1, 2, 2]`。同一具名板的第二句柄替换后为 `[3, 4, 4]`，旧版可识别且新内容没有自写标记。应用内部可绑定准备写入时返回的版本与本次自写 token，避免把后继外部写入当成本次写入。平台不提供逐个写入事件的补偿。 |
| 当前设备回写 | 实测具名板可用 | `prepareForNewContents(with: .currentHostOnly)` 后写入并读回，版本 `[2, 3, 3]`，字节回读通过。该选项的 SDK 合同是准备的内容限当前设备。真实通用剪贴板和跨设备行为待实测。 |
| 大 payload | 实测通过，限制已定位 | 单次 item `data(forType: .string)` 完整返回 8,388,608 bytes。优化夹具此次调用 16.56 ms，进程 RSS 由 21,905,408 增至 30,326,784 bytes，峰值增至 38,715,392 bytes。另一次 Debug 单次调用为 3.53 ms。数据为同一夹具中的合成延迟提供者，速度不能外推至第三方应用、慢提供者或更大 payload。64 KiB 只能约束采用与保留大小，公开 API 没有正文分片读取或字节限额参数。先做类型判定，避免自动重试同版本。工作线程和主线程耗时验收另列。 |
| Carbon 热键 | SDK 和双架构类型检查通过 | Swift 6 完全并发检查下，`RegisterEventHotKey` 以 `kEventHotKeyExclusive` 选项编译通过，重复冲突可识别 `eventHotKeyExistsErr`（-9878），并可 `UnregisterEventHotKey`。SDK 声明通常注册是非独占，多个注册方均可获通知。独占冲突检测应主动使用独占选项并区分其他状态码，保留菜单作为入口。API 注明非线程安全，适配器使用主线程。未在日常桌面注册或触发全局快捷键。 |
| 通用剪贴板的允许、询问、禁止和撤销 | 未运行 | 主机 `launchctl managername` 为 Aqua，执行身份与当前物理控制台用户相同，未发现可控制的独立 GUI 会话。具名板结果不覆盖通用板读取提示。公开头文件说明 `.default`、`.ask` 依上下文可能提示，`.alwaysDeny` 限制后台程序化访问，用户直接发起的粘贴情形有系统例外。实现仍应默认关闭采集，明确拒绝时停采，模糊读取失败不自动反复尝试。 |
| 灰态、焦点、输入法和休眠／会话 | 未运行 | 需要独立 GUI 会话验证真实注册冲突／释放、菜单与快捷键打开、Esc、组合输入候选和焦点回退。现有 DevPilot 已使用 `NSWorkspace` 的 `willSleep`、`didWake`、`sessionDidResignActive`、`sessionDidBecomeActive` 通知。待实测时机和覆盖范围，尤其是物理锁屏。macOS 14 实机亦未运行。 |

执行夹具源保留在 `/private/tmp/devpilot-clipboard-wp0.VhFO4b`，主 probe SHA-256 为 `f6076765a5fb06ac8f09fc1e205c6ba3376f8a2ff3bd7e237426441294fb722c`，热键编译夹具 SHA-256 为 `9fd44792fd9dddea61045d28043c0b76a29faf23144e5c4315906e9028a03989`。下列验证全部退出 0。第一次调试中修正了夹具对具名板字符串前缀的错误假设，最终使用 `board.name != .general` 验证板身份。

```bash
/usr/bin/xcrun swiftc -parse-as-library -O -g -swift-version 6 -strict-concurrency=complete -warnings-as-errors -target arm64-apple-macosx14.0 probe.swift -o probe
./probe
/usr/bin/xcrun swiftc -typecheck -swift-version 6 -strict-concurrency=complete -warnings-as-errors -target arm64-apple-macosx14.0 hotkey-typecheck.swift
/usr/bin/xcrun swiftc -typecheck -swift-version 6 -strict-concurrency=complete -warnings-as-errors -target x86_64-apple-macosx14.0 hotkey-typecheck.swift
```

可基于上述具名板行为继续 Core 和可注入 AppKit 适配。通用板、跨应用和 macOS 14 的实机验收保持开放。[NSPasteboard](https://developer.apple.com/documentation/appkit/nspasteboard) · [NSPasteboard.accessBehavior](https://developer.apple.com/documentation/appkit/nspasteboard/accessbehavior) · [现有会话通知](../../../../apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift)
