# 2026-12-12 只读研究

原生 Codex 两路独立研究已完成。

- permission_hotkey_research 核对 Carbon RegisterEventHotKey 的 exclusive 注册、eventHotKeyExistsErr、失败时旧注册保留、停止释放，以及控制器设置持久化。锚点为 ClipboardHotKey.swift:104、139、147 和 ClipboardController.swift:247。NativeClipboardHarness.swift:429 起使用 FakeHotKey，不能外推系统事件触发。
- focus_voiceover_research 核对 ClipboardPanel.swift:27、82、135 的打开与回焦，以及 :181 的 marked text 处理和 :257 的复制播报。NativeSettingsHarness.swift:333–525 覆盖具名板和本地 NSEvent 的正常路径。真实中文候选、跨 App activation 和 VoiceOver 播报仍需观测。
- 两路建议优先补充可复核的真实 Carbon 注册冲突/释放与 marked-text 夹具，同时刷新当前 GUI 权限。历史无授权是历史观测，不能作为本次自动阻塞条件。
