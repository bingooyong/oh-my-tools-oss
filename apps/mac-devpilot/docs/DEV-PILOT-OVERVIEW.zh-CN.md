# DevPilot 现状介绍

资料日期：2026 年 11 月 28 日。对应应用版本 **0.1.1，构建号 2**，安装位置为 `/Applications/MacDevPilot.app`。本文依据当前原生工程、功能规范和已保存的验收记录编写。

## 产品定位

DevPilot 是面向本机开发环境的 macOS 原生菜单栏工具，将后台服务启停、运行状态、端口占用和服务网页入口放在同一处，同时提供可选的智能休息提醒。

应用常驻菜单栏，以图标作为入口，不占用 Dock。菜单分为“服务、端口、休息”三个页面，设置窗口分为“通用、服务、端口、智能休息”四类。适用场景包括管理 Colima、DeepSeek Harness，以及通过配置接入的 Node、Python 等本地后台程序。Paseo、MinerU 等名称对应具体配置实例，当前没有针对每个名称单独开发一套驱动。

应用源代码位于 `apps/mac-devpilot/`，可以独立构建和安装。同仓库的 ToolDock Web、Tauri 桌面工具箱和 Plugin SDK 有各自的工程与运行方式；其 Vue、TypeScript、Rust 技术栈不属于当前 DevPilot 原生界面的实现。

## 技术架构

当前工程由原生应用、核心库和随包 Runner 三部分组成。界面通过模型发起操作，核心库负责配置、状态、执行策略和服务控制，系统适配层与本机工具交互。

```mermaid
flowchart TB
    subgraph App[原生应用 MacDevPilot]
        UI[SwiftUI 菜单与设置窗口]
        Models[端口模型 / 浏览器控制器]
        Break[Smart Break 控制器与原生休息窗口]
        UI --> Models
        UI --> Break
    end

    subgraph Core[DevPilotCore 本地 Swift Package]
        Config[配置校验 / 快照 / 本机信任]
        Catalog[服务目录模型 ServiceCatalogModel]
        Runtime[服务运行时与操作协调]
        Drivers[Colima / 托管 tmux / dsh 兼容流程]
        Ports[TCP 监听扫描 / 进程身份 / 操作审计]
        Scheduler[休息调度与暂停状态机]
        Config --> Catalog --> Runtime --> Drivers
    end

    Store[(本地 YAML / JSON / UserDefaults)]
    Runner[DevPilotRunner 同用户辅助程序]
    Tools[Colima / tmux / 本机程序]
    System[macOS 系统 API]
    Chrome[Google Chrome]

    UI --> Catalog
    Models --> Ports
    Models -->|用户点击网页入口| Chrome
    Break --> Scheduler
    Break --> System
    Config <--> Store
    Scheduler <--> Store
    Drivers --> Tools
    Drivers -->|本机 Unix Socket 授权通信| Runner
    Runner -->|结构化参数执行| Tools
    Ports --> System
```

### 原生应用层

`MacDevPilotApp` 是程序入口，使用 SwiftUI `MenuBarExtra(.window)` 提供菜单内容。`MaintenanceApplicationCoordinator` 持有服务目录、端口、设置、登录启动和智能休息组件，管理它们的生命周期。AppKit 负责独立设置窗口、浏览器打开和休息窗口等桌面能力。

服务状态主要通过 `ServiceCatalogModel` 发布给界面；端口页面使用 `PortsViewModel`；智能休息由 `SmartBreakController` 组织。模型采用 `@MainActor`、`ObservableObject` 和 Combine 绑定，使界面状态更新与后台执行边界保持明确。

### 核心业务与系统适配层

`DevPilotCore` 是独立的 Swift Package，包含配置解析、领域模型、状态归约、操作协调、服务运行时、进程执行、监听端口识别、身份核验、审计，以及智能休息调度逻辑。当前内建服务类型只有 `colima` 和 `tmuxProcess`；DeepSeek Harness 是模板及精确兼容流程，普通程序由 `tmuxProcess` 接入。

