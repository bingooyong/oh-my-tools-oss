# DevPilot 现状介绍

本文描述 2026 年 12 月 14 日主线的原生应用与验收记录，对应 Mac DevPilot 0.1.1（构建号 2）。

## 产品定位

DevPilot 是面向本机开发环境的 macOS 原生菜单栏工具，提供服务启停与状态、端口占用、服务网页入口、剪贴板历史、命令工作台和智能休息提醒。

应用常驻菜单栏，以图标作为入口。菜单分为服务、端口、休息三页，并提供命令工作台、剪贴板历史与设置按钮。设置侧栏包括通用、服务、端口、智能休息、剪贴板、桌宠、文件、工作流和网关。Colima 使用独立驱动，Paseo、MinerU 等本地后台服务可作为通用 tmux 配置接入。

应用源代码位于 `apps/mac-devpilot/`，可以独立构建和安装。同仓库的 ToolDock Web、Tauri 桌面工具箱和 Plugin SDK 有各自的工程与运行方式；其 Vue、TypeScript、Rust 技术栈不属于当前 DevPilot 原生界面的实现。

## 技术架构

当前工程由原生应用、核心库和随包 Runner 三部分组成。界面通过模型发起操作，核心库负责配置、状态、执行策略和服务控制，系统适配层与本机工具交互。

```mermaid
flowchart TB
    subgraph App[原生应用 MacDevPilot]
        UI[SwiftUI 菜单与设置窗口]
        Clip[剪贴板历史面板]
        Command[命令工作台]
        Models[端口模型 / 浏览器控制器]
        Break[Smart Break 控制器与原生休息窗口]
        UI --> Models
        UI --> Break
        UI --> Clip
        UI --> Command
    end

    subgraph Core[DevPilotCore 本地 Swift Package]
        Config[配置校验 / 快照 / 本机信任]
        Catalog[服务目录模型 ServiceCatalogModel]
        Runtime[服务运行时与操作协调]
        Drivers[Colima / 托管 tmux / dsh 兼容流程]
        Ports[TCP 监听扫描 / 进程身份 / 操作审计]
        Clipboard[剪贴板仓库与内容过滤]
        CommandCore[文件索引 / 工作流 / 网关]
        Scheduler[休息调度与暂停状态机]
        Config --> Catalog --> Runtime --> Drivers
    end

    Store[(本地 YAML / SQLite / JSON / UserDefaults)]
    Runner[DevPilotRunner 同用户辅助程序]
    Tools[Colima / tmux / 本机程序]
    System[macOS 系统 API]
    Chrome[Google Chrome]

    UI --> Catalog
    Models --> Ports
    Models -->|用户点击网页入口| Chrome
    Break --> Scheduler
    Break --> System
    Clip --> Clipboard
    Command --> CommandCore
    Config <--> Store
    Clipboard <--> Store
    Scheduler <--> Store
    Drivers --> Tools
    Drivers -->|本机 Unix Socket 授权通信| Runner
    Runner -->|结构化参数执行| Tools
    Ports --> System
```

### 原生应用层

`MacDevPilotApp` 是程序入口，使用 SwiftUI `MenuBarExtra(.window)` 提供菜单内容。`MaintenanceApplicationCoordinator` 装配服务、端口、设置、剪贴板、命令工作台、智能休息和桌宠，并管理各组件的生命周期。AppKit 负责独立设置窗口、浮动面板和桌面交互。

服务状态主要通过 `ServiceCatalogModel` 发布给界面；端口页面使用 `PortsViewModel`；智能休息由 `SmartBreakController` 组织。模型采用 `@MainActor`、`ObservableObject` 和 Combine 绑定，使界面状态更新与后台执行边界保持明确。

### 核心业务与系统适配层

`DevPilotCore` 是独立的 Swift Package，包含配置与服务运行时、监听端口与进程身份、剪贴板仓库、文件索引、工作流、网关协议和智能休息调度。内建服务类型为 `colima` 和 `tmuxProcess`。DeepSeek Harness 模板保留专用兼容流程，普通程序由 `tmuxProcess` 接入。

服务数据流为 `ConfigRepository → ConfigSnapshot → ServiceCatalogModel → LocalServiceCatalogRuntime → 驱动/系统工具`，观测结果再返回模型和界面。配置每两秒检查一次变化；这个检查只加载配置，不执行配置中的服务命令。服务状态查询由菜单可见时的刷新或显式操作触发，默认刷新间隔为十秒。

