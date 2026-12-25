# Mac DevPilot 验证指南

以下命令从仓库根目录执行。选择与改动有关的测试，记录退出码和对应源码或构建包的标识。验证脚本的本地输出位于 `apps/mac-devpilot/build/evidence/`，该目录由 Git 忽略。

## 核心、构建与包

```sh
apps/mac-devpilot/scripts/verify.sh unit
apps/mac-devpilot/scripts/verify.sh build
apps/mac-devpilot/scripts/verify.sh bundle
```

- `unit` 以 warnings-as-errors 串行运行 [DevPilotCore 测试](../Packages/DevPilotCore/Tests/)。按与 CI 相同的方式准备 tmux 和 Node.js。
- `build` 分别构建 arm64、x86_64 的 Debug 和 Release。随后 `bundle` 校验当前架构的 Debug 应用包与 Runner。两项包检查 `bundle` 和 `smoke` 均避免启动 DevPilot。交付用通用包的签名和哈希另按[发布流程](../docs/RELEASE.md)核验。
- `scaffold` 顺序执行 `unit`、`build` 和 `smoke`。`all`、`contract`、`integration`、`ui` 仍保留为 BLOCKED。生产 XCUITest 入口 `native-ui` 仍会在启动 App 前由 [XCUITest 保护](UITests/)阻断。使用下面可独立运行的原生夹具验证实际交互。

桌宠独立包使用 SwiftPM 测试。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotPetKit
```

## 原生行为

原生脚本从 `.build/out/Products/Debug` 链接当前源码的 Core 产物。使用支持 Swift Build 的 SwiftPM 工具链。会自行构建 PetKit 的脚本需要所选工具链默认使用 Swift Build。涉及前台窗口、焦点和 Carbon 注册的夹具在已登录的 macOS GUI 会话中串行运行。

```sh
swift build --build-system swiftbuild --package-path apps/mac-devpilot/Packages/DevPilotCore
python3 apps/mac-devpilot/scripts/verify-settings-window.py
python3 apps/mac-devpilot/scripts/verify-clipboard-hotkey.py
python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py
```

| 改动范围 | 脚本 |
| --- | --- |
| 设置窗口、服务冲突导航、剪贴板回焦 | [verify-settings-window.py](../scripts/verify-settings-window.py) |
| 文本和图片采样、配额、跨页选择与按需预览 | [verify-clipboard-sampler.py](../scripts/verify-clipboard-sampler.py) · [verify-clipboard-preview.py](../scripts/verify-clipboard-preview.py) |
| 搜索框、收藏和固定筛选、浅色开关可读性 | [verify-clipboard-preview.py](../scripts/verify-clipboard-preview.py) 加 `--filters --output-dir apps/mac-devpilot/build/evidence/clipboard-filters`，按[验收条件](../../../.trellis/spec/mac-devpilot/native/clipboard.md#filter-contrast-and-layout)复核 64 个筛选状态、48 张空白、已输入和聚焦的搜索框截图及开关截图 |
| Carbon 注册、冲突及定向回调 | [verify-clipboard-hotkey.py](../scripts/verify-clipboard-hotkey.py) |
| 工作台、授权目录、Alfred 导入与工作流窗口 | [verify-alfred-assistant.py](../scripts/verify-alfred-assistant.py) |
| 监听列表、确认和终止保护 | [verify-ports-ui.py](../scripts/verify-ports-ui.py) · [verify-ports-lsof.py](../scripts/verify-ports-lsof.py) |
| 托管进程、独立 tmux 与 Runner | [verify-managed-runtime.py](../scripts/verify-managed-runtime.py) |
| 智能休息、桌宠与宠物包 | [verify-smart-break.py](../scripts/verify-smart-break.py) · [verify-pet-companion.py](../scripts/verify-pet-companion.py) · [verify-pet-market.py](../scripts/verify-pet-market.py) |

工作流导入的前台用例通过 `--alfred-packages` 接收 Base64、UUID、Password Generator 三个原始包，按此顺序传入路径。`--workflow-window-only` 可单独检查窗口、全屏及草稿交接。涉及登录项、服务启停和剪贴板数据的自动化使用隔离夹具。测试时使用合成文本、图片和凭据，并按原生工程指引保留隔离边界。 [原生 AGENTS.md](../AGENTS.md)

Carbon 定向回调与真实键盘组合键交付分别记结果。验证剪贴板、工作台或文件搜索的快捷唤起时，先打开 DevPilot 设置，再切换到另一个应用。记录目标面板及设置窗口的位置、输入焦点以及 Esc 后回到的窗口。实际组合键、输入法、VoiceOver、TCC、多屏和设备兼容性根据改动在目标环境验证。

## 剪贴板操作、工作流与 Bot 回归

按上文构建 Debug Core 后，从仓库根目录运行以下命令。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --filter ClipboardTextTransformTests
python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py
python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py --clipboard-handoff-only
python3 apps/mac-devpilot/scripts/verify-settings-window.py
```

