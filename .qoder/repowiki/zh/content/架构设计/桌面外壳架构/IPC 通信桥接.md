# IPC 通信桥接

<cite>
**本文引用的文件**   
- [apps/web/src/router.ts](file://apps/web/src/router.ts)
- [apps/desktop/src-tauri/src/main.rs](file://apps/desktop/src-tauri/src/main.rs)
- [apps/desktop/src-tauri/src/lib.rs](file://apps/desktop/src-tauri/src/lib.rs)
- [apps/desktop/src-tauri/src/local_server.rs](file://apps/desktop/src-tauri/src/local_server.rs)
- [apps/desktop/src-tauri/tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
- [apps/desktop/src-tauri/capabilities/default.json](file://apps/desktop/src-tauri/capabilities/default.json)
- [apps/web/src/modules/command-palette/command-palette.vue](file://apps/web/src/modules/command-palette/command-palette.vue)
- [apps/web/src/plugins/iframe/protocol.ts](file://apps/web/src/plugins/iframe/protocol.ts)
- [package.json](file://package.json)
</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与行为特征](#性能与行为特征)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：IPC 协议参考](#附录ipc-协议参考)

## 简介

本文面向前后端集成开发者，系统梳理 ToolDock 桌面壳层与前端应用之间的 IPC 通信桥接。重点覆盖以下内容：

- Tauri 窗口、托盘菜单、全局快捷键如何驱动前端路由。
- 前端通过 `__TOOLDOCK_ROUTER__` 暴露的导航桥接机制。
- 后端使用 `window.eval` 和 `Emitter` 触发的 `CustomEvent` 同步机制。
- 开发环境与打包环境下的静态资源服务差异。
- 本地回环服务器的安全边界与错误处理。
- 插件 iframe 通信协议在扩展场景中的定位。

该桥接目前以“事件 + 路由对象”为主，没有定义统一的 RPC 命令通道；新增能力时建议保持这一约定，避免引入隐式调用契约。

## 项目结构

ToolDock 采用多应用仓库结构：

- `apps/web`：基于 Vue Router 的前端工具集页面。
- `apps/desktop/src-tauri`：Tauri Rust 壳层，提供托盘、热键、自动启动、单实例、浏览器跳转等能力。
- `package.json`：顶层脚本把 `dev`、`build`、`test` 等任务委派给 `it-tools` 子项目和 Tauri。

```mermaid
graph TB
    Web["前端应用<br/>Vue Router"]
    RouterFile["router.ts<br/>__TOOLDOCK_ROUTER__"]
    TauriMain["main.rs<br/>入口函数"]
    TauriLib["lib.rs<br/>托盘/热键/窗口事件"]
    LocalServer["local_server.rs<br/>本地静态服务器"]
    Config["tauri.conf.json<br/>开发 URL 与安全策略"]
    Capabilities["capabilities/default.json<br/>权限声明"]
    Package["package.json<br/>顶层脚本"]

    Web --> RouterFile
    TauriMain --> TauriLib
    TauriLib --> LocalServer
    TauriLib --> Config
    TauriLib --> Capabilities
    Package --> Config
```

**图表来源**  
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)  
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)  
- [apps/desktop/src-tauri/src/lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)  
- [apps/desktop/src-tauri/src/local_server.rs:1-200](file://apps/desktop/src-tauri/src/local_server.rs#L1-L200)  
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)  
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)  
- [package.json:1-33](file://package.json#L1-L33)

**章节来源**  
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)  
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)  
- [apps/desktop/src-tauri/src/lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)  
- [apps/desktop/src-tauri/src/local_server.rs:1-294](file://apps/desktop/src-tauri/src/local_server.rs#L1-L294)  
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)  
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)  
- [package.json:1-33](file://package.json#L1-L33)

## 核心组件

| 组件 | 职责 | 关键行为 | 风险与限制 |
|---|---|---|---|
| 前端路由桥接 | 暴露 Vue Router 供后端直接导航 | 挂载 `__TOOLDOCK_ROUTER__`，监听 `tooldock:navigate` | 仅在浏览器上下文有效；单元测试或无 DOM 环境需防御性判断 |
| 搜索面板事件接收者 | 将后端焦点事件转为前端交互行为 | 监听 `tooldock:focus-search` 并聚焦输入框 | 依赖 Pinia 与 DOM；需要确保组件已注册事件监听器 |
| Tauri 壳层入口 | 启动 Rust 运行时 | 调用 `run()`，不承载业务逻辑 | 本身不含路由逻辑 |
| Tauri 主逻辑 | 托盘、热键、窗口生命周期、菜单动作 | 触发 `window.emit`、`window.eval`、打开浏览器 | 字符串拼接导航目标；调试与发布分支行为不同 |
| 本地静态服务器 | 仅回环地址提供打包后的前端静态资源 | 路径遍历防护、Host 白名单、只读静态文件 | 当前未集成到完整生命周期管理；命令行输出为残留实现说明 |
| Tauri 配置 | 定义开发 URL、构建产物、CSP、脚本权限 | 允许 `unsafe-eval`、连接 `ipc:` | CSP 中 `script-src 'unsafe-eval'` 是 `window.eval` 的必要条件 |
| 能力声明 | 控制 Tauri 权限 | 启用 core、tray、window、shell open | 未启用自定义命令权限，当前主要走窗口事件与 eval |
| 插件 iframe 协议 | 定义插件 iframe 与宿主 postMessage 契约 | 版本、类型校验、会话隔离 | 当前文档范围是桌面 IPC；iframe 协议属于扩展能力 |

**章节来源**  
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)  
- [apps/web/src/modules/command-palette/command-palette.vue:1-167](file://apps/web/src/modules/command-palette/command-palette.vue#L1-L167)  
- [apps/desktop/src-tauri/src/lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)  
- [apps/desktop/src-tauri/src/local_server.rs:1-294](file://apps/desktop/src-tauri/src/local_server.rs#L1-L294)  
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)  
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)  
- [apps/web/src/plugins/iframe/protocol.ts:1-44](file://apps/web/src/plugins/iframe/protocol.ts#L1-L44)

## 架构总览

ToolDock 的 IPC 通信不是传统 REST 或 RPC 模式，而是围绕“窗口事件 + 前端路由对象”的组合：

1. 用户通过 macOS 菜单栏、全局快捷键或托盘点击触发后端操作。
2. Rust 侧选择 `window.emit` 或 `window.eval` 通知前端。
3. 前端通过 `CustomEvent` 把事件交给 Vue Router 或搜索面板。
4. 开发模式下，Vite 提供前端服务；打包后由本地回环静态服务器提供静态资源。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Tray as "托盘菜单"
    participant Tauri as "Tauri 壳层"
    participant Window as "WebView"
    participant Router as "前端路由"
    participant Palette as "搜索面板"
    participant Static as "本地静态服务器"

    User->>Tray: "点击菜单项"
    Tray->>Tauri: "菜单事件"
    alt "打开主窗口"
        Tauri->>Window: "显示窗口"
        Tauri->>Window: "emit tooldock-focus-search"
        Window->>Palette: "触发 focus-search 事件"
    else "跳转到仪表盘"
        Tauri->>Window: "eval 分发 tooldock:navigate"
        Window->>Router: "__TOOLDOCK_ROUTER__.push('/dashboard')"
    end
    Note over Window,Static: "开发环境加载 Vite 服务<br/>打包环境可加载本地静态服务器"
```

**图表来源**  
- [apps/desktop/src-tauri/src/lib.rs:24-45](file://apps/desktop/src-tauri/src/lib.rs#L24-L45)  
- [apps/desktop/src-tauri/src/lib.rs:90-145](file://apps/desktop/src-tauri/src/lib.rs#L90-L145)  
- [apps/web/src/router.ts:63-84](file://apps/web/src/router.ts#L63-L84)  
- [apps/web/src/modules/command-palette/command-palette.vue:55-70](file://apps/web/src/modules/command-palette/command-palette.vue#L55-L70)

## 详细组件分析

### 前端路由桥接与 `__TOOLDOCK_ROUTER__`

前端路由模块创建 Vue Router 实例，并把实例挂载到 `window.__TOOLDOCK_ROUTER__`。同时注册 `tooldock:navigate` 监听器，从事件 detail 中提取 path 并调用 `router.push`。这种设计让 Rust 壳层不需要了解前端路由库的内部 API，只需知道一个固定事件名和路径字段。

需要注意：

- 该桥接只在 `typeof window !== 'undefined'` 时注册，因此 Node.js、测试环境不会报错。
- 如果 Vue Router 尚未初始化，`router.push` 可能失败；但现有实现没有显式捕获该异常。
- 后端在跳转前会先尝试 `window.dispatchEvent`，再检查 `__TOOLDOCK_ROUTER__` 是否存在，这是一种容错写法。

```mermaid
flowchart TD
    Start["前端模块加载"] --> CreateRouter["创建 Vue Router"]
    CreateRouter --> CheckWindow{"存在 window？"}
    CheckWindow -->|否| End["跳过桥接"]
    CheckWindow -->|是| Expose["暴露 __TOOLDOCK_ROUTER__"]
    Expose --> Listen["监听 tooldock:navigate"]
    Listen --> ExtractPath["解析 event.detail.path"]
    ExtractPath --> HasPath{"path 是否存在？"}
    HasPath -->|否| End
    HasPath -->|是| Push["router.push(path)"]
    Push --> End
```

**图表来源**  
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

**章节来源**  
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### Tauri 窗口事件与 CustomEvent 同步机制

Rust 侧有两种向窗口发送消息的方式：

| 方式 | 用途 | 前端处理方式 |
|---|---|---|
| `window.emit("tooldock-focus-search", ())` | 后端主动请求前端聚焦搜索面板 | 前端监听 `tooldock:focus-search` 并调用搜索面板的 `focusSearch` |
| `window.eval(...)` | 执行 JavaScript，用于分发导航事件或直接修改路由 | 前端通过 `dispatchEvent('tooldock:navigate')` 或 `__TOOLDOCK_ROUTER__.push` 处理 |

`show_main_window` 展示了典型的同步流程：后端先调用 `window.emit`，再通过 `window.eval` 触发 `CustomEvent`。前端搜索面板在初始化时注册监听器，从而响应后端事件。

```mermaid
sequenceDiagram
    participant Backend as "Rust 后端"
    participant WebView as "WebView"
    participant Frontend as "前端事件监听器"
    participant Search as "搜索面板"

    Backend->>WebView: "emit tooldock-focus-search"
    WebView-->>Frontend: "触发 tooldock-focus-search"
    Frontend->>Search: "调用 focusSearch"
    Backend->>WebView: "eval dispatchEvent('tooldock:focus-search')"
    WebView-->>Frontend: "再次触发 tooldock:focus-search"
    Frontend->>Search: "再次调用 focusSearch"
```

**图表来源**  
- [apps/desktop/src-tauri/src/lib.rs:24-45](file://apps/desktop/src-tauri/src/lib.rs#L24-L45)  
- [apps/web/src/modules/command-palette/command-palette.vue:55-70](file://apps/web/src/modules/command-palette/command-palette.vue#L55-L70)

**章节来源**  
- [apps/desktop/src-tauri/src/lib.rs:24-45](file://apps/desktop/src-tauri/src/lib.rs#L24-L45)  
- [apps/web/src/modules/command-palette/command-palette.vue:1-167](file://apps/web/src/modules/command-palette/command-palette.vue#L1-L167)

### 导航桥接与菜单跳转流程

托盘菜单中的“仪表盘”和“工作流设置”两个动作都遵循相同模式：

1. 显示主窗口。
2. 清理或重置部分路由状态。
3. 通过 `window.eval` 分发 `tooldock:navigate`。
4. 前端优先使用 `__TOOLDOCK_ROUTER__` 进行 SPA 跳转。
5. 如果路由对象不存在，则退化为 `location.assign` 或手动设置 pathname。

“浏览器”菜单在调试模式下打开 `http://localhost:5174`，即 Vite 开发服务器端口；发布模式下则打印日志并保留未来接入本地静态服务器的接口。

```mermaid
sequenceDiagram
    participant Menu as "托盘菜单"
    participant Tauri as "Tauri 壳层"
    participant Window as "WebView"
    participant Router as "Vue Router"
    participant Browser as "系统浏览器"

    Menu->>Tauri: "点击仪表盘"
    Tauri->>Window: "显示窗口"
    Tauri->>Window: "eval 分发 tooldock:navigate"
    Window->>Router: "__TOOLDOCK_ROUTER__.push('/dashboard')"
    Note over Window,Router: "若路由对象不可用则回退到 location.assign"

    Menu->>Tauri: "点击浏览器"
    alt "调试构建"
        Tauri->>Browser: "打开 http://localhost:5174"
    else "发布构建"
        Tauri->>Tauri: "记录日志并预留本地服务器路径"
    end
```

**图表来源**  
- [apps/desktop/src-tauri/src/lib.rs:90-145](file://apps/desktop/src-tauri/src/lib.rs#L90-L145)  
- [apps/web/src/router.ts:63-84](file://apps/web/src/router.ts#L63-L84)

**章节来源**  
- [apps/desktop/src-tauri/src/lib.rs:90-145](file://apps/desktop/src-tauri/src/lib.rs#L90-L145)  
- [apps/web/src/router.ts:63-84](file://apps/web/src/router.ts#L63-L84)

### `window.eval` 命令执行与安全性

当前代码中的 `window.eval` 主要用于：

- 分发前端自定义事件。
- 直接调用 `__TOOLDOCK_ROUTER__.push`。
- 直接修改 `window.location.hash` 和 `pathname`。

它不是通用命令执行通道，也没有参数序列化或返回值处理。这意味着：

- 所有导航目标都由 Rust 硬编码字符串组成。
- 如果未来需要动态参数，应优先使用 `window.emit` 传递结构化数据，而不是拼接可执行脚本。
- 当前 CSP 明确允许 `script-src 'unsafe-eval'`，这是 `window.eval` 能运行的前提。

```mermaid
flowchart TD
    Action["托盘菜单动作"] --> Eval["window.eval 执行 JS"]
    Eval --> Dispatch["分发 tooldock:navigate"]
    Eval --> Location["修改 location 或 pathname"]
    Dispatch --> RouterCheck{"__TOOLDOCK_ROUTER__ 可用？"}
    RouterCheck -->|是| Push["router.push(path)"]
    RouterCheck -->|否| Fallback["location.assign 或 pathname 赋值"]
    Location --> Fallback
```

**图表来源**  
- [apps/desktop/src-tauri/src/lib.rs:90-145](file://apps/desktop/src-tauri/src/lib.rs#L90-L145)  
- [apps/desktop/src-tauri/tauri.conf.json:22-31](file://apps/desktop/src-tauri/tauri.conf.json#L22-L31)

**章节来源**  
- [apps/desktop/src-tauri/src/lib.rs:90-145](file://apps/desktop/src-tauri/src/lib.rs#L90-L145)  
- [apps/desktop/src-tauri/tauri.conf.json:22-31](file://apps/desktop/src-tauri/tauri.conf.json#L22-L31)

### 本地服务器集成与开发环境 URL 处理

本地静态服务器是一个最小化 TCP 服务器，主要职责是在打包环境下为前端静态资源提供服务。其关键约束如下：

- 绑定 `127.0.0.1` 的随机端口。
- 拒绝非回环地址。
- 拒绝路径穿越。
- 仅允许 `GET` 和 `HEAD`。
- 禁止 `/api` 路径。
- Host 头白名单仅接受 `127.0.0.1`、`localhost`、`[::1]`、`::1`。
- 根路径返回 `index.html`。
- 未知文件返回 404。

```mermaid
flowchart TD
    Request["HTTP 请求"] --> Parse["解析方法与路径"]
    Parse --> Method{"GET 或 HEAD？"}
    Method -->|否| Forbidden405["返回 405"]
    Method -->|是| ApiCheck{"/api 开头？"}
    ApiCheck -->|是| NotFound404["返回 404"]
    ApiCheck -->|否| Resolve["解析静态路径"]
    Resolve --> Traversal{"存在路径穿越？"}
    Traversal -->|是| BadRequest400["返回 400"]
    Traversal -->|否| ReadFile["读取文件"]
    ReadFile --> Exists{"文件存在？"}
    Exists -->|否| NotFound404
    Exists -->|是| Send["返回内容与 MIME 类型"]
```

**图表来源**  
- [apps/desktop/src-tauri/src/local_server.rs:1-200](file://apps/desktop/src-tauri/src/local_server.rs#L1-L200)  
- [apps/desktop/src-tauri/src/local_server.rs:201-294](file://apps/desktop/src-tauri/src/local_server.rs#L201-L294)

开发环境和打包环境的区别：

| 环境 | 前端来源 | 行为 |
|---|---|---|
| 开发环境 | Vite 开发服务器 `http://localhost:5174` | `beforeDevCommand` 启动 Vite，`devUrl` 指向开发地址 |
| 打包环境 | 内置静态资源目录 | 当前托盘“浏览器”菜单未自动启动本地服务器，仅为后续预留 |

**章节来源**  
- [apps/desktop/src-tauri/src/local_server.rs:1-294](file://apps/desktop/src-tauri/src/local_server.rs#L1-L294)  
- [apps/desktop/src-tauri/tauri.conf.json:5-17](file://apps/desktop/src-tauri/tauri.conf.json#L5-L17)  
- [apps/desktop/src-tauri/src/lib.rs:118-133](file://apps/desktop/src-tauri/src/lib.rs#L118-L133)

### 事件发射器 Emitter 的使用

Tauri 的 `Emitter` trait 被用于窗口级事件广播。当前主要用法是：

- 后端通过 `window.emit("tooldock-focus-search", ())` 通知前端。
- 前端搜索面板监听 `tooldock:focus-search` 并聚焦输入框。

该机制适合“后端驱动前端 UI 状态”的场景，例如唤醒搜索面板、刷新数据或提示用户。对于需要双向数据交换或结果回调的场景，当前实现并不具备请求-响应语义，应谨慎扩展。

```mermaid
classDiagram
    class TauriBackend {
        +show_main_window()
        +toggle_main_window()
        +menu_event_handler()
    }

    class WebView {
        +emit(event, payload)
        +eval(script)
    }

    class FrontendEventListener {
        +addEventListener("tooldock:focus-search")
        +focusSearch()
    }

    TauriBackend --> WebView : "发送窗口事件"
    WebView --> FrontendEventListener : "触发 CustomEvent"
```

**图表来源**  
- [apps/desktop/src-tauri/src/lib.rs:24-45](file://apps/desktop/src-tauri/src/lib.rs#L24-L45)  
- [apps/web/src/modules/command-palette/command-palette.vue:55-70](file://apps/web/src/modules/command-palette/command-palette.vue#L55-L70)

**章节来源**  
- [apps/desktop/src-tauri/src/lib.rs:24-45](file://apps/desktop/src-tauri/src/lib.rs#L24-L45)  
- [apps/web/src/modules/command-palette/command-palette.vue:1-167](file://apps/web/src/modules/command-palette/command-palette.vue#L1-L167)

### 插件 iframe 通信协议

`plugins/iframe/protocol.ts` 定义了 iframe 插件与宿主之间的 postMessage 契约，包含协议版本、消息类型、会话标识、请求标识和基础校验函数。它不属于桌面 IPC 主链路，而是为未来插件体系预留的扩展协议。

| 字段 | 含义 |
|---|---|
| `protocolVersion` | 协议版本，当前固定为 1 |
| `type` | 消息类型，包括 ready、invoke、result、error、permission-request、permission-result、log |
| `pluginId` | 插件标识 |
| `sessionId` | 会话标识，用于隔离多个插件实例 |
| `requestId` | 请求标识，用于匹配 invoke 与 result |
| `payload` | 可选负载 |
| `error` | 可选错误对象，包含 code 和 message |

该协议还定义了沙箱标志，默认不包含 `allow-same-origin`，以降低跨源风险。

**章节来源**  
- [apps/web/src/plugins/iframe/protocol.ts:1-44](file://apps/web/src/plugins/iframe/protocol.ts#L1-L44)

## 依赖关系分析

```mermaid
graph LR
    RouterTs["router.ts"]
    PaletteVue["command-palette.vue"]
    MainRs["main.rs"]
    LibRs["lib.rs"]
    LocalServerRs["local_server.rs"]
    TauriConf["tauri.conf.json"]
    CapJson["capabilities/default.json"]
    PackageJson["package.json"]

    MainRs --> LibRs
    LibRs --> LocalServerRs
    LibRs --> TauriConf
    LibRs --> CapJson
    RouterTs --> PaletteVue
    PackageJson --> TauriConf
```

**图表来源**  
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)  
- [apps/web/src/modules/command-palette/command-palette.vue:1-167](file://apps/web/src/modules/command-palette/command-palette.vue#L1-L167)  
- [apps/desktop/src-tauri/src/main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)  
- [apps/desktop/src-tauri/src/lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)  
- [apps/desktop/src-tauri/src/local_server.rs:1-294](file://apps/desktop/src-tauri/src/local_server.rs#L1-L294)  
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)  
- [apps/desktop/src-tauri/capabilities/default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)  
- [package.json:1-33](file://package.json#L1-L33)

耦合关系总结：

- Rust 壳层与前端之间主要通过窗口事件和 `eval` 解耦，不直接依赖 Vue Router。
- 前端路由模块向后端暴露 `__TOOLDOCK_ROUTER__`，形成稳定的导航契约。
- 本地静态服务器是独立模块，当前未被托盘菜单在发布模式中使用。
- Tauri 配置和能力声明是基础设施依赖，不应混入业务逻辑。

**章节来源**  
- [apps/desktop/src-tauri/src/lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)  
- [apps/web/src/router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

## 性能与行为特征

- 托盘和热键操作通常只触发一次窗口展示或路由跳转，延迟主要来自窗口渲染和前端初始化。
- `window.emit` 是异步事件派发，不会阻塞 Rust 线程。
- `window.eval` 会在前端执行字符串脚本，应避免频繁调用和复杂逻辑。
- 本地静态服务器使用非阻塞 I/O 循环和线程池式请求处理，适合轻量静态资源服务。
- 路径解析、Host 白名单和 MIME 猜测都是轻量操作，时间复杂度接近 O(路径长度)。

优化建议：

- 避免在高频事件中重复 `window.eval`。
- 将导航参数放在 `CustomEvent.detail` 中，而不是拼接脚本。
- 如果未来需要大量 IPC 调用，应考虑 Tauri 的命令通道，并配合 TypeScript 类型定义。
- 本地静态服务器可扩展缓存响应头、支持 Range 和条件请求，但需保持最小攻击面。

## 故障排查指南

| 现象 | 可能原因 | 排查步骤 |
|---|---|---|
| 托盘点击后前端没有跳转 | Vue Router 未初始化或 `__TOOLDOCK_ROUTER__` 不存在 | 检查前端是否成功挂载路由对象；确认 `tooldock:navigate` 是否被监听 |
| 后端无法聚焦搜索面板 | 搜索面板未注册 `tooldock:focus-search` 事件 | 确认组件已加载且监听器已添加 |
| 打包后浏览器菜单无效 | 发布模式未启动本地静态服务器 | 检查是否实现了完整的本地服务器启动流程，而非仅打印日志 |
| 开发模式无法访问前端 | Vite 端口冲突或未启动 | 使用 `pnpm tauri:dev`，确认 `http://localhost:5174` 可访问 |
| CSP 阻止脚本执行 | 安全策略不允许 `eval` | 检查 `tauri.conf.json` 的 CSP，确认包含 `script-src 'unsafe-eval'` |
| 本地静态服务器返回 400 | 请求路径包含 `..` 等路径穿越 | 检查请求路径是否经过 `resolve_static_path` 校验 |
| 本地静态服务器返回 403 | Host 不在白名单 | 检查 HTTP Host 头是否为 `127.0.0.1`、`localhost`、`[::1]` 或 `::1` |
| 本地静态服务器返回 404 | 文件不存在或 `/api` 路径被拒绝 | 确认静态资源存在且路径不以 `/api` 开头 |

**章节来源**  
- [apps/desktop/src-tauri/src/lib.rs:90-145](file://apps/desktop/src-tauri/src/lib.rs#L90-L145)  
- [apps/desktop/src-tauri/src/local_server.rs:1-294](file://apps/desktop/src-tauri/src/local_server.rs#L1-L294)  
- [apps/desktop/src-tauri/tauri.conf.json:22-31](file://apps/desktop/src-tauri/tauri.conf.json#L22-L31)

## 结论

ToolDock 的 IPC 通信桥接当前以“托盘/热键 → Tauri → 窗口事件/eval → 前端路由”为主线。它简单、直接，适合桌面壳层驱动前端导航和 UI 焦点。`__TOOLDOCK_ROUTER__` 提供了稳定且低耦合的导航出口；`CustomEvent` 承担了后端到前端的单向通知职责；本地静态服务器为未来打包模式下的前端服务打下基础。

对于新的 IPC 需求，推荐以下原则：

- 优先使用 `window.emit` 传递结构化数据。
- 避免使用 `window.eval` 执行动态脚本。
- 路由跳转统一通过 `tooldock:navigate` 和 `__TOOLDOCK_ROUTER__`。
- 对后端传入的路径和资源路径始终做白名单和路径安全检查。
- 在发布环境中完善本地静态服务器的启动与关闭生命周期。
- 如果需要强类型和双向通信，应在 Tauri 命令层增加类型安全的 IPC 通道，并保持与现有事件协议的兼容。

## 附录：IPC 协议参考

### 事件名称与方向

| 事件名 | 方向 | 数据格式 | 用途 |
|---|---|---|---|
| `tooldock-focus-search` | 后端 → 前端 | 空载荷 | 触发搜索面板聚焦 |
| `tooldock:focus-search` | 前端内部事件 | 无 detail | 搜索面板监听并聚焦输入框 |
| `tooldock:navigate` | 后端 → 前端 | `{ path?: string }` | 触发前端路由跳转 |

### 路由同步协议

- 前端暴露 `__TOOLDOCK_ROUTER__` 作为 Vue Router 实例。
- 后端通过 `window.eval` 分发 `tooldock:navigate`。
- 前端优先使用 `router.push(path)`。
- 若路由对象不可用，则降级为 `location.assign` 或修改 `pathname`。

### 本地静态服务器错误码

| 状态码 | 含义 | 触发条件 |
|---|---|---|
| 200 | 成功 | GET/HEAD 请求命中静态文件 |
| 400 | 请求路径非法 | 路径穿越检测失败 |
| 403 | 主机不在白名单 | Host 不是回环地址 |
| 404 | 未找到 | 文件不存在或 `/api` 路径 |
| 405 | 方法不允许 | 非 GET/HEAD 请求 |

### 开发环境与打包环境对照

| 项目 | 开发环境 | 打包环境 |
|---|---|---|
| 前端服务 | Vite `http://localhost:5174` | 本地静态服务器或内嵌资源 |
| 构建命令 | `beforeDevCommand` | `beforeBuildCommand` |
| 前端产物目录 | 开发服务器内存或临时目录 | `frontendDist` |
| CSP | 允许 `unsafe-eval` | 允许 `unsafe-eval` |
| 浏览器菜单 | 打开开发 URL | 当前为预留实现 |

**章节来源**  
- [apps/web/src/router.ts:63-84](file://apps/web/src/router.ts#L63-L84)  
- [apps/desktop/src-tauri/src/lib.rs:90-145](file://apps/desktop/src-tauri/src/lib.rs#L90-L145)  
- [apps/desktop/src-tauri/src/local_server.rs:1-294](file://apps/desktop/src-tauri/src/local_server.rs#L1-L294)  
- [apps/desktop/src-tauri/tauri.conf.json:5-31](file://apps/desktop/src-tauri/tauri.conf.json#L5-L31)