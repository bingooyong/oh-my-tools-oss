# Research: Smart Break upstream references

- Query: 提取 Stretchly、Entracte、ZenBreak 的休息 UX、抑制、恢复和显示器策略，作为现有 DevPilot 模块设计的参考；不复制代码、不引入运行时依赖。
- Scope: mixed — 上游 README/源文件与本仓库菜单栏、设置及生命周期入口。
- Date: 2026-11-12

## Findings

### 本仓库接入边界

- `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:9`：现有 `MenuBarExtra(.window)` 承载服务菜单；菜单栏保持图标，不新增应用或独立常驻进程。
- `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:48`：`MaintenanceApplicationCoordinator` 拥有比菜单弹层更长的生命周期，是模块组合入口；调度不能依赖菜单是否打开。
- `apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift:45`：保留单个设置窗口，所有设置入口共用；Smart Break 宜作为现有 pane 加入。
- `apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:7`：菜单已有服务/端口分区和底部设置/退出入口；增加紧凑状态及暂停入口，不改变现有服务控制语义。

### Stretchly

来源：<https://github.com/hovancik/stretchly>，本次读取 `trunk` 分支（非固定版本）；API 元数据声明 BSD-2-Clause，Electron 跨平台实现。本次只借鉴行为，不迁入 Electron 或代码。

