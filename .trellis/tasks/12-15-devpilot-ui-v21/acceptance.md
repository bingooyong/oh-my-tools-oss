# DevPilot V2.1 原生界面重构验收

2026 年 12 月 15 日在 Apple Silicon、macOS 27.3（26C5056a）、Xcode 27.2（27B52）复核。行为基线为 `main` 的 `379a639` 和开工前工作树。独立复核用临时索引重建基线，树 ID 为 `a10db015ad00ac4f2bdfe3c21fa49cf64e3de3ae`。基线构建见 `ui-v21-native-final/baseline-build.log`。下文证据路径相对 `apps/mac-devpilot/build/evidence/`。

## 交付

- 本地通用 Release 位于 `apps/mac-devpilot/build/MacDevPilot.app`。App 和 Runner 均含 `arm64` 与 `x86_64`，部署目标 macOS 14。Debug 和 Release 构建、ad-hoc 签名及包结构检查均通过。包记录沿用应用版本 0.1.1（2）。
- 菜单三页、服务管理、监听检查器、设置、工作流编辑器、网关与有道、文件、剪贴板、快捷命令、智能休息和桌宠使用原生 SwiftUI。主要变更在 `Apps/MacDevPilot` 下的 `*View*.swift`、`ClipboardPanel.swift`、`QuickCommandPanel.swift`、`SettingsWindowController.swift`、`BreakOverlayCoordinator.swift` 和 `DevPilotAppearance.swift`。窗口和焦点仍由 AppKit 管理。隔离截图脚本与 Swift 夹具、原生回归和 Trellis 规范随源码交付。
- 开工前修改保留在工作树，补丁 SHA-256 为 `aa72623bea00f5ac471472ef950ac2278f525ba94333cd46fc5afd363241f4c8`。Core、PetKit 和 Runner 源码沿用行为基线。前次异步图片预览、取消过期请求以及非激活面板保留回归用例。新外观偏好使用独立键，旧智能休息动态主题在缺少新键时仍生效。
- 设计 ZIP SHA-256 为 `725238acd11fe1912391debe6b1e68005a83e2df555144bdcc03f7affcf64aee`。已审阅任务书、审阅报告、55 份 PNG 与同号 SVG、令牌、设计参数和 HTML 原型。ZIP 缺少任务书命名的两份 CSV。从审阅报告重建 52 条核对项，新增 4 条表外既有能力，并用图号、任务书尺寸和原图哈希登记截图。

## 功能验收

[56 条功能映射](research/feature-matrix.csv) 记录原入口、状态与副作用、新操作位置、回归以及覆盖范围。当前夹具使用独立偏好域、临时资料和模拟服务。前台结果按各轮的代码和实际执行范围记录。