### Runner 与执行边界

`DevPilotRunner` 位于 `Contents/Helpers/`，以当前用户身份运行。它接受 `--help`、`--version` 和固定格式的托管启动请求。App 与 Runner 通过私有 Unix socket 核验对端身份，使用绑定配置摘要、有效期和进程身份的一次性授权。Runner 重新校验启动计划后执行目标程序。tmux 只接收固定的 Runner 启动参数，应用将服务程序及其参数通过认证通道交给 Runner。

普通命令执行使用明确的可执行文件、参数数组和受控环境，带超时、输出限额、取消与清理结果。通用托管停止需要核验原始启动记录、进程出生身份、程序路径、工作目录和精确 tmux pane，确认后向该 pane 发送一次 Ctrl-C，再复查退出状态。端口号、进程名或“HTTP 能访问”本身都不能证明服务归属。

## 开发语言与技术栈

| 范围 | 语言或技术 | 用途 |
| --- | --- | --- |
| 主程序、核心库、Runner | Swift 6 | 原生业务、服务控制、系统交互和辅助程序 |
| 界面 | SwiftUI、AppKit | 菜单栏、设置、确认界面、休息窗口和桌面动作 |
| 状态与并发 | Combine、MainActor、actor、async/await | 状态发布、操作串行化和异步执行 |
| 基础与系统接口 | Foundation、Darwin/POSIX、CryptoKit | 文件、进程、socket、摘要与授权校验 |
| 剪贴板 | SQLite、ImageIO、CoreImage | 可选的本地历史存储、图片归一化与内容净化 |
| 全局快捷键 | Carbon `RegisterEventHotKey` | 共享注册器为剪贴板、工作台、文件搜索和智能休息管理快捷键 |
| 智能休息系统信号 | AVFoundation、CoreGraphics、NSWorkspace | 摄像头使用状态、显示器、空闲与应用状态 |
| YAML 解析 | Yams 6.2.2，固定源码版本 | 服务配置解码；通过 CYaml/libyaml 限制解析复杂度 |
| 构建与验证 | Xcode、Swift Package Manager、Swift Testing | 原生编译、包管理与核心测试 |
| 自动化与打包 | Bash、Python 3、GitHub Actions YAML | 本地构建、DMG 校验、发布与证据记录 |
| 配置和本地记录 | YAML、JSON、UserDefaults | 服务定义、偏好、信任、运行记录与审计 |

最低运行系统为 **macOS 14**，构建覆盖 **Apple Silicon（arm64）和 Intel（x86_64）**。工程启用 Swift 6 严格并发检查，并将 Swift 编译警告视为错误。C 源文件主要用于进程测试夹具；生产 Runner 使用 Swift，Yams 通过 libyaml 引入间接 C 依赖。

Colima、tmux 及服务自身需要的 Node、Python、pnpm 等是外部工具，需按实际配置准备。DevPilot 不会因为添加一条服务配置就自动安装这些运行环境。当前业务状态使用本地文件和系统偏好存储，没有引入独立数据库服务或常驻 HTTP 后端。

## 功能模块

| 模块 | 当前能力 | 使用边界 |
| --- | --- | --- |
| 菜单与设置 | 图标菜单、三页切换、独立设置窗口；登录启动、显示与刷新选项 | 登录启动与逐服务自动启动是独立选择 |
| 服务目录 | 新建、复制、编辑服务；按名称/ID 搜索，按类型、启用状态和收藏筛选；独立草稿、显示与排序 | 新建和复制默认禁用；执行配置需要保存、校验和本机信任 |
| 服务生命周期 | Colima profile 启停；通用 tmux 托管启停；DeepSeek Harness 精确兼容流程；操作反馈和健康状态 | tmux 服务停止需要身份和归属证据；不会凭同名会话接管外部服务 |
| 端口与进程 | TCP LISTEN 扫描、IPv4/IPv6、端口/进程/PID 搜索、收藏、筛选、进程详情、复制信息和打开工作目录 | 普通结束功能默认关闭；受保护对象只读，未提供强制 KILL 能力 |
| 服务网页访问 | 卡片显示配置端口和网页地址；显式点击 Chrome 打开 HTTP(S) 根页面 | 额外 TCP 端口只展示；配置端口不等于已经证实监听 |
| 剪贴板历史 | 文本与图片记录、搜索、按类型筛选、固定、删除、快捷复制 | 默认采集新复制的文本和图片，退出后保留，普通历史默认保留 30 天 |
| 命令工作台 | 剪贴板搜索、微工具、文件搜索、工作流、网关问答和设置导航 | 文件搜索和工作流分别启用。网关问答需要配置地址、模型和密钥 |
| 确认仲裁 | 服务停止、端口结束、端口设置恢复等操作共享确认槽位 | 同时处理一条待确认操作，破坏性确认使用按钮 |
| Smart Break | 工作与休息计时、提前提醒、手动休息、暂停、会议模式、全屏屏保和本地历史 | 定时提醒默认关闭。定时休息可在窗口聚焦时连按两次 `Esc` 紧急退出 |
| 配置与本机信任 | YAML 与可视编辑、导入、脱敏模板导出、版本冲突检测、备份和只读降级 | 导入不携带执行信任；无效配置保留原值，最后可用配置仅供展示 |
| 执行与诊断底座 | 工具发现、受控进程执行、身份校验、一次性确认、限额输出和脱敏审计 | 主要为现有功能服务，不是面向任意脚本的开放自动化接口 |

