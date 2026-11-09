# Google Stitch 设计任务书：Mac DevPilot

> 用途：完整复制到 Google Stitch 生成 UI 原型。输入时可一并上传用户提供的 CC Switch 截图作为**仅布局参考**，不要复制其品牌、图标或具体业务名称。

## 角色与目标

你是资深 macOS 原生桌面软件产品设计师，熟悉 SwiftUI、Apple Human Interface Guidelines 与开发者工具交互。请为 **Mac DevPilot** 设计一套可交付 SwiftUI 工程师实现的高保真、可交互、紧凑型 **macOS 菜单栏工具**。这不是手机 App、不是网页 Dashboard，也不是 Electron 窗口。

**产品定位**：在 Mac 右上角菜单栏点开 Popover，查看和管理本机开发环境服务：Colima 虚拟机、dsh Web / tmux session、TCP 监听端口、进程状态、操作日志。初期仅本地单用户，不涉及登录、云账户、远程主机与 AI 在线聊天。将扩展为各种开发 CLI 的服务控制中心。

## 平台与尺寸

1. 设计风格与平台是 **macOS 14+**，不是 iPhone。把用户 CC Switch 截图当做紧凑菜单栏 Popover 的布局参考；独立输出原创产品标识与服务图标。
2. 菜单栏主弹层：宽 380pt、最大高 620pt；另提供窄版 340pt。外部圆角约 14pt、阴影、系统原生感（视觉可以有柔和磨砂效果）。不要使用完整网站的侧边栏。
3. 设置窗口（独立原生窗口）：宽 760pt、高 570pt；与主 Popover 共享 token，可使用 macOS Form/Sidebar。
4. 同时制作 Light / Dark，随系统外观变换。按钮大小、文本可读性、操作中 disabled、键盘焦点和 VoiceOver 标签需要在图稿标注。
5. 请将设计规则输出为标准 `DESIGN.md`，写清 token、组件、状态、响应式约束，方便 AI 将前端视觉转成 **SwiftUI 原生控件**。如果你生成 HTML/CSS，声明它仅作为设计参考，不是最终运行时技术栈。

## 界面信息架构

菜单栏 Popover 顶部：
- 左侧 DevPilot logo + 标题 `DevPilot`。
- 右侧整体健康状态、Refresh（转动中有动效）、Settings gear。
- 紧凑 segmented control：`服务`、`端口`。

服务 Tab：
- Colima section，显示 Profile `default`（Running）、`test`（Stopped），每项有独立的状态点、主操作 `Start`/`Stop`、展开详情；详情展示 arch/cpu/memory/runtime。加入 `Starting...` 进度行。
- dsh Web section，`dsh Web`、`3080`、`tmux: dshweb`，按钮 `Start`、`Stop`、`Open`、`Logs`；状态有 Running、Stopped、Starting、Unhealthy、Port Conflict、External、Unknown。
- 组底部有简洁诊断信息 `最近更新 · 09:15`；异常态显示清楚的原因和可执行的安全操作。
- Footer：Open Settings、Quit。

端口 Tab：
- 搜索框 `搜索端口 / PID / 进程...`，轻量过滤（All / Mine / Conflicts）。
- 列表展示 `3080 node PID 22451 127.0.0.1 LISTEN`、`5432 postgres PID ...`、`6379 redis ...`（均为**示例虚拟数据**，非真实本机状态）。
- 行内快速操作：复制端口、详情；**不要在行内放无需确认的一键 Kill**。
- 点击后打开详细抽屉 / 次级面板：Process Name、PID、owner、path、start time、监听端口列表，按钮 `End Process...`。
- 安全确认框明确标注 `SIGTERM`、受影响 PID 和端口，按钮 `取消` 与 `结束进程`，force kill 放在第二阶段次级对话框。

独立设置窗口：General / Services / Tool Paths / Safety / Activity / About。

## 必须生成的 8 个画板和状态变体

- Screen-01 主服务面板：Running + Stopped 混合、整体状态。
- Screen-02 Colima 展开详情：profile 状态、资源信息、启动进行中进度。
- Screen-03 dsh Web 详情：tmux/3080/HTTP/工作目录，Show Logs。
- Screen-04 dsh 冲突：3080 被别的服务占用，突出 `Port Conflict` 和 `查看占用进程`，禁用 Start；不显示自动 kill。
- Screen-05 端口列表：搜索、排序、IPv4/IPv6、部分数据不可见警告。
- Screen-06 端口进程详情 + 安全关闭二次确认：PID 指纹、多个受影响端口、警告。
- Screen-07 Settings：General、工具路径自动发现、启动时运行、刷新间隔。
- Screen-08 Add/Edit Service：服务名称、类型、工作目录文件选择器、tmux Session、executable、参数数组可编辑列表、环境变量、端口、健康检查 URL、日志文件、`验证配置`、Save；不要使用一个无限制任意 Shell 的大输入框当做唯一设计。

另请给每个有操作的画板制作 Empty、Loading、Success、Failed、Tool Missing、Unknown 状态组件。

## 初始设计系统

- Light surface `#FAFAFC` / panel `#FFFFFF` / text `#1C2430` / secondary `#697586` / border `#E6E8ED`。
- Dark surface `#11131A` / panel `#1B1E27` / text `#F2F4F8` / secondary `#9DA6B5` / border `#303544`。
- Brand accent `#4F46E5` (dark accent `#818CF8`)。Running green `#16A34A`；warning amber `#D97706`；failed red `#DC2626`；stopped slate `#94A3B8`。
- SF Pro / system font，正文 12–13pt，标题 15pt，说明 11pt；等宽字段 SF Mono。
- 组件：ServiceRow、StatusIndicator、CompactButton、TabSelector、LogTail、PortRow、RiskConfirm、SettingField；间距 4/8/12/16/24。
- 不能仅用颜色表达状态，必须有文字和图标，确保暗色下的文本对比度。

## 重要交互约束

- Start 触发后马上变成 `Starting`，按钮禁用/旋转；只能在健康检查通过后标 Running。
- Colima 和 dsh 状态相互独立。dsh tmux session 在但 HTTP 无响应，应为 Unhealthy，不能画绿色。
- 多次点 Start 不生成重复任务；用单个进度操作显示。
- 端口外部进程被占用时只有安全诊断入口，不自动清理。
- 可见页面无需占满屏幕；面板必须具有触控板/鼠标、Keyboard focus、屏幕阅读器友好的操作区。
- 设计不能依赖 hover 才能发现全部核心按钮。
- 要求虚拟数据必须标注 Prototype Data，勿在最终交付中当作实际本机扫描结果。

## 输出格式

请输出：

1. 8 个主页面及所需状态变体的高保真视觉设计（Light/Dark）。
2. 页面之间可点击的交互流与转场说明。
3. `DESIGN.md` 和组件规格表（尺寸、颜色、状态、间距、禁用、错误）。
4. SwiftUI 实现交接清单：每个组件对应视图建议、State/Binding、关键业务状态，不要生成假设能直接执行的 SwiftUI 项目。
5. 视觉验收标准：macOS 原生、Popover 不卡/不越界、危险动作区分明显、暗亮主题一致。
