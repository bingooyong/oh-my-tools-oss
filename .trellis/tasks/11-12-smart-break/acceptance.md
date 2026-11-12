# Smart Break 验收记录 — 本地候选版

日期：2026-11-12。结论：现有 DevPilot 中的增量实现、自动化验证及本地 universal DMG 已交付；**真实硬件场景尚未全部验收，任务保留 in_progress**。没有另建产品或休息后台进程。

后续安装：用户明确要求后，已于同日将该候选 Release 安装并启动于 `/Applications/MacDevPilot.app`。安装前备份完整，安装后偏好与 Application Support 文件内容不变；实际看到 Smart Break 设置页且功能关闭。见 `apps/mac-devpilot/docs/evidence/SmartBreak/installation.json`。下文“未安装”描述的是最初候选交付边界，硬件验收结果未因安装而改变。

## 交付索引

- [PRD](prd.md)、[SDD / 状态机 / 迁移](design.md)、[组件接口](research/interfaces.md)、[UI 规范](ui-design.md)、[实施计划](implement.md)。
- [工程审计](research/engineering-audit.md)、[Apple API 边界](research/platform-api.md)、[参考项目研究](research/reference-projects.md)、[独立审查与修复](research/review.md)。
- 使用说明：`apps/mac-devpilot/docs/SMART-BREAK.md`。
- 脱敏汇总：`apps/mac-devpilot/docs/evidence/SmartBreak/verification.json`；原始日志只保留在忽略的 `apps/mac-devpilot/build/evidence/`。
- 候选 DMG：`apps/mac-devpilot/build/SmartBreakCandidate-20261112/MacDevPilot-0.1.0-macos-universal.dmg`。版本号沿用开发中的 0.1.0，**不是已发布的 0.1.0 Release**；未创建新 tag、未上传或替换线上资产。
- DMG SHA256：`2d0ac308df8a5191d05e5b535eae2e26b90ea5f9e9c94bcdebc9f37ae42a67f2`。

## 执行环境与结果

真实宿主为 arm64、macOS 26.6.2、Xcode 27.2、Swift 6.4.2；一块内建未镜像显示器。Intel 与 macOS 14 仅构建覆盖，未运行验收。所有原生验证使用专属测试 App、独立 UserDefaults suite 和测试窗口，不启动已安装 App 或生产服务协调器。

| 检查 | 实际结果 | 证据与限制 |
| --- | --- | --- |
| Smart Break Core 专项 | PASS，32 tests / 3 suites | 注入时钟、策略与存储测试 |
| DevPilotCore 全量 | PASS，494 tests / 47 suites | Swift 6 warnings-as-errors；测试执行 37.160 秒 |
| 最终 Debug / Release | PASS，均 arm64 + x86_64 | `local-Debug.json` / `local-Release.json`；非 Intel 实机证明 |
| 原生 Smart Break | PASS，33 assertions + 退出检查 | `smart-break-native-final.json`；真实 AppKit 窗口/定时 Task 与注入信号分别记录 |
| 完整 60/180 秒窗口 | PASS，36 assertions | 实际 60.22 / 180.81 秒自动完成、窗口归零；真实时钟/窗口，明确注入 clear 传感器 |
| 原设置窗口回归 | PASS，50 个合成服务、11 张预览 | 保留窗口复用、保存不执行、停止确认/取消/键盘等原有契约 |
| 实际 CUA 设置交互 | PASS | 开启、60 分钟工作/3 分钟休息预设、会议 15 分钟、恢复缓冲、关闭；均在隔离窗口 |
| Swift-format / Ruff / plist / diff / task context | PASS | 严格格式、Python lint/format、项目语法与上下文文件验证 |
| Release DMG | PASS | 双架构、ad-hoc 签名、Runner 拒绝不支持请求、只读挂载、显式 payload 与文件摘要一致 |