### 服务访问与健康检查

服务卡片可以同时展示多个配置端口，网页入口只来自合法的本机 HTTP(S) 健康检查地址。例如检查地址为 `http://127.0.0.1:8091/health` 时，Chrome 打开 `http://127.0.0.1:8091/`。地址保留实际协议、主机和端口；未配置端口的 HTTP/HTTPS 分别使用 80/443。Colima 没有虚构的网页入口。

健康检查发送不携带 Cookie 或认证凭据的 HEAD 请求，不读取正文、不跟随重定向。HTTP 401/403 会显示“需要认证”或“访问受限”，用户仍可手动打开网页；浏览器登录状态不改变健康检查策略。只读配置、陈旧入口和已知端口冲突会阻止浏览器动作，Chrome 缺失或无法打开时给出提示。

### 端口操作保护

端口扫描使用固定的 `lsof` 调用与结构化解析，记录监听地址、协议族、PID、UID、文件描述符及扫描完整性。页面只在可见时按设置刷新，也可以手动刷新；它的当前范围是 TCP 监听管理。

普通进程结束需主动启用，操作前重新核验进程身份、用户和监听情况，并进行确认与审计。系统进程、其他用户进程、当前 App、保护端口和归属不明的服务受到保护。通用托管服务应从服务卡片或设置页停止，不能在端口页面退回普通 TERM 绕过归属核验；原有 DeepSeek Harness 有单独的已核验停止路由。

### 剪贴板历史

菜单栏的剪贴板按钮和默认快捷键 `⌘1` 直接打开历史面板。可搜索、筛选和固定文本或图片，使用 `↑↓` 选择，按 `↩` 或 `⌘C` 复制。面板获得焦点时，`⌘1` 至 `⌘9` 可复制对应的筛选结果，随后将焦点还给原窗口以便粘贴。

采集按剪贴板变更触发，入库前过滤已知密码管理器来源、瞬时或隐藏数据、文件和密钥内容，并净化图片。默认写入本地 SQLite，选择「仅本次运行」时只保存在内存中。历史按期限、条目和容量裁剪。详细规则见[剪贴板规范](../../../.trellis/spec/mac-devpilot/native/clipboard.md)。

### 命令工作台

默认通过 `⇧⌘Space` 打开工作台。普通文本可以进入剪贴板搜索，也可直接输入 `b64`、`pwd`、`uuid` 等微工具命令。输入 `/svc` 或 `/port` 后回车可打开相应设置页。