| 检查 | 当前结果 | 证据 |
| --- | --- | --- |
| Debug、Release、签名与冒烟 | 两配置、两架构构建通过。App 与 Runner 签名、部署目标、包内资源和 Runner 参数拒绝检查通过 | `ui-v21-continuation/final-acceptance/bundle-r3/` |
| Core、PetKit | 693 与 18 项通过。Core 运行三份上游 Alfred 包的夹具，专项性能套件由独立开关控制，本轮跳过 | `ui-v21-continuation/core.log`、`ui-v21-continuation/pet-kit.log` |
| Alfred 工作台 | 173 条断言通过。设置导入 Base64、UUID、Password Generator，编码往返保留原字节，UUID 显式复制通过，密码使用隐藏的临时剪贴板。十轮切换验证唯一可见面板、窗口顺序和回焦。真实目录选择器取消后回到工作台 | `ui-v21-continuation/final-acceptance/alfred-r3/result.json` |
| 设置与服务 | 前台设置窗口复用、未信任服务入口、独立脏草稿、模拟停止确认与取消、850 pt 窄窗口服务深链接、精确冲突监听查找、端口关闭时返回、删除来源服务后回列表并显示说明均通过。服务、Chrome 和登录项使用夹具 | `ui-v21-continuation/final-acceptance/settings-r6/settings-window-result.json` |
| 快捷键及外观 | 原生 Carbon 注册与定向回调 48 条断言通过。窗口局部事件验证剪贴板恢复及移除、文件和工作台录制取消、冲突回滚和屏保录制失焦。真实外观控件验证密度与菜单宽度各自保存、跟随系统保留皮肤、恢复外观默认 | `ui-v21-continuation/carbon/clipboard-hotkey-result.json`、`ui-v21-continuation/settings-layout/actual/fixture-failures.json` |
| 监听管理 | 11 项模型检查通过，含放弃排队的冲突查询时保留原筛选和菜单查询。原生确认点击和取消焦点通过，实际菜单键盘和 VoiceOver 待验 | `ui-v21-continuation/final-acceptance/ports/ports-native-result.json` |
| 剪贴板 | 32 条预览断言通过，覆盖像素、alpha、选择切换、关闭重开、取消和失败。前台工作台传递查询和选中记录 UUID 通过 | `ui-v21-continuation/clipboard-preview/clipboard-preview-result.json`、`ui-v21-continuation/final-acceptance/alfred-r3/result.json` |
| 文件搜索 | 100,000 路径合成用例的 Core 首批与增量查询 p95 分别为 86.13 和 83.23 ms，单次冷建索引 3.87 s。应用首屏、独立冷启动分布和 Intel 待验 | `ui-v21-continuation/file-search-performance.json` |
| 智能休息 | 73 条断言通过。注入调度信号后，用生产计时器和当前物理显示器完成 60 秒和 180 秒休息，记录完成且关闭全部覆盖层。还覆盖紧急双 Esc、独立屏保、终止清理和模拟多屏 | `ui-v21-continuation/smart-break/result.json` |
| 桌宠市场 | 7 条隔离断言通过，使用合成市场资源 | `ui-v21-continuation/pet-market/pet-market-result.json` |

## 视觉验收

本轮使用同一份 Swift 源码与 Release 编译资源拍摄全部 55 个 2× 设计状态，夹具失败为 0。三份补图为工作流关键词 `S03-keyword`、有道 `S04-youdao` 和 360 × 640 pt 的休息倒计时竖幅 `R02-portrait`。每个设计状态存有原生图、参考裁切、三栏对照、差值图和逐项记录。参考裁切之后无额外遮罩，55 张原生图均符合指定尺寸。[状态、截图与差异](research/screens.csv)

| 复核结果 | 张数 |
| --- | ---: |
| 全图严格通过 | 0 |
| 生产状态已对照，仍有差异 | 53 |
| 隔离预览已对照，仍有差异 | 2 |
| 缺少指定尺寸的截图 | 0 |

W400、W540 智能休息主按钮色块离参考边界最多 1.5 pt，M08 内联详情离参考边界最多 1.5 pt，S11 基本信息卡上缘离参考 0.5 pt。R01–R03 的计时数字亮区离参考最多 0.5 pt。K03 保留四个已注册入口，唤起方式卡片底边比参考低 56.5 pt。S11 保留驱动类型字段，其运行环境卡比图稿低约 34.5 pt，原生开关在离屏窗口显示为非活动色。其他差异含监听详情字段与排序、图标、文字光栅和页脚动作。S14/S15 使用合成信息演示发送前检查和建议，生产交互仍按原有入口及权限执行。完整对照、审阅拼图和源码、资源及构建包哈希见 `ui-v21-continuation/final-acceptance/visual-r3/`。

独立复核发现服务截图侧栏缺五个入口、会议模式下拉箭头缺失，以及后续捕获中文件页在标称宽度退成单栏。最终截图包含 11 个设置入口，显示会议下拉箭头，S06 在 1280 pt 窗口保留双栏，搜索授权、重建、撤销及权限入口沿用原动作。

## 工作流窗口放大复验

2026 年 12 月 15 日在上述本机运行 `verify-alfred-assistant.py --workflow-window-only --alfred-packages`，传入 Base64、UUID 和 Password Generator 的原始包。最终源码连续两轮各通过 25 条专项断言。设置从手动缩小的 840 × 570 pt 扩至 1472 × 860 pt，复用同一窗口，保留用户手动放大的尺寸。920 × 712 pt 窗口中的画布为 540 × 446 pt，扩展后为 848 × 594 pt。独立窗口的画布从 1046 × 671 pt 增至全屏的 1366 × 816 pt。两个窗口通过原生绿色按钮进入全屏并收到退出通知。测试重新聚焦窗口后继续操作，返回内嵌编辑时保留同一个未保存名称。报告和截图见 `ui-v21-workflow-window/focused-final/` 与 `ui-v21-workflow-window/focused-final-repeat/`。