CUA 的 Command-Q 在没有标准主菜单的测试夹具中未触发退出；关闭窗口后的 AX 读取超时，因此不把这两个动作算作退出成功。退出结论来自非交互原生夹具实际调用 NSApplication.terminate、delegate 清理报告及进程结束。没有声称完成真实生产 MenuBarExtra 点击或菜单栏暂停标记的像素验收。

最终退出探针在退出前使用真实 SystemSmartBreakMonitor：`phase=breakActive`、1 个休息窗口、13 个观察项；App delegate 收到退出通知后窗口/观察项均清零，调度进入 Terminated。为避免自动长时测试造成宿主空闲，只有隔离测试配置的 idle 检测临时关闭；摄像头、镜像及全屏安全检查仍生效。完整 60/180 秒测试中的 clear 传感器仍明确为注入，不与这一退出探针混淆。

## SB-001～020 映射

`Core` 表示确定性自动化；`Native` 表示真实 macOS 窗口/计时器/生命周期；`Injected` 明确表示模拟信号。各行通过范围不等于对应硬件场景已经全部通过。

| 编号 | 场景 | 已执行结果 | 尚缺证据 |
| --- | --- | --- | --- |
| SB-001 | 首次使用默认关闭 | Core + Native PASS，无窗口/监听；旧配置键不受影响 | 无 |
| SB-002 | 启用开始计时 | Core + Native + CUA PASS | 无 |
| SB-003 | 到时全屏 | Core 截止时间 + Native 实际主屏窗口 PASS | 长时间真实工作到期实测未跑 |
| SB-004 | 1 分钟自动结束 | Core 60 秒边界 + Native 完整等待 60.22 秒，自动撤窗/同会话完成历史 PASS | 无；clear 传感器为注入 |
| SB-005 | 3 分钟自动结束 | Core 180 秒边界/自然休息回归 + Native 完整等待 180.81 秒自动撤窗/记录完成 PASS | 无；clear 传感器为注入 |
| SB-006 | 总开关撤窗 | Native 同步撤窗、取消任务、停止采样 PASS；CUA 关闭 PASS | 无 |
| SB-007 | 会议模式 | Core + Native + CUA PASS | 无 |
| SB-008 | Zoom 前台 | Core 前台/后台精确规则 PASS；真实 NSWorkspace 读数有效 | 实际 Zoom 切换 NOT RUN |
| SB-009 | 摄像头占用 | Injected 抑制/撤窗 PASS；真实未占用读取有效 | 摄像头由其他应用实际占用 NOT RUN |
| SB-010 | 显示器镜像 | Injected 双重镜像 guard PASS；真实未镜像读取有效 | 实际镜像开关 NOT RUN |
| SB-011 | 外接扩展显示器 | Core 默认不暂停/显式选择暂停 PASS | 实际热插拔、扩展模式 NOT RUN |
| SB-012 | 会议后缓冲 | Core + Native + CUA PASS，保留剩余并缓冲 120 秒 | 实际视频会议结束 NOT RUN |
| SB-013 | 手动暂停 | Core + Native PASS，冻结倒计时、保存手动暂停 | 无 |
| SB-014 | 睡眠抑制 | Core 注入睡眠、长 tick 间隔 PASS；真实通知已注册 | 实际睡眠 NOT RUN |
| SB-015 | 唤醒不立即弹窗 | Core 注入恢复/缓冲 PASS | 实际唤醒 NOT RUN |
| SB-016 | 退出彻底停止 | Native 真实 App 退出后零窗口/任务/监听 PASS；生产 delegate wiring 审查 PASS | 实际产品菜单 Quit 的 CUA 点击未跑 |
| SB-017 | 重启不恢复休息 | Native 新 controller/store 重建 PASS，手动暂停保留、旧会话不恢复 | 产品进程重启操作未跑 |
| SB-018 | 多显示器策略 | Native 主屏尺寸 PASS；Injected 睡眠主屏、可用副屏、镜像拒绝 PASS | 真实多屏 NOT RUN |
| SB-019 | 权限降级 | Core unknown 安全暂停 PASS；真实摄像头授权前后均 notDetermined，无采集/权限请求 | 权限 denied 的设备行为未跑；本实现不使用 AX 或屏幕录制 |
| SB-020 | 快速状态竞争 | Core + Native PASS，一次有效会话、关闭后旧回调不复活 | 无 |

