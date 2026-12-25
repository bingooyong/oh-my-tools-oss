# 剪贴板输入框与默认配置验证

2026-12-25，时间均为 UTC。基线 `5f40964eaf39272c177f95c98d68a4cfbbbb184d`，分支 `bingooyong/feat-mac-devpilot-input`。macOS 27.3.1 (26C91)，arm64，Apple Swift 6.4.4。证据目录 `apps/mac-devpilot/build/clipboard-input-defaults/`，下文路径相对此目录，构建产物不进 Git。

## 历史和结论

- `git log --branches --remotes --tags -G 'field\?*\.(drawsBackground|backgroundColor|isBezeled|focusRingType)|let field = NSSearchField' -- apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift` 指向 `fde9e62`。P1 原生搜索框采用 40 pt 高度并写入 `palette.well`。P2 在 `770089e` 采用透明编辑区。`957cab9` 处理焦点与快捷键，`81d73b0` 处理筛选器。分支、stash 和可访问的 main、skate 工作区未发现已有的 P1 透明修复。已失效的 worktree 目录无法检查未提交内容。
- AC1 覆盖无焦点和聚焦状态。去掉背景、边框和焦点环，保留原生搜索及取消按钮。无边框控件进入编辑后可能将按钮区域也分配给编辑器，导致放大镜与光标重叠。键盘选择和鼠标编辑都采用原生搜索文本区域。检查了浅深色渲染、前台设置夹具的光标、已提交查询和输入法组词期间的按键处理。
- AC2–AC5 覆盖首次启动、新复制记录写入 SQLite、第 8 天重启恢复、第 30 天普通历史到期。旧偏好仅补缺失字段，保留已移除的快捷键。损坏偏好禁止采集、磁盘访问和快捷键注册。用户确认重置后保存关闭采集、仅会话、7 天及默认快捷键，保存失败保持锁定。自动 OCR 仍默认关闭。
- AC6–AC7 已更新规范、用户文档和 RepoWiki。Orca 独立检查复核了最终 13 个变更文件，未发现需处理的问题。

## 执行记录

| UTC | 命令或下方脚本步骤 | 退出码 | 证据 |
| --- | --- | --- | --- |
| 10:27 | `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --filter Clipboard --no-parallel` | 0 | `core.log` 报告 9 套 95 项通过，另有 `publishedPasswordGeneratorPreservesNotificationAfterClipboard` 标记跳过 |
| 10:48 | SDK 26.5 编译 DevPilotCore、DevPilotPetKit | 0 | `build26.log`、`pet26.log` |
| 10:51 | `python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py` | 0 | `sampler.log`，163 项断言 |
| 11:15 | 过滤与搜索 | 0 | `filtersF/clipboard-filters-result.json`，1,014 项断言，4 种主题 × 4 种宽度，113 张截图 |
| 11:15 | Alfred 全套合成夹具 | 0 | `alfredF/result.json`，274 项断言，含 10 轮焦点切换 |
| 11:15 | 原生图片预览 | 0 | `previewF/clipboard-preview-result.json`，39 项断言 |
| 11:15 | Swift 6 全部应用源码编译链接 | 0 | `linkF.log`，arm64 Mach-O，未启动 |
| 11:16 | 前台设置窗口夹具 | 0 | `settingsF.log`，34 张合成预览，见 `settingsF/clipboard-panel-image.png` |
| 11:16 | Xcode Debug arm64 | 1 | `xcodeF.log`，当前开发目录只有 Command Line Tools |
| 11:18 | 严格格式检查、差异检查、Trellis 校验 | 0 | 规范长度超过 32 KiB 自动注入上限，已直接读取磁盘文件 |

从仓库根目录执行。为防止并行编辑影响构建，将应用 Swift 源码、Tests 和原始验证脚本复制到 `verifyF`，Packages 链接到同一套 SDK 26.5 独立产物。用 `shasum -a 256 -c` 比对工作区，44 项一致，见 `manifest-final.log`。默认 SDK 27.3 的 SwiftUI 宏插件缺失，使用本机现有 SDK 26.5，未改动全局开发目录或替换应用代码。

```sh
d=apps/mac-devpilot/build/clipboard-input-defaults
xcodebuild -quiet -project apps/mac-devpilot/MacDevPilot.xcodeproj -scheme MacDevPilot -configuration Debug -destination 'generic/platform=macOS' -derivedDataPath "$PWD/$d/DerivedData" -skipPackageUpdates ARCHS=arm64 ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO SDK_STAT_CACHE_ENABLE=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES build
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
for package in DevPilotCore DevPilotPetKit; do
  swift build --package-path "apps/mac-devpilot/Packages/$package" --sdk "$SDKROOT" \
    --scratch-path "$PWD/$d/sdk26/Packages/$package/.build" -Xswiftc -warnings-as-errors
done
stage="$PWD/$d/verifyF"
base="$stage"
core="$stage/Packages/DevPilotCore/.build"
headers="$core/checkouts/Yams/Sources/CYaml/include"
xcrun swiftc -emit-executable -Onone -g -parse-as-library -module-name MacDevPilot \
  -target arm64-apple-macos14.0 -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
  -I "$core/out/Products/Debug" -I "$stage/Packages/DevPilotPetKit/.build/out/Products/Debug" \
  -I "$headers" -Xcc "-fmodule-map-file=$headers/module.modulemap" "$base"/Apps/MacDevPilot/*.swift \
  -L "$core/out/Products/Debug" -L "$stage/Packages/DevPilotPetKit/.build/out/Products/Debug" \
  -lDevPilotCore -lDevPilotPetCore -lDevPilotPetUI -lsqlite3 -o "$stage/MacDevPilot"
python3 "$stage/scripts/verify-clipboard-preview.py" --filters --output-dir "$PWD/$d/filtersF"
python3 "$stage/scripts/verify-clipboard-preview.py" --output-dir "$PWD/$d/previewF"
python3 "$stage/scripts/verify-alfred-assistant.py" --output-dir "$PWD/$d/alfredF"
python3 "$stage/scripts/verify-settings-window.py" --output-dir "$PWD/$d/settingsF"
(cd apps/mac-devpilot && shasum -a 256 -c build/clipboard-input-defaults/verifyF/sources.sha256)
git diff --name-only -z -- '*.swift' | xargs -0 xcrun swift-format lint --strict
git diff --check
python3 .trellis/scripts/task.py validate .trellis/tasks/12-25-macdevpilot-clipboard-input-defaults
```

- SHA-256，`verifyF/sources.sha256` 为 `0ea26696eee11a9d4dac7187428761a42ac1d920866a33f2979ad1474ec4a1e4`，`verifyF/MacDevPilot` 为 `8a2bc800700aa08f21e5b90561005015605c3e0986ab7213f57440bc94032991`。
- 此前前台设置夹具在 Ports 返回动作等待时超时，串行复跑通过。早期聚焦截图暴露图标重叠，修复后复核 `focused-final.png` 和 `clipboard-search.png`。补充的进程内鼠标编辑试验首次只发送按下事件，等待抬起时终止，补齐合成抬起后通过。
- 未启动已安装应用，未访问用户剪贴板或个人偏好。未验证完整 Xcode 应用包、签名交付、物理键鼠、实际输入法、VoiceOver 和系统授权对话框。