本地通用 Release 已重新打包，App 与 Runner 的双架构和严格签名复查通过，`smoke.py --bundle-only` 通过。当前 `/Applications` 安装副本的可执行文件哈希与新包不同。此次在隔离前台夹具验证窗口行为，实体多屏仍待测。全量 Alfred 复跑未通过跨应用激活检查，独立 Settings 套件复跑未通过剪贴板回焦检查。见 `ui-v21-workflow-window/full-release-source/result.json` 和 `ui-v21-workflow-window/settings-r2/stderr.txt`。

## 当前界面与快捷唤起复验

按提示词规定，以同状态 PNG 和 SVG 为视觉基准，JSON 用于核对设计参数，HTML 用于核对导航意图。当前 Swift 源码与 Release 资源重新输出 55 张同尺寸对照和 3 张补图。夹具失败和尺寸错误均为 0。53 张生产状态和 2 张预览均有可见偏差。S03 继续使用三栏、画布与检查器，用户后续要求的独立窗口和全屏另有前台截图。S14/S15 仍为隔离预览。原图、实际、差值、像素统计及输入哈希见 `ui-v21-current-audit/visual/` 和 `ui-v21-current-audit/provenance.json`。

独立视觉复核在 S03 测得主要分栏和测试条距设计约 1 pt，节点与检查器细节仍有差别。S02 缺少图稿中的冲突警示和未核验归属标识。S12 的实际监听地址、PID 和归属需要进入监听页查看。详见 `ui-v21-current-audit/visual-review.md`。

本轮完整 Alfred 前台夹具通过 194 条断言。外部应用在前台时，剪贴板和工作台置于该应用上方，已打开的设置保持在其背后。10 轮剪贴板到工作台及 Esc 回焦均通过，文件搜索快捷入口进入空文件搜索，真实目录选择器取消后回到工作台。独立 Settings 套件本轮的剪贴板同应用回焦也通过，此前超时见上一节。直接文件搜索入口的跨应用窗口顺序和实体组合键仍待实机验证。Carbon 注册、冲突及应用事件目标投递通过 48 条断言。本机当前会话的事件投递和辅助功能均不可用。结果见 `ui-v21-current-audit/alfred/result.json`、`ui-v21-current-audit/settings/settings-window-result.json` 和 `ui-v21-current-audit/carbon/clipboard-hotkey-result.json`。

进程映射显示当时运行的 PID 48152 仍使用仓库中上一轮打包的可执行文件，仓库中新包和 `/Applications` 安装副本各自具有不同摘要。当前结果覆盖以候选源码和资源构建的隔离夹具。三个版本的实测摘要见上述 provenance 文件。

## 待验收和回退

- 本机前台已复验设置、Alfred、智能休息和十轮面板切换。系统级物理热键、实体中文输入法、VoiceOver、实际菜单锚点、Intel、macOS 14、实体多屏及镜像、睡眠唤醒、真实 TCC 和系统辅助显示设置仍缺目标环境证据。状态栏探测定位到隔离 MenuBarExtra 的按钮。AppKit 没有暴露可调用 action，当前会话无事件投递权限，130 次采样均未观察到弹窗。证据见 `ui-v21-continuation/final-acceptance/menu-anchor/menu-anchor-result.json`。两次设置复验曾在剪贴板回焦时超时，完整重跑通过。
- Trellis 保持进行中。视觉登记中的偏差和上述实机项目仍待验收。
- 本轮输出到仓库 `build/`。该包可与原安装副本分别保留。本地打包把上个包保存在 `build/local-package.*/previous-MacDevPilot.app`。若回退代码，从基线恢复本轮 UI、资源和测试文件时保留开工前补丁。新增外观键可由旧版本忽略，原用户偏好无需清空。