服务数据流为 `ConfigRepository → ConfigSnapshot → ServiceCatalogModel → LocalServiceCatalogRuntime → 驱动/系统工具`，观测结果再返回模型和界面。配置每两秒检查一次变化；这个检查只加载配置，不执行配置中的服务命令。服务状态查询由菜单可见时的刷新或显式操作触发，默认刷新间隔为十秒。

### Runner 与执行边界

`DevPilotRunner` 是随 App 打包的 Swift 辅助程序，位于 `Contents/Helpers/`。通用托管服务通过私有 tmux socket 和本机 Unix Domain Socket 与它协作，校验同用户对端、进程身份、配置摘要、有效期和一次性授权，再执行经过验证的程序及参数。Runner 以当前用户权限工作，不是提权守护进程。

普通命令执行使用明确的可执行文件、参数数组和受控环境，带超时、输出限额、取消与清理结果。通用托管停止需要核验原始启动记录、进程出生身份、程序路径、工作目录和精确 tmux pane，确认后向该 pane 发送一次 Ctrl-C，再复查退出状态。端口号、进程名或“HTTP 能访问”本身都不能证明服务归属。

## 开发语言与技术栈

| 范围 | 语言或技术 | 用途 |
| --- | --- | --- |
| 主程序、核心库、Runner | Swift 6 | 原生业务、服务控制、系统交互和辅助程序 |
| 界面 | SwiftUI、AppKit | 菜单栏、设置、确认界面、休息窗口和桌面动作 |
| 状态与并发 | Combine、MainActor、actor、async/await | 状态发布、操作串行化和异步执行 |
| 基础与系统接口 | Foundation、Darwin/POSIX、CryptoKit | 文件、进程、socket、摘要与授权校验 |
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
| Smart Break | 工作/休息计时、提前提醒、手动休息、延后、暂停、会议模式、原生全屏休息和本地历史 | 默认关闭；保留 Esc 紧急退出，不锁定系统输入 |
| 配置与本机信任 | YAML 与可视编辑、导入、脱敏模板导出、版本冲突检测、备份和只读降级 | 导入不携带执行信任；无效配置保留原值，最后可用配置仅供展示 |
| 执行与诊断底座 | 工具发现、受控进程执行、身份校验、一次性确认、限额输出和脱敏审计 | 主要为现有功能服务，不是面向任意脚本的开放自动化接口 |

### 服务访问与健康检查

服务卡片可以同时展示多个配置端口，网页入口只来自合法的本机 HTTP(S) 健康检查地址。例如检查地址为 `http://127.0.0.1:8091/health` 时，Chrome 打开 `http://127.0.0.1:8091/`。地址保留实际协议、主机和端口；未配置端口的 HTTP/HTTPS 分别使用 80/443。Colima 没有虚构的网页入口。

健康检查发送不携带 Cookie 或认证凭据的 HEAD 请求，不读取正文、不跟随重定向。HTTP 401/403 会显示“需要认证”或“访问受限”，用户仍可手动打开网页；浏览器登录状态不改变健康检查策略。只读配置、陈旧入口和已知端口冲突会阻止浏览器动作，Chrome 缺失或无法打开时给出提示。

### 端口操作保护

端口扫描使用固定的 `lsof` 调用与结构化解析，记录监听地址、协议族、PID、UID、文件描述符及扫描完整性。页面只在可见时按设置刷新，也可以手动刷新；它的当前范围是 TCP 监听管理。

普通进程结束需主动启用，操作前重新核验进程身份、用户和监听情况，并进行确认与审计。系统进程、其他用户进程、当前 App、保护端口和归属不明的服务受到保护。通用托管服务应从服务卡片或设置页停止，不能在端口页面退回普通 TERM 绕过归属核验；原有 DeepSeek Harness 有单独的已核验停止路由。

### 智能休息

工作时间支持 15–240 分钟，默认 60 分钟；休息时间支持 1–10 分钟，默认 1 分钟；提前提醒默认十秒。用户可选择立即休息、延后五分钟、定时暂停或进入会议模式，休息窗口默认出现在主显示器，可选择所有可用显示器。退出 App 或关闭功能会撤掉窗口并停止调度。