## 真实系统观察与性能样本

真实探针读取前台应用、HID idle、显示器及摄像头使用元数据，摄像头授权值前后均为 0（notDetermined），未采集媒体。启用时注册 13 个观察项，stop 后为 0。主屏窗口实际 frame 与系统主显示器匹配；原生定时 Task 在约 2.2 秒内推进倒计时，关闭后再等待 1.2 秒没有采样或窗口。CPU 和实际间隔见 `verification.json`，属于短时样本，**不是长时功耗/内存基准**。

两张截图来自测试 App 实际 NSView 渲染，只包含合成设置；截图里的 15 分钟工作、0 秒提醒是夹具参数，不是产品默认值。见 `apps/mac-devpilot/docs/evidence/SmartBreak/settings-smart-break.png` 和 `break-primary.png`。

## 问题清单

- P0：本轮未发现已确认的未修复源码问题。
- P1（已修复）：镜像枚举在热插拔时可能截断；延迟 tick 在 warning=0 时可能使用过时摄像头状态。独立审查、回归和最终构建通过。
- P2（已修复）：睡眠外屏错误阻止主屏休息；交互测试未就绪却接受早期 PASS；非交互测试超时上限过长。
- **P1 验收缺口：**实际摄像头占用、镜像、扩展/多屏、睡眠唤醒、真实会议/标准全屏切换仍为 NOT RUN。当前机器没有相应活动场景，不能用模拟断言关闭这些门禁。
- 其他待验收：产品菜单/重启点击、长时资源占用、Intel/macOS14。未宣称覆盖任意共享、Focus/勿扰、锁屏或屏保；这些公开 API 能力限制已有手动会议模式/应用规则兜底。

## 后续真实环境复测

可重复的完整原生时长验证：`python3 apps/mac-devpilot/scripts/verify-smart-break.py --full-durations`，约四分钟；该模式不会把摄像头/显示器注入信号变成硬件证据。

使用独立 macOS 测试账户中的候选 App，保持服务/登录自启关闭；不要把用户的已安装 App 或业务服务作为夹具。先确认默认关闭，再启用 60/1/10 配置并通过「立即休息」分别完整等待 1、3 分钟，记录开始/结束 UTC、窗口数、状态、配置、系统版本和实际步骤。

按顺序测试：Zoom 前台/后台；使用已有授权的视频应用打开和关闭摄像头；外屏扩展模式（默认继续）与镜像模式（必须抑制）；所有屏幕显示的显式选择；主/副屏睡眠及热插拔；实际睡眠/唤醒；标准全屏进入/退出；休息中从产品菜单退出并再次启动。每次抑制解除均检查至少 120 秒缓冲和无补偿弹窗。摄像头使用由测试者自行操作既有视频应用，Smart Break 不请求采集、屏幕录制或辅助功能权限。

每项单独留真实证据，记录无法复现/系统不支持的场景；不要覆盖本报告的 NOT RUN 为无来源的 PASS。全部必需门禁具备证据后再归档 Trellis 任务及考虑正式发布。

## 兼容、分发与边界

新增独立版本 1 偏好键，旧版本缺键时关闭；异常配置保存原值并停止，显式恢复先备份。手动暂停可跨进程保留，正在进行的工作/休息会话不恢复；历史只保留时间/时长/结果，最多 200 条/30 天。

本地候选为 ad-hoc 签名，未做 Developer ID 签名/公证。安装包只包含 App、Applications 快捷方式、五份文档/示例；没有配置、信任、日志、休息历史或系统权限数据。已安装 App、真实 Colima/DeepSeek Harness 和登录项未更改。此前敏感信息审计任务不属于本次功能提交。