- **文件搜索**。在设置中启用 `/find` 并逐个添加目录。索引只保存文件名和元数据，在内存中随目录内的新增、重命名和删除更新。默认文件快捷键为 `⌥` 加反引号。完全磁盘访问按钮打开系统设置，搜索范围仍由应用内添加的目录确定。
- **工作流**。在设置中启用 `/wf`，可编辑原生模板，也可导入 `.alfredworkflow` 后检查图和替换不兼容节点。导入只读取工作流结构，包内脚本保持停用。保存并启用后，每个入口需要本次会话授权。工作流可通过设置页试运行，也可从工作台按关键词调用。
- 在「AI 网关」中填写兼容 OpenAI 的地址、模型和密钥，再通过 `@bot` 发送。连接按网关配置和出网策略校验。新密钥默认仅保留在当前解锁会话。勾选「保存在本机钥匙串」可跨重启使用，密钥与端点绑定，覆盖安装保留设置。临时签名变化后系统可能要求重新授权。可通过「删除网关密钥」确认移除。有道凭据仍仅在会话内有效。
- 伴侣启动时默认预热已安装的普通话模型。预热只处理内置测试信号和固定台词，不请求麦克风。单独开启「语音唤醒」会在待机时持续使用麦克风，优先使用已安装的 Whisper，无此模型时使用 Apple 本机听写，重启后保留。已绑定 Whisper Tiny 时，待机由 Tiny 匹配选定口令，正式通话才切换到 large-v3-turbo。待机结果不进入问答、记忆或网关。识别口令后结束待机采集，重新开麦回答「在呢」。之后的通话按现有网关授权处理。关闭对话窗会恢复已开启的待机，关闭唤醒开关可停止后台监听。
- 伴侣可复用 FireAI 网关，推荐模型为 `gpt-6-luna`。开启「使用 AI 网关」后，普通问题和语音转写可发往该服务。额外开启「共享人设与相关记忆」会携带当前名字、性格与交互摘要、最近三轮合规云端对话及最多三条与问题相关的显式偏好摘要。关闭共享后不附带人设、偏好和历史。当前问题仍会附带固定的工具使用说明，查询完成后会附上本轮所需的公开预报或时间信息。仅当本机为 FireAI 返回虚拟地址时，应用才通过 Cloudflare HTTPS DNS 查询该服务域名。
- 原始音频、识别出的敏感输入、改名指令与本机资料不交给 FireAI。快捷面板的 `/ask` 不使用这条问答通道。若网关无法完成解读，浮窗可显示原始天气或时间结果。等待钥匙串授权或密钥被拒绝时会提示处理方法。网络超时或网关繁忙时，若本机模型可用则显示回退原因和本机模型名。普通问答和问候优先由可用的模型回答。本机模型的最近三轮问答单独保存在本场内存中，不会随网关恢复而外发。关闭窗口清除本场记录与后续请求可用的云端上下文，无法撤回已发出的内容。独立的 Jev 决策开关不随 FireAI 开启。

