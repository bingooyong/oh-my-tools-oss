# Smart Break SDD

## 集成边界

现有 MaintenanceApplicationCoordinator 持有一个 SmartBreakController，App delegate 在 launch 启动，在 applicationWillTerminate 同步 shutdown。菜单生命周期不拥有调度器。设置继续使用 SettingsWindowController，以依赖注入增加模块；现有 Services/Ports defaults 和 YAML 不变。

Core（SPM）拥有配置、版本化存储、本地有限历史、纯确定性状态机、信号和判定。App 层拥有公开 macOS 检测器、单个 tick task、AppKit 窗口和 SwiftUI 页面。所有 App 对象在 MainActor，窗口开关和状态转换无 await；单调时间用于计时，Date 仅用于暂停截止和历史。

## 状态转换

Disabled → Monitoring（显式 enable/启动已启用配置）；Monitoring → Warning（剩余 ≤ warning）；Warning → BreakActive（剩余为零且新鲜信号可展示）；BreakActive → Completed（休息时长结束）→ Monitoring（新周期）。任意启用态可进入 Paused 或 Suppressed，撤掉当前窗口；恢复需要 grace。Disable → Disabled；shutdown → Terminated（不可被残留回调复活）。

优先级：Terminated > Disabled > 手动暂停 > 智能抑制 > 恢复缓冲 > 休息/预警/工作。长间隔 tick、系统睡眠不把离线时间算工作。自然休息重置周期；自动抑制冻结剩余，若中断了休息则新完整工作周期。手动暂停/会议截止存于独立本地状态，在重启后仍有效，但不持久化调度状态或休息会话。

## 系统信号

- NSWorkspace 前台通知 + 前台 bundle ID，配置显式后台规则才读取 runningApplications。
- AVFoundation 枚举视频设备并查询 isInUseByAnotherApplication，不创建 capture session/input，不请求 capture access。不可判定显式 unknown。
- CGGetOnlineDisplayList、CGDisplayIsInMirrorSet/CGDisplayMirrorsDisplay、CGDisplayIsBuiltin；NSScreen 布局通知。镜像禁止覆盖，外屏独立选项。
- 公开 CGEventSource 空闲时长、NSWorkspace sleep/wake/screens/session 通知。
- 使用公开 NSApplication.currentSystemPresentationOptions 的 fullScreen 标记识别标准全屏；自绘 borderless/游戏靠应用排除规则。V1 不需要 AX 权限；不使用未公开锁屏键、CGS、DistributedNotification 私有名字或 AXFullScreen 字符串。
- 事件优先；启用时传感器低频 5 秒刷新，临近触发再验证；tick 1 秒仅计时/视图。关闭时计时、监视器及通知订阅全部移除。

## 窗口与恢复

BreakOverlayCoordinator 管理当前 session ID 对应的一组 borderless NSWindow。主屏使用 CGMainDisplayID 匹配 NSScreen，不能用跟随 key window 的 NSScreen.main 混淆。普通 floating 级别、fullScreenAuxiliary/canJoinAllSpaces，不使用屏保级别、presentationOptions、event tap、输入锁。全屏只是覆盖 screen frame，不切换系统全屏 Space。镜像 guard 在显示前再次检查。关闭销毁 hosting/闭包引用。退出不依赖异步调度。

镜像检测遍历全部 online displays，包括不可绘制的硬件镜像从屏；第二次枚举使用有余量的有限缓冲区，列表满额或身份无效时拒绝展示。窗口几何只选择清醒的可绘制屏幕。默认策略必须主屏清醒；全部屏幕策略只覆盖清醒的屏幕，不唤醒睡眠屏幕。仅外接屏睡眠不阻止在清醒主屏休息。

定时回调可能延迟；触发前采样不能只依赖固定 1 秒 tick 假设。临近阈值包含缓存信号的实际年龄，可能跨越预警/休息阈值的回调先采样后转换；不能先进入 BreakActive 再做自然空闲复核，因为已在休息期间的空闲不应中断休息。

## 存储与迁移

独立 devpilot.smartBreak.preferences JSON Data envelope，schemaVersion=1；缺失字段使用安全默认，范围和 bundle ID 有界验证。缺失配置 disabled；损坏/未知版本保留原字节、禁用调度，显式恢复时先备份再写入。原有 Services/Ports/UserDefaults 不改动。历史最多 200 条/30 天，仅本地简要统计；关闭不清空。手动暂停独立保存，关闭/重新启用清除过期运行状态。日期异常/未知状态不得制造立即弹窗。

## 风险

全局屏幕共享/Focus/所有锁屏不可准确检测；明确覆盖边界。摄像头/AX 不可用：unknown+可控降级。硬件场景有条件，模拟单元测试只证明决策，不证明 API。构建 ad-hoc、未公证，不发布。共享 API 在 research/interfaces.md，WP0 研究在 research/。