自动暂停使用公开系统信号，覆盖配置中的会议应用、摄像头使用状态、显示器镜像/扩展屏、标准 macOS 全屏、无输入时长，以及睡眠和会话通知。检测不采集摄像头画面、屏幕内容或音频。通用第三方屏幕共享、勿扰、锁屏/屏保和自绘全屏无法全面可靠识别，重要演示可使用会议模式。历史只保留休息结果，最多 200 条、30 天。

## 配置与数据保存

| 数据 | 位置或形式 |
| --- | --- |
| 服务定义 | `~/Library/Application Support/MacDevPilot/config.yaml` |
| 上次写入前配置 | 同目录 `config.previous.yaml` |
| 最后可用配置 | 同目录 `config.last-good.yaml`，无效配置期间仅供展示 |
| 本机执行信任 | 同目录 `service-trust.json` |
| 托管服务记录与审计 | 同目录 `ManagedServices/` |
| 服务显示、收藏、排序、自启选择 | UserDefaults 中按稳定服务 ID 保存 |
| 端口设置、智能休息设置与历史 | 各自独立、带版本的本地偏好记录 |

配置目录和敏感本地记录使用受约束的私有权限，目录为 0700、配置文件为 0600。写入前校验完整文档并检查版本，保留原始备份后进行临时文件替换；这能检测已观测到的冲突，不承诺跨进程的原子比较交换。损坏配置或不支持的版本不会被静默清空。

导出的文件是禁用服务后的脱敏模板，参数值和环境变量值会被替换；名称、路径、端口等元数据仍保留。运行记录、本机授权、偏好、业务日志和安装回退包不属于 Release 附件。

## 当前交付与验证状态

| 项目 | 当前记录 |
| --- | --- |
| 本机安装 | 0.1.1 / build 2 已安装并启动，安装时核对了版本、完整 bundle、签名、偏好和支持目录文件 |
| 核心测试 | 本次准确标签记录为 532 项测试、50 个测试组通过 |
| 原生回归 | 50 个合成服务、17 张预览；Chrome 按钮到注入浏览器接口的目标、错误及禁止分支通过 |
| 本地构建与打包 | Debug/Release 双架构构建、Release 签名/helper 拒绝路径、DMG 只读挂载与内容校验有通过记录 |
| GitHub 构建 | 本次 run 46122485969 因账户付款/消费额度限制，未执行构建步骤；不能算通过 |
| 0.1.1 Release | 本次已保存记录为草稿；本地备用产物上传暂停，等待 Actions 构建产物 |
| 签名 | ad-hoc 签名，尚无 Developer ID 签名或 Apple 公证 |

验证范围需要结合证据理解。原生回归中的按钮调用使用隔离测试程序和注入接口，不等于真实菜单栏鼠标点击或 Chrome 页面加载验收。Intel/macOS 14 实机、VoiceOver，以及智能休息的真实摄像头、镜像、多屏热插拔、睡眠/唤醒场景仍有独立验证缺口。

发布状态依据 2026 年 11 月 28 日本次记录；本文生成时远端刷新失败，因此草稿及 CI 状态不作为新的在线核验结果。源码还存在文档/版本标识待同步项：项目 README 和早期安全说明仍有脚手架时期描述；Runner 内部 `--version` 文本仍为 0.1.0，App 的正式版本元数据为 0.1.1 / build 2。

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
- [服务目录与配置](SERVICE-CATALOG.md)、[智能休息说明](SMART-BREAK.md)、[发布流程](RELEASE.md)。
- [服务浏览器入口验收](evidence/ServiceBrowserShortcuts/verification.json)、[0.1.1 安装及发布状态记录](evidence/GitHubRelease-0.1.1/verification.json)。
- [原生架构决策](../../../docs/mac-devpilot/planning/ADR/001-swift-native.md)、[V2 规划 PRD](../../../.trellis/tasks/11-14-oh-my-tools-v2-plan/prd.md)。
