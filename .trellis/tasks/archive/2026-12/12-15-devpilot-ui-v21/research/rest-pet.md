# Smart Break 和桌宠开工映射

开工基线 main 379a639，macOS 27.3（26C5056a）arm64，Xcode 27.2（27B52），目标 macOS 14 / Swift 6。开工时三个所管 Swift 文件干净。工作树另有剪贴板、快捷命令、原生 harness 和脚本改动。

| Review 核对项 | 旧所有者和状态 | 既有动作与副作用 | 新入口 | 回归与证据 |
| --- | --- | --- | --- | --- |
| F-A01 | `SettingsWindowController` 的 `.smartBreak`、`.pet` 和 `MacDevPilotApp` 的 Pet builder | 现有导航选择和保留窗口 | S07、S08 原栏目，S16 从 S07 的静默画面进入 | 设置普通和紧凑窗口保留深链接，根验收 |
| F-A03 | `ServiceMenuView` 页脚与 `PetMenuQuickBarView` | 桌宠开关、静音、Mini、角色市场等走原 actions；全局退出走根协调器 | 页脚由根与菜单所有者调整，桌宠条及回调延用 | 对照原 IDs 和普通桌宠状态 |
| F-A05 | 旧菜单宽度随端口页而变，Smart Break 本身不存宽度 | 独立尺寸和主题由共用外观提供 | M03、T13/T23/T33、W400/W540 正文读取 `devPilotPalette` / `devPilotDesign.menu` | 同一快照四主题、三宽度，根截图 |
| F-K05 | `ShortcutRecorderRow`、`CarbonSmartBreakHotKeyController`、`SmartBreakWindow`；`settings.shortcutEnabled/shortcut` | 原捕获、冲突恢复、暂停注册、取消及恢复默认；挂载可见性控制录制 | S07 的快捷键区与设置聚合快捷键页共用 recorder，M03 键帽显示真实绑定 | NativeSmartBreakHarness 的录制、禁用、Carbon 和退出用例 |
| F-R01 | `SmartBreakMenuView` / `SmartBreakPauseControls`，读取 `SmartBreakController.snapshot`、`settings`、`store.requiresRecovery` | `setEnabled`、`startBreakNow`、`pause(minutes:meeting:)`、`pauseUntilTomorrow`、`resume` 沿用原保存与调度 | M03/M06/M07 表盘、主按钮和原生暂停菜单，S07 现有开关及快照 | 计时一致，超过一小时格式，五个暂停选择、四个会议选择，恢复后独立原因继续生效 |
| F-R02 | `SmartBreakMenuView.screensaverCard`、`SmartBreakController.toggleScreensaver`、`BreakOverlayView` | 可独立使用前台屏保，定时休息活动中菜单按钮原先禁用；持续达到休息时长的手动屏保按现有规则可以记为完成，短屏保恢复旧工作剩余 | M03 底部，S07 快捷键与显示范围，R01/R03 真实本地时钟和前台屏保 | NativeSmartBreakHarness 的关闭提醒、快捷键、镜像和手动记录边界 |
| F-R03 | `SmartBreakSettingsView` 的 rhythm、smartPause、applications、presentation、history、recovery | `controller.save` 保持工作 15–240 分钟、休息 1–10 分钟、提醒 0–60 秒、显示、提示音、暂停规则和记录；恢复先备份。当前 `snooze()` 仅存在控制器和核心中，基线 UI 无按钮调用，轻通知为 click-through | S07 首屏分组与后续详细分组，前置警告期内可从菜单调用已有五分钟延后 action，覆层保持无按钮 | NativeSmartBreakHarness 和 Core Smart Break 测试，核对保存、历史和恢复状态 |
| F-R04 | `BreakOverlayCoordinator.render/dismiss`、`SmartBreakWindow`，显示拓扑和会话身份；双 Esc 窗口 1.5 秒，手动开启快捷键后 Esc 忽略 | 镜像、锁屏、会话、关闭和退出沿现有协调器；窗口级键盘退出及窗口属性由旧代码掌握 | R01–R03 重绘原 NSHostingView 内容，S16 使用设置拥有的预览 sheet | Synthetic displays / quit / Escape harness，需协调窗口测试 |
| F-R05 | 旧 `overlayTheme` 与 `ambientAnimationEnabled` 走现有 Smart Break 保存；旧叠层显示休息剩余、前台时钟和时长 | 仅视觉选项独立存储，预览以传参的合成读数呈现；Still-Lake 和低亮组合不会触及系统亮度和 scheduler | S16 的渲染、日期、静默时长、页脚选项，原主题卡与柔和动效仍可达；R01–R03 共用渲染 | 在 UserDefaults suite 中验证视觉选项隔离，覆盖实际剩余比例、皮肤和可选内容 |
| F-X01 | `PetSettingsView.preferenceBinding`、`PetStageCoordinator`、`PetMarketController`、现有导入和 radar bridge | 启用、倍率 2×/3×/4×、边角、Mini、自动隐藏、点击穿透、全屏、静音、0 FPS、来源与市场、安全验证、拉取/安装、拖放、重置、复制均通过旧回调 | S08 左设置 / 右现有角色预览，市场和导入仍为三原真页签，S08 的提示音参考稿用已有静音角标控制 | NativePetMarketHarness、PetKit；实际提示音开关和示例百分比在基线没有等价语义 |
| F-X02 | `controller.errorMessage`、hotKey error、store recovery、`market.installMessage/installError`、无角色、加载、来源及恢复状态 | 读取原始状态与条件 | 原 AX IDs 和真实状态移入新版容器；样例时钟仅用于预览 | 静态扫描和异况路径，根截图 |
| F-X03 | `SmartBreakVisibilityRelay`、`BreakOverlayCoordinator`、`ShortcutRecorderRow`、`PetPackPreviewView` / AppKit occlusion | 原订阅、退出、teardown、预览暂停边界 | 同一挂载生命周期，预览设置 sheet 按设置可见性关闭 | NativeSmartBreakHarness / NativePetMarketHarness，需协调窗口测试 |

