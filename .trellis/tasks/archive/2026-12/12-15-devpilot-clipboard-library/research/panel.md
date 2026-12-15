# 剪贴板历史面板

## 参考与实现

对照 PasteMemo `8b8383f` 的 `Sources/Views/Main/MainWindowView.swift` 和
`Sources/Engine/ClipItemStore.swift`。它按类型和来源显示全库计数，通过持久化 ID
绑定选中项和复制，并将文本选区交给编辑器处理。DevPilot 在原有搜索框下使用一行筛选控件，
紧凑窗口保留列表与预览的切换。

- 来源菜单按规范化 bundle ID 分组，优先使用应用名称，并显示全库计数。没有 bundle ID 的记录归入「未知来源」。
- 类型菜单使用 Core 派生类别和全库计数。滚动时间筛选提供不限时间、最近 24 小时、7 天和 30 天。时间筛选激活时每 30 秒更新边界。
- 搜索与固定先走 `ClipboardController.filteredEntries(query:pinnedOnly:kind:)`，来源、类别和时间在同一结果函数中求交。清除按钮与空结果入口同时重置五个条件。
- 已选 UUID 在结果重排时保留，移出结果时选取首条。行操作绑定 UUID，数字快捷键取渲染时记录的 UUID 并检查它仍在当前结果中，再写入剪贴板。
- Workbench 带查询或 UUID 打开面板时重置筛选、紧凑预览和原文选项。普通唤回可继续当前搜索。原生字段的 marked text 交由输入法处理，已注册的 Carbon 数字组合在组合输入期间被消耗而不复制。

## 验证

2026-12-15 15:01 UTC，macOS 27.3（26C60）arm64，Xcode 27.2（27B52），SDK 27.2，
Apple Swift 6.4.2，目标 `arm64-apple-macos14.0`。面板源码 SHA-256
`5077a7464febcab5a033304c46dfd087456702598e66daec19f0be979fa67d2d`。

以下命令使用 `/tmp/devpilot-panel.mmPJ1Gh6`，其中 `Core` 是临时源码副本，包含本地 Yams
副本及仅供链接的静态库 manifest。`app` 包含面板、Controller、HotKey、Pasteboard、
Preferences 和 Appearance 的 Swift 源码副本。

```sh
scratch=/tmp/devpilot-panel.mmPJ1Gh6
products="$scratch/build/out/Products/Debug"
headers="$scratch/Core/Yams/Sources/CYaml/include"
swift build --package-path "$scratch/Core" --scratch-path "$scratch/build" \
  --cache-path "$scratch/cache" --config-path "$scratch/config" --security-path "$scratch/security" \
  -j 4 --product DevPilotCore
xcrun swiftc -typecheck -parse-as-library -swift-version 6 -strict-concurrency=complete \
  -warnings-as-errors -target arm64-apple-macos14.0 -module-cache-path "$scratch/module-cache" \
  -I "$products" -I "$headers" -Xcc "-fmodule-map-file=$headers/module.modulemap" "$scratch/app/"*.swift
xcrun swiftc -typecheck -D DEV_PILOT_UI_FIXTURES -parse-as-library -swift-version 6 \
  -strict-concurrency=complete -warnings-as-errors -target arm64-apple-macos14.0 \
  -module-cache-path "$scratch/module-cache" -I "$products" -I "$headers" \
  -Xcc "-fmodule-map-file=$headers/module.modulemap" "$scratch/app/"*.swift
xcrun swift-format lint --strict apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift
git diff --check -- apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift
```

上面各项退出码均为 0。日志为临时目录中的 `core-build.log`、`typecheck-normal.log`、
`typecheck-fixtures.log`。并行修改开始时两次先后采到不匹配的 Core 和 Controller，重新
复制两者后完成验证。

同一临时目录的 `harness` 将 `Checks.swift` 附加到面板副本，以调用面板内部接口。
隔离 SQLite 目录、独立偏好域、假剪贴板和假快捷键均由 harness 持有。第一次运行复用了仍持有
独占锁的写入器，调整临时数据准备步骤后退出码为 0，共 17 项断言通过。

```sh
xcrun swiftc -j 4 -D DEV_PILOT_UI_FIXTURES -parse-as-library -swift-version 6 \
  -strict-concurrency=complete -warnings-as-errors -target arm64-apple-macos14.0 \
  -module-cache-path "$scratch/module-cache" -I "$products" -I "$headers" \
  -Xcc "-fmodule-map-file=$headers/module.modulemap" \
  "$scratch/app/"{ClipboardController,ClipboardHotKey,ClipboardPasteboard,ClipboardPreferences,DevPilotAppearance}.swift \
  "$scratch/harness/ClipboardPanel.swift" "$products/libDevPilotCore.a" -lsqlite3 \
  -o "$scratch/harness/panel-checks"
"$scratch/harness/panel-checks"
```

`harness/run.log` 记录五条件交集、未知来源、跨窗口时段、UUID 重排、过期视图编号的拒绝、
marked-text 键事件放行、写回原文、清除筛选、原 fixture 入口，以及在 560 点离屏宽度中
原生搜索框保留 20 点两侧边距。

实际输入法候选窗、全局 Carbon 快捷键、跨应用焦点交还，以及人工检查紧凑窗口中的筛选菜单，
仍需在原生交互环境中验证。