- [README.md](https://github.com/hovancik/stretchly/blob/trunk/README.md) 第 138–156 行：默认 Mini/Long 双层休息，提前提醒，允许延后与跳过；菜单展示当前状态；空闲及 DND 暂停。
- 同文件第 202–225 行：时长、提醒、严格模式、倒计时窗口、声音、自然休息、多显示器、DND 是独立配置维度。
- 同文件第 308–314 行：空闲与 DND 的轮询频率影响能耗；不能仅因上游有 DND 能力就假定 macOS 原生有通用公开 API。
- 同文件第 344–359 行：定时暂停、直到早晨、无限暂停并存；无效配置回退，不取消用户保留的手动控制。
- 同文件第 417–426、505–509 行：显示窗口的屏幕选择与内容显示屏幕是两件不同的事；支持主屏/光标屏/全部屏。Smart Break 用户明确要求默认主屏，因此不继承 Stretchly 的 `allScreens: true` 默认值。
- 同文件第 428–500 行：应用排除基于运行程序/命令子串，不是前台会议语义；不能照搬，否则后台 Zoom 或宽泛名称就可能永久暂停。
- [app/utils/defaultSettings.js](https://github.com/hovancik/stretchly/blob/trunk/app/utils/defaultSettings.js) 第 6–26、37–42、52–66、75–76 行提供上述默认值的源码证据。

适合借鉴：提前提醒、明确延后操作、状态可见、空闲视作自然休息、显示器策略可配置。暂不扩大到 Mini/Long 双计时、健康惩罚、图片背景、全局快捷键等用户未要求的功能。

### Entracte

来源：<https://github.com/drmowinckels/entracte>，本次固定 tree `a96a4dfe30a1a4acc122fa2ca6579c83334a4c29`；API 元数据声明 Apache-2.0，Tauri 2 + React。仅作为行为参考。

- [README.md](https://github.com/drmowinckels/entracte/blob/a96a4dfe30a1a4acc122fa2ca6579c83334a4c29/README.md) 第 37–48 行：DND/摄像头/空闲/工作时间抑制；托盘 15m/30m/1h/2h/4h/明早/无限暂停；暂停条纹图标；主屏/全部/光标屏；不切换 Spaces 的覆盖窗口；预告与可选轻量窗口。
- 同文件第 64 行：本地保存完成/跳过/抑制统计；Smart Break 可采用有界本地事件而非上传行为或记录应用活动细节。
- 同文件约第 121 行：单一 scheduler 是控制中心，菜单/CLI/设置向它输入，overlay/history 为下游输出。适合本项目的单会话状态机。
- [src-tauri/src/scheduler/pause.rs](https://github.com/drmowinckels/entracte/blob/a96a4dfe30a1a4acc122fa2ca6579c83334a4c29/src-tauri/src/scheduler/pause.rs) 第 9–17、31–46、61–123 行：运行时使用单调截止时间；持久化手动暂停时另用 epoch 日期；重启时过期暂停恢复。可借鉴“双时钟用途分离”，不把工作进度或未完成休息跨启动恢复。
- **不可照搬的摄像头技术**：[src-tauri/src/camera.rs](https://github.com/drmowinckels/entracte/blob/a96a4dfe30a1a4acc122fa2ca6579c83334a4c29/src-tauri/src/camera.rs) 第 23–42、97–112 行使用 AppleCameraAssistant/Control Center 的系统日志格式识别摄像头活动。这依赖实现细节及日志内容，不满足本任务“优先公开 API、不要未经授权系统监控”的约束。Smart Break 应采用公开 AVFoundation 使用状态与 unknown 降级，不订阅系统日志流。

### ZenBreak

来源：<https://github.com/ShubhamJhasolemn/ZenBreak>，本次固定 tree `7599536bec3377d287b881e1830f97c3ae467265`；GitHub API 未返回 license 信息，因此不复制任何代码。

- [README.md](https://github.com/ShubhamJhasolemn/ZenBreak/blob/7599536bec3377d287b881e1830f97c3ae467265/README.md) 第 15–31 行：预告操作、休息界面、Smart Pause 分类及 120 秒恢复缓冲。用户明确保留紧急退出，因此不采用上游 Hardcore “no skip at all” 模式；也不继承默认全屏覆盖全部显示器。
- 同文件第 69–78 行声明会请求辅助功能/摄像头/麦克风/屏幕录制权限。Smart Break 不应以复刻功能为理由增加这些权限，尤其不能为了所谓屏幕共享检测申请录屏权限。
- 同文件第 122、153 行分别描述 wall-clock delta、5 秒轮询，但源码实际不同（下条）；README 能力描述不是已验证实现证据。
- [ZenBreak/SmartPause/SmartPauseManager.swift](https://github.com/ShubhamJhasolemn/ZenBreak/blob/7599536bec3377d287b881e1830f97c3ae467265/ZenBreak/SmartPause/SmartPauseManager.swift) 第 73 行实际定时为 2 秒；第 87–96 行集中选择抑制原因，第 102–149 行管理冷却计时。Smart Break 应采用事件通知优先、低频补充与明确单一状态机，避免多个检测器各自启动恢复定时器。
- [ZenBreak/SmartPause/MeetingDetector.swift](https://github.com/ShubhamJhasolemn/ZenBreak/blob/7599536bec3377d287b881e1830f97c3ae467265/ZenBreak/SmartPause/MeetingDetector.swift) 第 13–14、27–44 行只检查 AVFoundation 摄像头/麦克风状态；源文件自身没有证明 README 声称的前台应用及浏览器会议名覆盖。其关于属性弃用的注释也不能作为 API 准确依据，需以当前 Apple SDK 为准。
- [ZenBreak/SmartPause/ScreenRecordingDetector.swift](https://github.com/ShubhamJhasolemn/ZenBreak/blob/7599536bec3377d287b881e1830f97c3ae467265/ZenBreak/SmartPause/ScreenRecordingDetector.swift) 第 8–18、47–64、76、100–112 行是已知应用与 `CGWindowListCopyWindowInfo` 窗口名启发式，不能证明全局屏幕共享状态。Smart Break 应明确“不支持可靠全局检测”，使用前台 bundle ID 和手动会议模式兜底，不采集窗口标题。

## 建议的 UI 与验收重点

1. 设置页分成“节奏 / 智能暂停 / 显示与控制 / 本地记录”；置顶总开关与当前状态。默认关闭；60 分钟工作、1 分钟休息、10 秒预告；1/3/5 分钟快捷项。总开关关闭立即清理窗口与检测任务。
2. 菜单使用紧凑 Smart Break 卡片：状态、剩余时间、会议模式、暂停/恢复。图标保持现有大小且不添加名字；暂停状态可在菜单内用图标与文字明确显示。
3. 主屏覆盖采用现有原生窗口，不切换 Spaces。倒计时用等宽数字与低刺激深色背景；开始/预告/完成不播放默认声音。不加背景点击关闭；始终保留显式紧急退出。
4. 预告和覆盖共用当前会话 ID。摄像头、镜像或会议前台信号在预告/休息期间出现，也必须立即撤掉窗口；快速多次变更只产生一次关闭。
5. 自动抑制保留工作余量；恢复后 120 秒缓冲，缓冲不制造任务积压。长空闲视作自然休息，返回重建工作区间。重新启动只恢复配置/明确的手动暂停，不恢复旧 overlay。
6. 镜像与外接必须分别验收：仅插显示器默认继续；镜像禁止覆盖；断开/换主屏不得留下旧屏窗口。虚拟显示器不应自动归类为正在分享。
7. 测试分层清楚：纯状态机可注入时钟；真实 AppKit 窗口/关闭/重开/退出必须用隔离 native harness；摄像头使用中、镜像、休眠/唤醒等无真实场景证据时标记未验证，不能用注入 signal 代替通过。

## Related specs

- `.trellis/spec/mac-devpilot/native/index.md` — Swift 6、双架构构建、真实证据。
- `.trellis/spec/mac-devpilot/native/contracts.md` — App 集成边界、图标、测试只使用自有资源。
- `.trellis/spec/mac-devpilot/native/lifecycle-settings.md` — 单设置窗口、隔离 harness、不把用户已安装 App 当测试 fixture。

## Caveats / Not Found

- 上述上游代码没有在本机运行；来源核查不能证明真实 macOS 行为。
- Stretchly recursive tree 请求超时，README 与 defaults 文件读取成功；使用 `trunk` 动态链接，未取得固定 commit。
- Entracte `src-tauri/src/display.rs` 与 ZenBreak `FullscreenDetector.swift` 的 raw/contents 请求均因 TLS EOF 失败；本报告不声称核查它们的具体显示器/全屏实现。
- 不从参考项目推断通用屏幕共享、DND、锁屏或屏保检测可靠性；以 Apple 公开 API 研究为准。
