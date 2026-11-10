# Mac DevPilot 暂定视觉合同

状态：依据用户提供的 Stitch Design Prompt 整理的实施草案。未调用 Stitch，未生成高保真画板，未取得 CC Switch 截图；不是已完成视觉验收的设计稿。DP-07 开始前按原提示词检查，有实际 Stitch 产物时记录差异。

## 画布与视觉 token

主 Popover 380pt，紧凑版 340pt，最大高度 620pt、内部滚动。设置窗口建议 760×570pt。外壳采用系统原生材料、圆角约 14pt；不要为模仿网页而引入 WebView。

| Token | Light | Dark |
| --- | --- | --- |
| surface | #FAFAFC | #11131A |
| panel | #FFFFFF | #1B1E27 |
| text | #1C2430 | #F2F4F8 |
| secondary | #697586 | #9DA6B5 |
| border | #E6E8ED | #303544 |
| accent | #4F46E5 | #818CF8 |

运行 #16A34A、告警 #D97706、失败 #DC2626、停止 #94A3B8。文本使用系统字体，正文 12–13pt、标题 15pt、说明 11pt；路径/PID 使用等宽字体。间距 4/8/12/16/24pt，卡片圆角 12pt，按钮 8pt，点击区建议 ≥28pt。状态文字和 SF Symbol 必须与颜色同时存在。

## 八画板到 SwiftUI

| Stitch 画板 / PRD 屏幕 | 原生视图建议 | 数据与状态来源 | 必测状态 |
| --- | --- | --- | --- |
| Screen-01 / S01 | DashboardView、ServiceRow、Picker(.segmented) | Registry snapshots / selectedTab | mixed、all stopped/running、refreshing |
| Screen-02 / S02 | ColimaDetailView、DisclosureGroup | profile ProbeResult、Operation | running/stopped/starting/broken |
| Screen-03 / S03 | DSHDetailView、LogTailView | session/identity/port/HTTP 四证据 | starting/healthy/unhealthy/external/unknown |
| Screen-04 / S03 conflict | PortConflictView | 冲突 listener 与失败阶段 | Start 禁用、只提供查看占用者 |
| Screen-05 / S04 | PortsView、PortRow、搜索/筛选 | PortSnapshot + visibility | empty、IPv4/IPv6、partial permissions |
| Screen-06 / S05 | ProcessDetailView、RiskConfirmSheet | ProcessIdentity + confirmation request | TERM、独立 KILL、stale identity |
| Screen-07 / S06 | Settings Scene、Form/NavigationSplitView | Config draft、tool diagnostics | invalid config、tool missing、外部冲突 |
| Screen-08 / S07 | EditServiceView、参数数组编辑器 | 已知 kind 的类型化草稿 | valid/invalid/imported/untrusted |

所有可操作画板补齐 Empty、Loading、Success、Failed、Tool Missing、Unknown。原 PRD 七类屏幕与 Stitch 八画板的差异是 dsh 冲突态被单列，不能漏掉。

## 组件与交互约束

| 组件 | SwiftUI 形式 | 状态约束 |
| --- | --- | --- |
| StatusIndicator | Label + SF Symbol | 无纯颜色状态 |
| ServiceRow | HStack/VStack + DisclosureGroup | UI 不推断服务所有权 |
| CompactButton | Button + ProgressView | operation 进行中 disabled；无重复启动 |
| TabSelector | Picker(.segmented) | 服务/端口；可键盘操作 |
| LogTail | ScrollView + selectable Text | 有界内容、脱敏、截断标记 |
| PortRow | List row | 只读摘要、详情入口，无一键 Kill |
| RiskConfirm | Sheet / 原生确认视图 | 展示精确身份、影响端口；确认失效后重选 |
| SettingField | Form + Binding 到草稿 | 保存前验证，不直接执行 CLI |

应用 → MainActor ViewModel → actor 服务层；View 中无 Process、IO、信号或配置校验逻辑。可见性驱动刷新，多个窗口共享 single-flight。

从关闭 Popover 起算，点击图标再点击服务/端口 tab 应在两次点击内显示缓存或清楚的 Loading，标注上次更新时间。Start 只有完成真实证据检查才转 Running。颜色、图标与文案保持同一业务状态。

P0 设置支持 colima/tmuxProcess。任意 command 编辑/运行与登录项注册是 P1；不能因 Screen-08 原型提前启用。`enableForceKill` 默认关闭；确认开关不能解除安全要求。

## 视觉和原生验收

DP-07 使用 mock 的 Prototype Data 生成明暗、340/380pt、空/错/加载状态证据；DP-09 在目标 Mac 复核多屏右边缘、焦点恢复、键盘和 VoiceOver。截图不得含真实凭据。

未拿到 Stitch 产物不阻塞 Core 模块；若最终要声明与指定画板一致，则必须在获得画板后逐项比对。MenuBarExtra 出现可复现生命周期缺陷时，先记录 ADR 再改 AppKit 外壳。

Open Web 归 DP-07，经 NSWorkspace.open 打开已校验 loopback HTTP/HTTPS URL；P0 仅受管 Running 启用，Unhealthy/External/Conflict/Unknown 等禁用并说明原因，Logs/Details 仍可诊断。配置 Import/Export 归 Settings，导出预览不包含运行态或授权材料。
