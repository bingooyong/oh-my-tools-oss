# 服务端口 Chrome 浏览器入口

<cite>

**本文引用的文件**

- [ServiceBrowserController.swift](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift)
- [ServiceMenuView.swift](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift)
- [PortsView.swift](file://apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift)
- [DevPilotAppearance.swift](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift)
- [PortsViewModelChecks.swift](file://apps/mac-devpilot/Tests/NativePortsHarness/PortsViewModelChecks.swift)
- [verify-ports-ui.py](file://apps/mac-devpilot/scripts/verify-ports-ui.py)
- [MacDevPilotApp.swift](file://apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift)

</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [V2.1 外观与尺寸适配](#v21-外观与尺寸适配)
7. [验证机制](#验证机制)
8. [依赖分析](#依赖分析)
9. [性能与安全考量](#性能与安全考量)
10. [故障排查](#故障排查)
11. [结论](#结论)
12. [附录：接口与行为说明](#附录接口与行为说明)

## 简介

本节记录“系统集成的服务页面网页入口”能力。当前 MacDevPilot 通过“服务菜单”展示已配置的服务；当某个服务提供 `browserURL` 时，界面会在服务卡片中显示该地址，并提供“Chrome 打开”按钮。该操作不启动或管理本地进程生命周期，也不维护长期连接，而是把受信任的环路地址交给本机 Google Chrome。

实现由两个 SwiftUI 应用侧模块协同完成：

| 文件 | 职责 |
|---|---|
| [ServiceMenuView.swift](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift) | 渲染服务卡片、读取 `ServiceAccessInfo.browserURL`、显示网页地址、创建并调度打开任务。 |
| [ServiceBrowserController.swift](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift) | 保护同一服务不会重复开启，校验只读状态、修订号和端口冲突，封装 Chrome 打开过程及用户消息。 |

这一入口嵌入在现有的“服务”选项卡中，而“服务端口”是同一菜单栏应用内的另一个独立选项卡。二者共享 `DevPilotPalette` 与 `DevPilotDesign`，但拥有各自独立的视图模型和布局度量常量。

## 项目结构

围绕本次新增能力的源码如下：

```mermaid
graph TB
    MacDevPilotApp["MacDevPilotApp<br/>菜单栏应用入口"] --> ServiceMenuView["ServiceMenuView<br/>服务页视图"]
    ServiceMenuView --> ServiceBrowserController["ServiceBrowserController<br/>Chrome 导航控制器"]
    ServiceMenuView --> ServiceAccessInfo["ServiceAccessInfo<br/>服务访问信息"]
    ServiceMenuView -.-> DevPilotAppearance["DevPilotAppearance<br/>主题与菜单尺寸"]
    ServiceBrowserController --> WorkspaceChromeOpener["WorkspaceChromeOpener<br/>NSWorkspace 打开流程"]
    ServiceBrowserController --> LoopbackURLPolicy["LoopbackURLPolicy<br/>环路地址策略"]
    ServicesSettings["ServicesSettingsView<br/>服务设置行"] --> DevPilotAppearance
    Ports["PortsView.swift<br/>端口列表与收藏行"] --> DevPilotAppearance
```

**图表来源**

- [ServiceMenuView.swift:1-32](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L1-L32)
- [ServiceBrowserController.swift:1-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L1-L74)
- [DevPilotAppearance.swift:50-182](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift#L50-L182)
- [PortsView.swift:716-722](file://apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift#L716-L722)

## 核心组件

### ServiceBrowserController

`ServiceBrowserController` 是一个主线程 `ObservableObject`，负责将“点击服务卡片上的 Chrome 按钮”翻译为一次安全的、可观察的打开操作。

关键要素如下：

| 成员 | 作用 |
|---|---|
| `messages` | 以 `serviceID` 为键的错误提示，支持 SwiftUI 响应式显示。 |
| `openingServiceIDs` | 正在后台执行的任务所对应的服务集合，用于防止重复打开同一种服务。 |
| `opener` | 注入式打开器，默认使用 `WorkspaceChromeOpener`；测试中可通过协议替换实现。 |
| `canOpen(...)` | 同步前置检查。若任一条件失败，返回 `false`，按钮保持禁用状态。 |
| `open(...)` | 异步打开入口。即使立即派发 `Task`，实际打开前仍会再次校验配置快照和 URL。失败时写入 `messages`，不抛出上层错误。 |

同步条件包括：

1. 服务目录不可处于只读状态。
2. 当前目录修订号与调用方传出的修订号一致。
3. 目录能取到活动快照，且快照中的服务与 `serviceID` 匹配。
4. 快照服务的 `ServiceAccessInfo.browserURL` 与请求 URL 相等。
5. 该服务当前不是端口冲突状态。
6. `openingServiceIDs` 中未包含相同服务 ID。

打开任务还会进行第二次校验，从而避免在任务调度期间发生配置刷新或服务撤销。

**章节来源**

- [ServiceBrowserController.swift:27-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L27-L74)

### WorkspaceChromeOpener

`WorkspaceChromeOpener` 是默认的 Chrome 打开实现，满足 `ChromeOpening` 协议。

处理顺序如下：

1. 使用 `LoopbackURLPolicy.validate(url.absoluteString)` 验证 URL。
2. 通过 `NSWorkspace.urlForApplication(withBundleIdentifier:)` 查找 Google Chrome 包标识 `com.google.Chrome`。
3. 找不到时抛出 `ChromeOpenError.notInstalled`。
4. 建立 `NSWorkspace.OpenConfiguration`，启用激活并将 `promptsUserIfNeeded` 设为 `false`。
5. 调用 `workspace.open([url], withApplicationAt:configuration:)` 发起打开。

由于 `WorkspaceChromeOpener` 同时使用同步和 `async` 形式，其对外抽象被声明为 `@MainActor` 协议，以便在 SwiftUI 回调中按统一模型调用。

**章节来源**

- [ServiceBrowserController.swift:4-25](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L4-L25)

### ServiceMenuView 中的集成点

服务菜单不是新的独立页面，而是在现有 `ServiceMenuView` 的服务内容中加入网页入口。

服务卡片的构建过程如下：

1. 从 `model.visibleServices` 取得当前可见服务。
2. 每个服务都构造 `ServiceAccessInfo(service:)`。
3. 读取 `access.configuredPorts` 显示配置端口。
4. 若 `access.browserURL` 非空，则显示网页地址行。
5. 根据 `browser.canOpen(...)` 计算 `ServiceChromeButton` 的可用状态。
6. 点击后调用 `browser.open(...)`。
7. 若 `browser.messages[service.id]` 存在消息，则紧随下方输出提示信息。

视图层还包含一个 AppKit 包装按钮 `ServiceChromeButton`。该按钮保持键盘焦点和动作都在菜单窗口内，工具提示显示将在 Chrome 中打开的地址，屏幕阅读器标签同时包含服务名称和 URL。

**章节来源**

- [ServiceMenuView.swift:180-260](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L180-L260)
- [ServiceMenuView.swift:262-293](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L262-L293)

### 数据与服务来源

服务定义来自 `ServiceDefinition`；`ServiceAccessInfo` 暴露 `browserURL`、端口信息等衍生值；真正的环路策略来自 DevPilotCore 中的 `LoopbackURLPolicy`。

```mermaid
classDiagram
    class ServiceDefinition {
        +id String
        +name String
        +enabled Bool
        +configuration ServiceConfiguration
    }

    class ServiceAccessInfo {
        +browserURL URL?
        +configuredPorts Set~Int~
        +init(service)
    }

    class ServiceCatalogModel {
        +revision String
        +isReadOnly Bool
        +activeSnapshot CatalogSnapshot?
        +observations Observations
    }

    class ServiceBrowserController {
        +messages Dictionary~String,String~
        +openingServiceIDs Set~String~
        +canOpen(serviceID,url,revision,catalog) Bool
        +open(serviceID,url,revision,catalog) Task~Void,Never~?
    }

    class WorkspaceChromeOpener {
        +open(url) async void
    }

    class ChromeOpening {
        <<protocol>>
        +open(url) async void
    }

    ServiceBrowserController ..|> ChromeOpening : "依赖"
    WorkspaceChromeOpener ..|> ChromeOpening : "实现"
    ServiceMenuView ..> ServiceAccessInfo : "读取访问信息"
    ServiceMenuView ..> ServiceBrowserController : "调用"
    ServiceMenuView ..> ServiceCatalogModel : "传入修订号和目录"
```

**图表来源**

- [ServiceMenuView.swift:180-260](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L180-L260)
- [ServiceBrowserController.swift:4-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L4-L74)

## 架构总览

下图展示一次“在 Chrome 中打开服务网页”的完整流程。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant View as "ServiceMenuView"
    participant Controller as "ServiceBrowserController"
    participant Opener as "WorkspaceChromeOpener"
    participant Policy as "LoopbackURLPolicy"
    participant OS as "NSWorkspace 和 Google Chrome"

    User->>View: "点击服务卡片的 Chrome 按钮"
    View->>View: "读取 access.browserURL"
    View->>Controller: "canOpen(serviceID,url,revision,catalog)"
    Controller->>Controller: "检查只读、修订号、快照、端口冲突与重复打开"
    Controller-->>View: "返回是否可用"
    alt "允许打开"
        View->>Controller: "open(serviceID,url,revision,catalog)"
        Controller->>Controller: "标记 openingServiceIDs 并清空旧消息"
        Controller->>Controller: "后台 Task 再次校验快照和 URL"
        Controller->>Policy: "validate(url.absoluteString)"
        Policy-->>Controller: "URL 有效"
        Controller->>OS: "查找 com.google.Chrome 并打开"
        OS-->>Controller: "成功或抛出安装缺失错误"
        Controller->>Controller: "清理 openingServiceIDs"
        Controller-->>View: "写入 messages 或静默完成"
    else "不允许打开"
        Controller-->>View: "返回 nil，按钮保持禁用"
    end
```

**图表来源**

- [ServiceMenuView.swift:180-260](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L180-L260)
- [ServiceBrowserController.swift:27-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L27-L74)

## 详细组件分析

### 进入条件与可用性判断

可用性的决策分为两层。第一层属于视图层，每次重新构建都会基于 `browser.canOpen(...)` 设置按钮状态。第二层属于控制器层，在后台任务实际执行之前再次判断。

```mermaid
flowchart TD
    Start["用户点击服务卡片的 Chrome 按钮"] --> CheckCan["canOpen 条件检查"]
    CheckCan --> ReadOnly{"目录只读？"}
    ReadOnly -->|是| Disable["按钮禁用"]
    ReadOnly -->|否| CheckRevision{"修订号不一致？"}
    CheckRevision -->|是| Disable
    CheckRevision -->|否| CheckSnapshot{"无活动快照<br/>或缺少服务？"}
    CheckSnapshot -->|是| Disable
    CheckSnapshot -->|否| CheckURL{"浏览器地址不同？"}
    CheckURL -->|是| Disable
    CheckURL -->|否| CheckPort{"端口冲突？"}
    CheckPort -->|是| Disable
    CheckPort -->|否| CheckDuplicate{"已在打开队列？"}
    CheckDuplicate -->|是| Disable
    CheckDuplicate -->|否| Enable["允许打开"]
    Enable --> Schedule["安排后台任务"]
    Schedule --> RescheduleCheck{"任务调度后仍然有效？"}
    RescheduleCheck -->|否| Cancel["不打开"]
    RescheduleCheck -->|是| Open["使用 NSWorkspace 打开 Chrome"]
    Open --> Result{"打开结果？"}
    Result -->|成功| Clear["清除消息"]
    Result -->|失败| Message["写入用户可理解的消息"]
```

**图表来源**

- [ServiceBrowserController.swift:27-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L27-L74)

### ServiceAccessInfo 的行为边界

`ServiceAccessInfo` 不是业务仓库，也不是网络探针。它从给定服务的配置中推导出可直接用于界面的访问信息，其中与本章相关的主要字段是 `browserURL`。

当前入口的使用方式是：

1. 服务菜单根据服务构造 `ServiceAccessInfo`。
2. 若 `browserURL` 为空，则整个网页地址行和打开按钮都不出现。
3. `ServiceBrowserController` 把同一个访问表达式作为“真实 URL”，与服务配置保持一致性。

这种设计避免了视图直接解析底层配置，也让后续校验能够复用同一份推导逻辑。

**章节来源**

- [ServiceMenuView.swift:180-205](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L180-L205)
- [ServiceBrowserController.swift:30-40](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L30-L40)

### 与 MacDevPilotApp 的关系

`MacDevPilotApp` 承载菜单栏应用，而 `ServiceMenuView` 位于应用界面链中，并通过 `StateObject` 构造或接收外部注入的 `ServiceBrowserController`。测试场景中也可以显式传入自定义 opener，因此控制器不需要感知测试宿主。

| 调用位置 | 影响 |
|---|---|
| `MacDevPilotApp` 初始化视图层次 | 提供 `ServiceMenuView` 的生命周期宿主。 |
| `ServiceMenuView.init(browser:)` | 默认创建控制器实例；测试可注入 opener。 |
| `test` 代码 | 使用假打开器确认调度、消息和可用性不会误触发。 |

**章节来源**

- [ServiceMenuView.swift:14-32](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L14-L32)
- [MacDevPilotApp.swift](file://apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift)

## V2.1 外观与尺寸适配

V2.1 对“服务端口”界面的外观进行了系统化调整，使服务行、图标、端口行和倒计时等视觉元素能够随主题密度和菜单宽度缩放。这些改变并不涉及服务端口清单的筛选与收藏语义，因此端口数据的过滤、排序和保存契约保持不变。

### 主题与菜单尺寸常量

所有服务端口和服务菜单共同消费 `DevPilotDesign` 与 `DevPilotPalette`。`DevPilotDesign` 的默认值来源于 `DevPilotDensity.standard.rowHeight`，并通过 `devPilotAppearance()` 注入到环境。主题颜色则来源于 `DevPilotPalette(theme)`，并根据系统的浅色模式、增强对比度和减少动态效果做出调整。

```mermaid
flowchart LR
    Theme["DevPilotTheme"] --> Palette["DevPilotPalette<br/>窗体、文本、选中色等"]
    Mode["DevPilotAppearanceMode"] --> Palette
    Density["DevPilotDensity<br/>compact / standard / comfortable"] --> DesignRowHeight["design.rowHeight<br/>40 / 48 / 56"]
    MenuSize["DevPilotMenuSize<br/>400 / 480 / 540"] --> Metrics["DevPilotMenuMetrics<br/>serviceRow / portRow / countdownRadius"]
    DesignRowHeight --> Design
    Metrics --> Design
    Design --> Environment["Environment.devPilotDesign"]
    Palette --> Environment
    Environment --> Ports["PortsView<br/>端口行与收藏夹"]
    Environment --> Menu["ServiceMenuView<br/>服务卡片"]
```

**图表来源**

- [DevPilotAppearance.swift:50-103](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift#L50-L103)
- [DevPilotAppearance.swift:105-182](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift#L105-L182)
- [DevPilotAppearance.swift:188-231](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift#L188-L231)

| 维度 | 紧凑菜单 | 标准菜单 | 宽菜单 |
|---|---|---|---|
| 宽度 | 400 | 480 | 540 |
| `serviceRow` | 56 | 69 | 75 |
| `portRow` | 39 | 40 | 44 |
| `serviceIcon` | 31 | 36 | 36 |
| `countdownRadius` | 85 | 102 | 117 |
| `timerDigits` | 36 | 45 | 45 |

“服务端口”页面的端口行高度并非直接使用 `design.menu.portRow`，而是在管理模式下回退到 `design.rowHeight + 17`，否则使用 `design.menu.portRow - 1`。这保证顶部表头（管理视图固定 54，普通菜单视图使用 compact 或标准 25/32）与服务行之间保持稳定的滚动间距。

### 三种菜单宽度下的差异

`PortsView` 通过 `isManagement` 区分管理端与菜单栏端，并以 `design.menu.width == 400` 判定紧凑型菜单。主要差异如下：

| 比较项 | 管理端 | 菜单栏普通宽度 | 菜单栏紧凑宽度 |
|---|---|---|---|
| 列标题最小高度 | 54 | 32 | 25 |
| 端口数字字号 | 15 | 13.6 | 13.6 |
| 横向填充 | 12 | 10 | 10 |
| 空闲收藏行高下限 | 40–56 | 39 | 39 |
| 底部细节区域左边距 | 3 | 3 | 3 |
| 收藏变动提示行高下限 | 40–56 | 39 | 39 |

端口行的选中背景圆角在非管理端使用 8，管理端调整为 9；选中描边透明度也随管理模式在 0.30 与 0.18 之间切换。紧凑模式下收藏按钮之间的横间距会进一步缩减，以便在较窄面板中保留进程名称和 PID 列。

### Finder “服务端口”快捷栏与原生断言

macOS Finder “服务端口”快捷栏会打开 `PortsView` 的管理面板，由 `ServiceBrowserController` 配合 `PortsViewModelChecks` 断言确保其交互一致性。

需要重点关注的行为包括：

- 入口仅在 `policyIsValid`、端口页开启且扫描就绪时可触发动作。
- 首次展示占用者详情时，会按占位符跳转到对应端口，而非直接选择全部占用进程。
- 用户在冲突导航中选择单个占用者后，后续刷新必须仅显示该行；取消导航应还原用户之前的查询和筛选。
- 管理视图与其他宿主共用同一个展示所有者；隐藏时，未完成的操作证明会被取消，但已确认的动作会继续执行。
- 端口清单和筛选、收藏的核心语义没有变化：`query`、`filter`、`favorites` 仍通过 `PortsFiltering.apply` 作用于扫描行，`PortFavoriteChange` 的 `.appeared` 与 `.disappeared` 事件由 `scanFeedback` 提示，自动化标识为 `devpilot.ports.favoriteChanges`。

因此，本节的改动仅限于把上述行为的视觉层度量纳入文档，而不是重写筛选、收藏或端口冲突的处理协议。

### V2.1 断言覆盖的要点

| 断言主题 | 关注点 |
|---|---|
| 可见性轮询 | 关闭自动刷新后显示面板不应立即扫描；隐藏时不得继续扫描，且需清除 `isRefreshing`。 |
| 延迟准备释放 | 视口外创建的准备证明在隐藏时必须取消，不能误写 `pendingConfirmation`。 |
| 确认动作穿越隐藏 | 已确认的终止动作在视图隐藏后仍需运行一次，重复确认不能产生并发执行。 |
| 套接字变更拒绝准备 | 原始 socket 引用变更后，准备阶段必须打印可读拒绝消息并到达 `actionMessage`。 |
| 详情按需加载 | 列表刷新不得触发逐进程详情；关闭详情后要恢复原行展开状态。 |
| 收藏与设置一致性 | 默认筛选、失效收藏和失败的扫描必须正确呈现，禁用端口页时不能发起扫描。 |
| 草稿冲突与恢复 | 过期设置阻止覆盖，但新收藏必须保留；非法端口文本必须拒绝。 |
| 冲突导航单选 | 冲突下钻必须选择无歧义占用者，导航结束后不能长于用户的选择范围。 |
| 共享展示所有者 | 多宿主间只能有一个活跃展示对象。 |

**章节来源**

- [PortsView.swift:716-723](file://apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift#L716-L723)
- [PortsView.swift:1028-1041](file://apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift#L1028-L1041)
- [PortsViewModelChecks.swift:11-45](file://apps/mac-devpilot/Tests/NativePortsHarness/PortsViewModelChecks.swift#L11-L45)

## 验证机制

V2.1 的端口 UI 验证由 Python harness、Swift native harness 与 `PortsViewModelChecks` 三方协作完成。

Python 脚本负责编译一个独立的 Fake 后端应用。它要求先构建 Debug 版本的 DevPilotCore，然后把服务菜单、服务浏览器控制器、端口页和 `NativePortsHarness` 中的所有 Swift 源文件一起编译进 `PortsHarness.app`。脚本会对生成的二进制进行签名，再以 `--output` 参数启动；非交互模式下等待应用返回 `ports-native-result.json`。

```mermaid
flowchart LR
    Script["verify-ports-ui.py"] --> Xcode["xcrun swiftc 编译源代码"]
    Script --> Sign["codesign 对 Harness 应用签名"]
    Script --> Runner["/usr/bin/open 启动 PortsHarness.app"]
    Runner --> Report["ports-native-result.json"]
    Script --> Report
    Script --> Evidence["docs/evidence/Ports/native/ports-native-result.json"]
    Source["PortsView / ServiceMenuView / ServiceBrowserController<br/>以及 NativePortsHarness/*.swift"] --> Xcode
```

**图表来源**

- [verify-ports-ui.py:16-105](file://apps/mac-devpilot/scripts/verify-ports-ui.py#L16-L105)
- [verify-ports-ui.py:106-149](file://apps/mac-devpilot/scripts/verify-ports-ui.py#L106-L149)

HARNESS 内置的检查集中在 `PortsViewModelChecks.run()`。当前版本至少覆盖以下用例，并且通过新增私有函数扩展了隐藏后的确认生命周期、变更套接字拒绝准备、冲突导航选择和共享展示所有者等行为。

| 步骤名 | 用途 |
|---|---|
| visibility-refresh-and-hidden-stop | 验证可见性控制与刷新隔离。 |
| late-preparation-released-once | 确认延迟准备只会释放一次。 |
| confirmed-action-survives-hide-once | 已确认动作在隐藏后精确执行一次。 |
| changed-socket-refuses-preparation | 套接字引用变化时返回明确的类型化拒绝。 |
| details-demand-and-late-selection | 详情页按需加载且不覆盖后续旧结果。 |
| favorites-settings-and-stale-state | 收藏、默认筛选与陈旧扫描标志一致。 |
| settings-conflict-and-explicit-recovery | 草稿冲突阻止覆盖，并能重新加载恢复。 |
| conflict-details-and-multiple-occupants | 冲突下钻可列出多个占用者。 |
| conflict-navigation-cancellation | 冲突导航取消后回到原来筛选。 |
| shared-host-confirmation-and-conflict-context | 多宿主只有一位确认持有者。 |
| abandoned-management-route-preserves-other-host | 放弃的管理路由不影响另一台宿主。 |

如果 `nativeChecksPassed` 不是 `true`，脚本会报错并把最新的 stderr 末尾 6000 个字符报告给调用方。这使构建流水线更容易定位最后一次完整的 UI 回归失败，而不是静默忽略证据目录中的残留成功结果。

**章节来源**

- [PortsViewModelChecks.swift:11-45](file://apps/mac-devpilot/Tests/NativePortsHarness/PortsViewModelChecks.swift#L11-L45)
- [verify-ports-ui.py:46-149](file://apps/mac-devpilot/scripts/verify-ports-ui.py#L46-L149)

## 依赖分析

```mermaid
graph LR
    Menu["ServiceMenuView<br/>SwiftUI 服务菜单"] --> Controller["ServiceBrowserController"]
    Menu --> Access["ServiceAccessInfo"]
    Menu --> Appearance["DevPilotAppearance"]
    Controller --> Opener["ChromeOpening 协议"]
    Opener --> Workspace["WorkspaceChromeOpener"]
    Workspace --> Policy["LoopbackURLPolicy"]
    Workspace --> OS["NSWorkspace / Google Chrome"]
    Test["测试 harness"] --> Controller
    Test --> Menu
    Test --> ViewModel["PortsViewModelChecks"]
    Ports["PortsView"] --> Appearance
    Ports --> ViewModel
```

**图表来源**

- [ServiceMenuView.swift:1-32](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L1-L32)
- [ServiceBrowserController.swift:4-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L4-L74)
- [PortsView.swift:716-723](file://apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift#L716-L723)

主要依赖如下：

| 组件 | 类型 | 说明 |
|---|---|---|
| `ServiceDefinition` | 产品模型 | 提供稳定服务 ID、名称、启用状态和配置对象。 |
| `ServiceAccessInfo` | 只读访问推导 | 暴露 `browserURL`、端口等派生值。 |
| `ServiceCatalogModel` | 视图模型 | 提供修订号、只读标记、活动快照和端口观测。 |
| `LoopbackURLPolicy` | 安全策略 | 校验健康检查和网页地址是否为合法的环路地址。 |
| `ChromeOpening` | 扩展点协议 | 将“打开地址”的能力与具体 AppKit API 解耦。 |
| `WorkspaceChromeOpener` | 默认实现 | 查找 Chrome 包并使用 `NSWorkspace` 打开。 |
| `ServiceChromeButton` | 视图组件 | 将 SwiftUI 点击转发到 AppKit 按钮，保持菜单窗口上下文。 |
| `DevPalette` / `DevPilotDesign` | 外观环境 | 提供三色主题、密度行高和菜单尺寸常量。 |
| `PortsViewModel` | 端口视图模型 | 负责端口扫描、收藏、冲突导航和确认生命周期。 |
| `PortsViewModelChecks` | 行为断言 | 对端口模型状态进行无图形宿主校验。 |
| `verify-ports-ui.py` | 构建与执行 harness | 编译 fake harness 并收集证据报告。 |

**章节来源**

- [ServiceMenuView.swift:180-293](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L180-L293)
- [ServiceBrowserController.swift:1-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L1-L74)
- [PortsView.swift:1028-1041](file://apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift#L1028-L1041)
- [PortsViewModelChecks.swift:11-45](file://apps/mac-devpilot/Tests/NativePortsHarness/PortsViewModelChecks.swift#L11-L45)
- [verify-ports-ui.py:16-149](file://apps/mac-devpilot/scripts/verify-ports-ui.py#L16-L149)

## 性能与安全考量

### 并发和重复防护

控制器通过 `openingServiceIDs` 防止对同一服务同时发起多个打开任务。任务结束时无论成功还是失败都会清除该项。

此外，`canOpen` 在 UI 构建阶段就拦截重复请求，因此正常情况下不会多次进入 `open`。如果多个视图实例共享同一个 `ServiceBrowserController` 实例，还能保证跨视图的唯一性。

### 配置刷新时的稳定性

`open` 方法没有立即打开 URL，而是把真正的工作放到 `Task` 中。这样做的好处是：用户在配置刷新过程中触发的点击不会被陈旧快照误导。任务内部再次校验修订号、服务是否存在以及 `browserURL` 是否仍然等于请求地址。

若在等待期间发生以下变化，打开会被取消：

- 目录变为只读。
- 目录修订号更新。
- 快照不再包含该服务。
- 快照服务的新 `browserURL` 与请求不同。
- 服务变为端口冲突。

### 安全性

控制器对网页地址采取保守策略：

1. URL 必须经过 `LoopbackURLPolicy.validate` 校验。
2. URL 必须与 `ServiceAccessInfo(service).browserURL` 严格相等。
3. 打开目标被限定为固定 Bundle ID `com.google.Chrome`。
4. 如果 Chrome 未安装，会抛出明确错误而非回退到其他浏览器。

由于这些限制，该功能不适合承担通用网址分发能力；它专为开发期在本地受控循环网络上访问管理服务而设计。

### 用户交互成本

Chrome 打开过程不使用弹窗请求批准，因为 `promptsUserIfNeeded` 已被关闭。这意味着用户可能看到 Chrome 在已有实例中切换窗口或被唤醒。测试和文档应把注意力放在“能否正确调用 NSWorkspace”“是否选择正确的 Chrome Bundle ID”“日志和用户消息是否正确”等方面，而不是预期操作系统级授权对话框。

### 外观调整的兼容性

V2.1 的外观常量调整都是纯展示变更，不修改端口筛选、收藏持久化和冲突解析逻辑。因此，行为层面不会出现额外副作用；唯一的风险是菜单宽度过小导致文字换行或图标重叠。由于端口行高度跟随 `design.rowHeight` 与 `design.menu.portRow`，主题密度的切换比硬编码高度更不容易造成滚动错位。

**章节来源**

- [ServiceBrowserController.swift:4-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L4-L74)
- [ServiceMenuView.swift:180-260](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L180-L260)
- [DevPilotAppearance.swift:50-103](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift#L50-L103)

## 故障排查

| 现象 | 可能原因 | 处理方式 |
|---|---|---|
| “Chrome ↗”按钮始终禁用 | 目录只读、修订号过期、服务不存在、端口冲突、URL 不匹配、同一服务正在打开 | 检查 `messages` 和服务观察状态；重新加载服务目录；等待后台任务结束。 |
| 点击后没有任何反应 | `canOpen` 提前拒绝，因此 `open` 返回 `nil` | 查看服务卡片的“已禁用”“端口冲突”或操作消息。 |
| 出现“未找到 Google Chrome” | `WorkspaceChromeOpener` 无法通过 Bundle ID 定位 Chrome | 安装 Google Chrome，或使用兼容 Bundle ID 的启动方式。 |
| 出现“无法在 Chrome 中打开此地址” | 打开 API 抛错或目标地址异常 | 先确认 `LoopbackURLPolicy.validate` 能通过；再确认服务正常运行。 |
| URL 在服务变更后仍能命中旧 URL | 任务调度发生在服务刷新之前 | 这是受控行为：任务内会再次比较最新快照的 `browserURL`；若不一致则放弃打开。 |
| 测试无法观察到真正打开 | 已通过 `ChromeOpening` 协议注入假 opener | 断言 `messages`、`openingServiceIDs` 和任务调用序列。 |
| 端口列表在不同菜单宽度下排版错位 | 管理端与菜单栏端的 `rowHeight`、`portRow`、`horizontalPadding` 和圆角取值不一致 | 优先调整 `DevPilotMenuMetrics` 或 `DevPilotDensity`，不要在各视图中再叠加固定常量。 |
| Finder “服务端口”入口的占用者选择漂移 | 冲突导航选择了过多行，或隐藏时清除了当前选中项 | 核对 `conflictNavigationSelectsOnlyAnUnambiguousOccupant` 和 `conflictNavigationDoesNotOutliveUserSelection`。 |
| 非交互构建报“Native Ports checks incomplete” | harness 缺少 `ports-native-result.json` 或 `nativeChecksPassed` 不为 `true` | 先运行交互式 fixture，查看 `stderr.txt` 末尾 6000 字符，然后修复 native 断言。 |

需要注意的是，当前错误分类只区分了 `ChromeOpenError.notInstalled` 和其他错误。未来如果需要更细诊断，可在 `open` 内为不同打开路径补充可枚举错误类型，同时保持面向用户的中文提示不变。

**章节来源**

- [ServiceBrowserController.swift:4-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L4-L74)
- [ServiceMenuView.swift:200-260](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L200-L260)
- [PortsViewModelChecks.swift:11-45](file://apps/mac-devpilot/Tests/NativePortsHarness/PortsViewModelChecks.swift#L11-L45)
- [verify-ports-ui.py:130-149](file://apps/mac-devpilot/scripts/verify-ports-ui.py#L130-L149)

## 结论

“服务端口 Chrome 浏览器入口”不是一个新的页面，而是在现有服务菜单的服务卡片上加入受控网页链接；“服务端口”菜单则是同一菜单栏应用里负责本机端口清单、收藏和冲突导航的另一张面页。

服务卡片遵循以下设计原则：

- 行为边界清晰：仅做浏览器跳转，不承担服务启停、证书信任、轮询和持久化。
- 安全性优先：URL 必须通过环路策略，还必须与服务配置的访问信息一致。
- 用户反馈可控：只通过 `messages` 显示轻量提示，不在后台任务完成后弹出全局警告。
- 可扩展：通过 `ChromeOpening` 协议隔离 AppKit 实现，方便测试和平台扩展。
- 抗扰动：配置刷新、端口冲突和重复打开都能在 UI 或后台任务中被拦截。

V2.1 在此基础上把端口页的视觉测量统一到 `DevPilotPalette` 与 `DevPilotDesign`：行高由主题密度决定，端口行、服务行、图标尺寸和倒计时半径由 `DevPilotMenuMetrics` 在紧凑、标准和宽三种菜单宽度下提供。Finder “服务端口”入口的行为则通过 `PortsViewModelChecks` 中的新增断言保持稳定。

对于后续版本，建议优先考虑以下几点：

1. 对多服务并发打开增加统计指标，但不得改变现有 `openingServiceIDs` 唯一语义。
2. 如需支持更多浏览器，应在协议层面扩展，而不是修改现有 `notInstalled` 错误语义。
3. 若将来需要追踪打开历史，应保持其与服务和 URL 的组合唯一性，避免覆盖其他服务的 `messages`。
4. 所有错误路径都应保留明确的屏幕阅读器标签和自动化标识。
5. 外观常量变更要同步更新对应尺寸的表格和 `PortsViewModelChecks` 可观测行为，但不要把它当成新功能来重写筛选和收藏协议。
6. Python harness 的 source 列表一旦新增或移除文件，也要同步修改，使产物哈希和证据归档保持一致。

## 附录：接口与行为说明

### ServiceBrowserController 公开接口

| 接口 | 输入 | 返回值 | 副作用 |
|---|---|---|---|
| `canOpen(serviceID:url:revision:catalog:)` | 服务 ID、期望 URL、目录修订号、服务目录 | `Bool` | 无 |
| `open(serviceID:url:revision:catalog:)` | 同上 | `Task<Void, Never>?` | 更新 `openingServiceIDs` 和 `messages`；在后台任务中尝试打开 |

### ServiceAccessInfo 相关字段

| 字段 | 类型 | 含义 |
|---|---|---|
| `browserURL` | `URL?` | 可由浏览器打开的服务网页地址 |
| `configuredPorts` | 集合 | 与该服务关联的配置端口 |

### V2.1 外观度量

| 键 | 紧凑菜单 400 | 标准菜单 480 | 宽菜单 540 |
|---|---|---|---|
| `menu.width` | 400 | 480 | 540 |
| `serviceRow` | 56 | 69 | 75 |
| `portRow` | 39 | 40 | 44 |
| `serviceIcon` | 31 | 36 | 36 |
| `countdownRadius` | 85 | 102 | 117 |
| `timerDigits` | 36 | 45 | 45 |

端口行高度采用管理端与非管理端两种策略：

| 视图 | 高度公式 |
|---|---|
| 管理端 | `design.rowHeight + 17` |
| 菜单栏非管理端 | `design.menu.portRow - 1` |

### 快捷键与可访问性

| 元素 | 行为 |
|---|---|
| “Chrome ↗”按钮 | 在菜单窗口中显示并按下；工具提示给出 URL；可访问性标签包含服务名与地址 |
| 服务卡片地址文本 | 单行截断，带 hover 帮助文本和自动化标识 |
| 浏览器消息文本 | 字体较小，颜色偏次要主题，随 `messages` 更新 |
| 服务页选项卡 | “服务”“端口”“休息”三个分段选项；只有“服务”才会触发菜单轮询 |
| 退出按钮 | 对应菜单栏应用的正常退出 |
| 收藏变动提示 | 自动化标识为 `devpilot.ports.favoriteChanges`，最多两行截断 |
| 冲突端口徽章 | 出现在非管理端端口号旁，仅供辅助说明，不作为主标题 |
| 端口列表 | 头部行使用 `accessibilityHidden(true)`，每行有 PID 与端口组合标识 |

### 端口清单与收藏的一致性

端口过滤、排序、收藏摘要和冲突导航语义在当前版本保持不变：

- 过滤通过 `PortsFiltering.apply` 对扫描结果应用查询、筛选器、IPv6、环回、系统和收藏选项。
- 收藏摘要通过 `PortFavorites.summaries` 生成，空闲收藏仍显示未监听或状态未知，并在刷新后发出 `favoriteChanges` 事件。
- 冲突导航只在 `occu pantPort` 非空时过滤到指定端口；离开冲突视图后应恢复到用户上次记录的查询和筛选。

这些说明是为了让阅读本页面的人不必重复检查筛选实现；具体的协议定义不属于 Chrome 入口部分。

**章节来源**

- [ServiceBrowserController.swift:27-74](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceBrowserController.swift#L27-L74)
- [ServiceMenuView.swift:180-293](file://apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift#L180-L293)
- [DevPilotAppearance.swift:50-103](file://apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift#L50-L103)
- [PortsView.swift:716-723](file://apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift#L716-L723)
- [PortsView.swift:1028-1041](file://apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift#L1028-L1041)