所管素材逐对查看 PNG 与 SVG。M03、M06、M07、T13、T23、T33 为 480×640 pt，W400/W540 为 400×560 和 540×680 pt，S07/S08/S16 为 1280×800 pt，R01/R02/R03 为 1440×810 pt 参考比例。坐标取配对 SVG，尺寸与语义色取令牌，HTML 供路由和选项含义参考。静湖为独立无字原件，原生视图画文字与表盘。具体构建与回归结果在实现后追加。

## 交付与验证

- M03、M06、M07 和四主题、三档宽度复用同一 Smart Break 菜单正文。暂停列表使用同一动作枚举，五个原选项均可用。选项比 M06 参考多两条。会议保留原生系统菜单和四个时长动作。
- S07 将原计时、提醒和自动暂停设置放在主面板，仍可访问快捷键、显示范围、原主题与柔和动效、暂停条件、应用规则、历史和恢复。有效警告期的延后按钮调用现有五分钟动作。S16 从「静默画面」进入，原计时设置可返回。
- R01–R03 用同一原生画面组件读取时钟、会话快照和真实剩余比例。设置预览使用局部快照。独立的外观设置包含日期、静默时长、底部提示、低亮屏保及背景。首次读取外观设置时沿用原休息主题和动效，静湖可在背景选项中独立选择。实际手动屏保另显示退出说明。
- S08 用真实桌宠图像、倍率、偏好和角色库替代设计示例。桌宠外观预览使用原有角色与动画能力。S08 主卡片使用现有静音和全屏隐藏偏好，保留市场与来源、偏好详情、雷达及恢复。
- 2026-12-15 本机离屏验证使用 \`verify-ui-v21.py --group Rest\`，真实 SwiftUI 视图、独立偏好域、合成调度时钟、假显示信号和禁网桌宠加载器。14 张原生图和 2× 对照输出于 \`/tmp/devpilot-v21-rest-final\`，\`actual/fixture-failures.json\` 为 \`{}\`。夹具核对 52:55 / 07:05、会议暂停、02:42 剩余休息、00:01 静默时长、超过一小时格式、无效比例和外观隔离。
- Swift 6 / arm64 / macOS 14 严格类型检查与离屏夹具编译通过，\`swift-format lint --strict\` 和 \`git diff --check\` 通过。既有 Smart Break Core 40 项及 PetKit 18 项通过，两组使用本机现有测试产物。沙盒扩展提示出现后离屏程序正常退出并写齐捕获。
- 升级回归使用独立偏好域，预存呼吸光环及开启的动效，并启动一次模拟定时休息。背景键缺失时仍启用原主题渲染，选择静湖时只修改外观键，清除后恢复原主题渲染。此次 Rest 离屏运行通过，14 张截图及空的 `fixture-failures.json` 位于 `/tmp/devpilot-rest-upgrade.ESf8FR/actual`。
- 剩余视觉差异为原生控件、字体和共享菜单页脚。M06 额外两项和 S08 的真实桌宠状态来自仓库实际功能。实机全局快捷键、窗口焦点键盘交互、多屏、睡眠与切会话交由协调者串行核对。