采样夹具用假投递器核对权限、目标与剪贴板变化、延迟读取、重试、确认、过期、睡眠及原图复制。独立交接检查用模拟模型和网关核对单次载荷、授权、配置变化、拒绝及取消。设置窗口需要连续前台焦点，使用具名剪贴板检查组字、操作快捷键、Esc 和回焦。以本次生成的报告和断言判定结果，失焦时查看运行目录的 `clipboard-focus.txt`。

完整窗口验收请串行执行 `verify-settings-window.py` 和带三个原始包的 `verify-alfred-assistant.py`。设置夹具分别走面板按键与剪贴板独占快捷键回调，覆盖组字期间的拦截、入队、复制队首和返回原窗口。Alfred 夹具让另一个进程的 `NSTextView` 在持有焦点时从本次专用具名板读取带恢复标记的文本，回写回执后逐字节比对，再连续切换面板 10 轮。两套夹具都保存 `clipboard-focus.txt`，遇到第三方应用切前台时保留该轮记录，在桌面空闲后复跑。实际辅助功能授权下的 ⌘V 投递需要另行验证。


现场验收使用空白测试文档和合成图文。依次测试纯文本、原图、待确认时重新打开队列、延迟粘贴、撤销权限后的手动复制、输入法候选和 VoiceOver。在兼容设备上单独记录 Apple 本机模型是否真正完成推理。

## 剪贴板整理、备份与 OCR 回归

按上文构建 Debug Core 后，运行 `verify-clipboard-sampler.py`。夹具在临时库和独立偏好中生成中英文 PNG，使用系统 Vision 验证单图识别、批量取消和重建、新图自动识别、组合检索，以及加密导出、过期确认、合并和替换恢复。首次加载系统识别模型可能较慢。用 `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --filter Clipboard` 覆盖迁移、敏感内容拒收、错误密码、截断和篡改。手动验收时用合成图文检查编辑器中输入法组词、Esc、快速复制抑制、分组更名及文件选择取消。

## 剪贴板大库回归

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --filter Clipboard
/usr/bin/time -l swift test --skip-build --package-path apps/mac-devpilot/Packages/DevPilotCore --filter largePermanentLibraryPagesAndReportsTimeAndResidentMemory
python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py
python3 apps/mac-devpilot/scripts/verify-clipboard-preview.py
```

单独运行压力用例，记录开库、分页 P95、深页筛选、写入后刷新和进程 RSS。合成图片 BLOB 用于测量存储，预览夹具另用真实 PNG 验证像素、降采样及复制。前台焦点与输入法检查需要已解锁的图形会话。

## 视觉对照

复现 V2.1 截图时，使用同时包含 `scripts/verify-ui-v21.py`、`Tests/VisualV21Harness/` 和对应 Trellis `research/screens.csv` 的 V2.1 源码快照。脚本和夹具的路径相对 `apps/mac-devpilot/`。Python 需要 Pillow，参考图来自外部设计包。使用同一份源码构建 Debug Core、PetKit 和应用资源，并在空的输出目录保存同轮证据。

```sh
swift build --build-system swiftbuild --package-path apps/mac-devpilot/Packages/DevPilotCore
swift build --build-system swiftbuild --package-path apps/mac-devpilot/Packages/DevPilotPetKit
apps/mac-devpilot/scripts/build-app.sh --configuration Release --local
python3 apps/mac-devpilot/scripts/verify-ui-v21.py \
  --design '<解包后与清单中参考图路径对应的目录>' \
  --manifest '<screens.csv 路径>' \
  --app apps/mac-devpilot/build/MacDevPilot.app \
  --output-dir apps/mac-devpilot/build/evidence/ui-v21-review
```

夹具生成原生图、参考裁切、三栏对照及 `comparison.json`。脚本的 `review-pending` 表示参考图和截图已对齐到相同尺寸，视觉审阅仍需逐图记录差异。V2.1 的 S14 与 S15 是隔离预览。

每次新捕获同时保存 `provenance.json` 和原始 `capture-manifest.csv`，记录原始与暂存源码、生成入口、显式链接库、模块、资源、参考图和输出文件的 SHA-256，以及工具链、完整命令、UTC 和退出结果。脚本发现输入在运行中变化时失败并留下收据。更新逐图登记时保留该批次的清单副本。`--compare-only` 保留原捕获收据。

## 记录交付结果

为构建记录源提交和工作树状态、应用版本与构建号、签名方式和可执行文件摘要。做安装验收时，另行核对检测到的运行进程路径与安装副本，确认它们指向要验收的构建。记录观察到的操作结果、尚需实机验证的项目及证据路径。[阶段验收记录](../docs/ACCEPTANCE.md)