- 直接问时间、日期、姓名和改名都在本机完成。网关已保存的密钥首次使用时通过系统钥匙串授权，按端点只在当前解锁会话的内存中复用。锁屏、睡眠、会话退出、变更网关或清除密钥会丢弃内存副本。
- 模型能根据上下文提出天气或时钟查询。每轮最多执行一次只读查询并将结果交回模型。城市来自 [GeoNames cities15000](https://www.geonames.org/) 的中文城市子集，按 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) 使用，坐标保留两位小数。设备不取定位。本场首次查询须经用户同意，向 [Open-Meteo](https://open-meteo.com/) 发送城市中心坐标及固定预报参数，查询当地今天起三天的预报。天气接口不接收问句、音频、记忆或网关凭据。普通问题通过已启用的网关发送时可能包含用户提到的城市。关闭窗口清除城市和授权，收起窗口保留会话和当前通话。

快捷键、文件操作、工作流授权和网络校验见[命令工作台规范](../../../.trellis/spec/mac-devpilot/native/alfred-assistant.md)。

### 智能休息

工作时间支持 15–240 分钟，默认 60 分钟。休息时间支持 1–10 分钟，默认 3 分钟，提前提醒默认十秒。菜单栏可立即开始休息、暂停或进入会议模式。定时休息默认在主显示器显示，可选择所有可用显示器。关闭定时提醒会撤掉定时休息窗口并停止调度。

`⇧⌘P` 默认可独立开启或退出前台屏保，屏保等待用户主动退出。退出 App 会停止调度并关闭休息窗口。定时休息与手动屏保的退出方式见[智能休息说明](SMART-BREAK.md)。

自动暂停使用公开系统信号，覆盖配置中的会议应用、摄像头使用状态、显示器镜像/扩展屏、标准 macOS 全屏、无输入时长，以及睡眠和会话通知。检测不采集摄像头画面、屏幕内容或音频。通用第三方屏幕共享、勿扰、锁屏/屏保和自绘全屏无法全面可靠识别，重要演示可使用会议模式。历史只保留休息结果，最多 200 条、30 天。

## 配置与数据保存

| 数据 | 位置或形式 |
| --- | --- |
| 服务定义 | `~/Library/Application Support/MacDevPilot/config.yaml` |
| 上次写入前配置 | 同目录 `config.previous.yaml` |
| 最后可用配置 | 同目录 `config.last-good.yaml`，无效配置期间仅供展示 |
| 本机执行信任 | 同目录 `service-trust.json` |
| 托管服务记录与审计 | 同目录 `ManagedServices/` |
| 端口操作审计 | 同目录 `PortsAudit/` |
| 剪贴板历史 | 落盘模式使用同目录 `Clipboard/history.sqlite3` |
| 服务显示、收藏、排序、自启选择 | UserDefaults 中按稳定服务 ID 保存 |
| 端口、智能休息、剪贴板等偏好 | 各自独立的本地偏好记录 |
| 文件搜索目录与保存的工作流 | 本地偏好分别保存目录身份和工作流文档，索引与运行授权仅存于当前进程 |

配置目录和敏感本地记录使用受约束的私有权限，目录为 0700、配置文件为 0600。写入前校验完整文档并检查版本，保留原始备份后进行临时文件替换；这能检测已观测到的冲突，不承诺跨进程的原子比较交换。损坏配置或不支持的版本不会被静默清空。

导出的文件是禁用服务后的脱敏模板，参数值和环境变量值会被替换；名称、路径、端口等元数据仍保留。运行记录、本机授权、偏好、业务日志和安装回退包不属于 Release 附件。

## 该源码快照的交付记录

| 项目 | 2026 年 12 月 14 日记录 |
| --- | --- |
| Alfred 导入与编辑 | 编译、Core 测试、隔离 App 回归以及安装版设置页实测均有记录。安装版通过系统选择器导入 Base64、UUID Generator 和 Password Generator，并完成节点替换、授权和试运行。 |
| 本地构建与安装 | 通用 DMG 已通过内容校验并在 Apple Silicon 上安装测试，主程序与 Runner 均含 arm64 和 x86_64。该构建使用 ad-hoc 签名。 |
| 服务浏览器入口 | 隔离程序验证 Chrome 按钮目标、错误和禁止分支。 |

安装版的全局工作台快捷键与 `/wf` 键盘执行仍待验证，隔离 App 已覆盖工作台执行。Intel/macOS 14 实机、VoiceOver 与智能休息的部分硬件场景也有独立验证项。[Alfred 工作流验收](../../../.trellis/tasks/12-14-devpilot-alfred-workflow-import/verification.md)

本节描述当时的安装与验收。核对正在运行的构建和重跑验证时，使用[验证指南](../Tests/README.md)。

2026 年 11 月 28 日，GitHub 托管构建在执行步骤前因账户付款或消费额度问题失败。通过校验和安装测试的是从准确标签在本机构建的包。当日记录的 Release 仍是未发布的草稿。 [历史发布记录](evidence/GitHubRelease-0.1.1/verification.json)

## 后续规划范围

V2.0–V2.4 已形成文档与 Trellis 工作包，计划在现有原生应用上逐步增加主窗口和共用查询底座，再推进以下能力。它们尚未形成当前 0.1.1 的集成模块。

| 阶段 | 规划内容 |
| --- | --- |
| V2.0 | 现状基线、增量架构、共用底座与原生主窗口 |
| V2.1 | Agent Center、Git Worktree 管理和 Agent/Worktree 并行闭环 |
| V2.2 | Project Workspace、本地 Container 扩展、Environment Doctor |
| V2.3 | GitLab 只读聚合、Log Center |
| V2.4 | 公有证书/TLS 诊断、按需 CLI 与只读 stdio MCP、集成验收和交付 |

现有 Colima 管理可作为后续容器能力的基础，进程执行、配置、身份核验和审计也可复用。当前版本尚不能称为完整 AI 开发工作台，规划中的 Agent 会话监督、项目工作区和跨模块集成需要各自实现与验收。

## 资料依据

- [应用入口与组件装配](../Apps/MacDevPilot/MacDevPilotApp.swift)、[核心包依赖](../Packages/DevPilotCore/Package.swift)、[Runner 入口](../Tools/DevPilotRunner/main.swift)。
- [服务目录与配置](SERVICE-CATALOG.md)、[智能休息说明](SMART-BREAK.md)、[发布流程](RELEASE.md)、[安全边界](SECURITY.md)。
- [服务浏览器入口验收](evidence/ServiceBrowserShortcuts/verification.json)、[0.1.1 安装及发布状态记录](evidence/GitHubRelease-0.1.1/verification.json)。
- [原生架构决策](../../../docs/mac-devpilot/planning/ADR/001-swift-native.md)、[V2 规划 PRD](../../../.trellis/tasks/11-14-oh-my-tools-v2-plan/prd.md)。
