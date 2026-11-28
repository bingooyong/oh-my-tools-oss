# Tauri IPC 接口

<cite>
**本文引用的文件**   
- [main.rs](file://apps/desktop/src-tauri/src/main.rs)
- [lib.rs](file://apps/desktop/src-tauri/src/lib.rs)
- [Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- [tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
- [default.json](file://apps/desktop/src-tauri/capabilities/default.json)
- [router.ts](file://apps/web/src/router.ts)
- [App.vue](file://apps/web/src/App.vue)
- [command-palette.vue](file://apps/web/src/modules/command-palette/command-palette.vue)
- [config.ts](file://apps/web/src/config.ts)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与资源特性](#性能与资源特性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：IPC 调用示例与最佳实践](#附录ipc-调用示例与最佳实践)

## 引言
本文档为 oh-my-tools 桌面端 ToolDock 的 Tauri 后端与前端桥接接口提供完整 API 参考。重点覆盖以下内容：
- Rust 后端暴露的系统级能力：托盘菜单、全局快捷键、自动启动、窗口管理与单实例控制。
- 前端与后端的通信机制：`window.eval` 注入事件、`CustomEvent` 派发以及 `__TOOLDOCK_ROUTER__` 导航桥接。
- macOS 特定集成：辅助应用激活策略、模板图标和 LaunchAgent 自启动。
- 权限模型、安全性约束和错误处理策略。
- 面向集成开发者的系统 API 使用指南与最佳实践。

需要特别说明的是，当前 ToolDock 后端未通过 `#[tauri::command]` 暴露传统 Tauri IPC 命令；系统级交互主要通过托盘、全局快捷键、自动启动插件和窗口事件完成。前端则通过 Vue Router 与自定义事件接收后端指令并驱动页面跳转或搜索框聚焦。

## 项目结构
ToolDock 采用 Tauri 2.x 架构：Rust 后端负责桌面系统集成，Vue 前端作为 Webview 内容运行在同一个进程中。

```mermaid
graph TB
    A["前端应用<br/>Vue + Vite"] --> B["Webview 窗口<br/>label: main"]
    C["Tauri 运行时"] --> B
    C --> D["托盘菜单"]
    C --> E["全局快捷键 Cmd+Shift+T"]
    C --> F["自动启动 LaunchAgent"]
    C --> G["单实例钩子"]
    C --> H["本地浏览器打开能力"]
    A --> I["Vue Router<br/>__TOOLDOCK_ROUTER__"]
    D --> J["事件派发 tooldock:navigate"]
    E --> K["切换主窗口显示"]
    F --> L["开机自启"]
    G --> M["重复启动时聚焦主窗口"]
```

**图示来源**
- [main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)
- [lib.rs:16-154](file://apps/desktop/src-tauri/src/lib.rs#L16-L154)
- [router.ts:70-84](file://apps/web/src/router.ts#L70-L84)

**章节来源**
- [main.rs:1-5](file://apps/desktop/src-tauri/src/main.rs#L1-L5)
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)
- [tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)

## 核心组件
本节从系统视角归纳 ToolDock 的核心能力。

| 类别 | 名称 | 行为说明 | 主要入口或触发点 |
|---|---|---|---|
| 窗口管理 | `show_main_window` | 显示主窗口、取消最小化、设置焦点，并向前端派发聚焦搜索框的事件 | 托盘菜单、全局快捷键、单实例钩子 |
| 窗口切换 | `toggle_main_window` | 根据可见性隐藏或显示主窗口 | 全局快捷键、托盘图标左键点击 |
| 托盘菜单 | 内置菜单项 | 打开、快速面板、浏览器模式、仪表盘、工作流、退出 | 托盘右键菜单 |
| 全局快捷键 | `Cmd+Shift+T` | 按下时切换主窗口可见性 | `tauri_plugin_global_shortcut` |
| 自动启动 | LaunchAgent | macOS 上通过 LaunchAgent 实现开机自启 | `tauri_plugin_autostart` |
| 单实例 | 单实例钩子 | 再次启动时直接显示已有主窗口 | `tauri_plugin_single_instance` |
| 浏览器模式 | 打开本地服务 | 开发环境打开 `http://localhost:5174`；发布包中预留本地静态服务器路径 | 托盘菜单“在浏览器中打开” |
| 导航桥接 | `tooldock:navigate` | 后端通过 `eval` 派发事件，前端路由接收并跳转 | 仪表盘、工作流菜单项 |
| 搜索聚焦 | `tooldock:focus-search` | 后端派发事件，命令面板监听并聚焦输入框 | 显示主窗口时 |

**章节来源**
- [lib.rs:16-154](file://apps/desktop/src-tauri/src/lib.rs#L16-L154)
- [router.ts:70-84](file://apps/web/src/router.ts#L70-L84)
- [command-palette.vue:57-57](file://apps/web/src/modules/command-palette/command-palette.vue#L57-L57)

## 架构总览
ToolDock 不依赖传统 IPC 命令路由，而是以“系统事件 → 窗口回调 → 前端事件”的方式协作。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant Tray as "托盘菜单"
    participant Backend as "Tauri 后端"
    participant Window as "Webview 主窗口"
    participant Router as "Vue Router"
    participant CommandPalette as "命令面板"

    User->>Tray: "点击仪表盘"
    Tray->>Backend: "菜单事件 id=dashboard"
    Backend->>Window: "显示主窗口"
    Backend->>Window: "执行 eval 派发 tooldock:navigate"
    Window->>Router: "路由 push('/dashboard')"
    Note over Router,CommandPalette: "仅做页面导航，不修改搜索状态"

    User->>Backend: "按下 Cmd+Shift+T"
    Backend->>Window: "切换可见性"
    Backend->>Window: "显示时派发 tooldock:focus-search"
    Window->>CommandPalette: "监听 tooldock:focus-search 并聚焦"
```

**图示来源**
- [lib.rs:86-118](file://apps/desktop/src-tauri/src/lib.rs#L86-L118)
- [lib.rs:126-146](file://apps/desktop/src-tauri/src/lib.rs#L126-L146)
- [lib.rs:16-35](file://apps/desktop/src-tauri/src/lib.rs#L16-L35)
- [router.ts:70-84](file://apps/web/src/router.ts#L70-L84)
- [command-palette.vue:57-57](file://apps/web/src/modules/command-palette/command-palette.vue#L57-L57)

## 详细组件分析

### Rust 后端：窗口管理与系统事件
后端通过 `run()` 初始化 Tauri 应用，注册托盘、快捷键、自动启动、单实例和窗口事件。核心逻辑集中在 `lib.rs`。

#### 窗口显示与切换
- `show_main_window`：
  - 获取 label 为 `main` 的 Webview 窗口。
  - 调用显示、取消最小化、设置焦点。
  - 向窗口派发 `tooldock-focus-search` 原生事件。
  - 通过 `window.eval` 派发 `tooldock:focus-search` 自定义 DOM 事件，供前端命令面板监听。
- `toggle_main_window`：
  - 若窗口可见则隐藏。
  - 否则调用 `show_main_window`。

```mermaid
flowchart TD
    Start(["触发窗口操作"]) --> CheckVisible{"窗口是否可见"}
    CheckVisible -->|是| Hide["隐藏窗口"]
    CheckVisible -->|否| Show["显示窗口"]
    Show --> Unminimize["取消最小化"]
    Unminimize --> Focus["设置窗口焦点"]
    Focus --> EmitNative["派发原生事件 tooldock-focus-search"]
    EmitNative --> EmitDOM["派发 DOM 事件 tooldock:focus-search"]
    EmitDOM --> End(["完成"])
    Hide --> End
```

**图示来源**
- [lib.rs:16-35](file://apps/desktop/src-tauri/src/lib.rs#L16-L35)

**章节来源**
- [lib.rs:16-35](file://apps/desktop/src-tauri/src/lib.rs#L16-L35)

#### 托盘菜单与交互事件
托盘菜单包含以下菜单项：
- 打开 / 快速面板：显示主窗口。
- 在浏览器中打开：开发环境打开本地开发端口；发布版本输出日志提示。
- 仪表盘：显示主窗口并跳转到 `/dashboard`。
- 工作流：重置哈希路径并跳转到 `/workflows`。
- 退出：终止进程。

托盘图标支持：
- 模板图标：macOS 下自动适配浅色与深色主题。
- 左键点击：切换主窗口可见性。
- 右键菜单：由 `on_menu_event` 分发。

```mermaid
sequenceDiagram
    participant User as "用户"
    participant TrayIcon as "托盘图标"
    participant Menu as "托盘菜单"
    participant Backend as "后端"
    participant Window as "主窗口"
    participant Browser as "系统浏览器"

    User->>Menu: "选择仪表盘"
    Menu->>Backend: "id=dashboard"
    Backend->>Window: "显示并跳转 /dashboard"

    User->>Menu: "选择在浏览器中打开"
    Menu->>Backend: "id=browser"
    alt "开发模式"
        Backend->>Browser: "打开 http://localhost:5174"
    else "发布模式"
        Backend-->>User: "保留本地静态服务器扩展点"
    end

    User->>TrayIcon: "左键点击"
    TrayIcon->>Backend: "切换主窗口"
```

**图示来源**
- [lib.rs:72-118](file://apps/desktop/src-tauri/src/lib.rs#L72-L118)
- [lib.rs:126-146](file://apps/desktop/src-tauri/src/lib.rs#L126-L146)

**章节来源**
- [lib.rs:72-146](file://apps/desktop/src-tauri/src/lib.rs#L72-L146)

#### 全局快捷键
- 快捷键组合：`Cmd+Shift+T`。
- 行为：按下时调用 `toggle_main_window`。
- 冲突处理：注册失败时打印错误信息，提示可能被其他应用占用。

```mermaid
stateDiagram-v2
    [*] --> 已注册
    已注册 --> 按下 : "Cmd+Shift+T"
    按下 --> 切换窗口 : "toggle_main_window"
    切换窗口 --> 已注册
    已注册 --> 注册失败 : "快捷键被占用"
    注册失败 --> 已注册 : "继续运行"
```

**图示来源**
- [lib.rs:126-146](file://apps/desktop/src-tauri/src/lib.rs#L126-L146)

**章节来源**
- [lib.rs:126-146](file://apps/desktop/src-tauri/src/lib.rs#L126-L146)

#### 自动启动
- 使用 `tauri_plugin_autostart`。
- macOS 使用 `LaunchAgent`。
- 未在前端暴露开关；如需配置应结合后续扩展层进行设置。

**章节来源**
- [lib.rs:45-53](file://apps/desktop/src-tauri/src/lib.rs#L45-L53)
- [Cargo.toml:18-23](file://apps/desktop/src-tauri/Cargo.toml#L18-L23)

#### 单实例
- 通过 `tauri_plugin_single_instance` 注册钩子。
- 当检测到重复启动时，调用 `show_main_window` 聚焦已有窗口。

**章节来源**
- [lib.rs:45-53](file://apps/desktop/src-tauri/src/lib.rs#L45-L53)

#### 窗口关闭行为
- 拦截关闭请求：阻止默认关闭。
- 改为隐藏窗口，使应用在后台驻留，便于托盘和快捷键唤醒。

**章节来源**
- [lib.rs:154-162](file://apps/desktop/src-tauri/src/lib.rs#L154-L162)

### 前端导航桥接：`__TOOLDOCK_ROUTER__`
前端通过 Vue Router 定义路由，并在模块加载后将路由器对象挂载到 `window.__TOOLDOCK_ROUTER__`。同时监听 `tooldock:navigate` 事件，将后端传递的路径交给路由处理。

```mermaid
sequenceDiagram
    participant Backend as "后端"
    participant Window as "Webview"
    participant Router as "Vue Router"
    participant App as "应用"

    Backend->>Window: "eval 派发 tooldock:navigate"
    Window->>Router: "router.push(path)"
    Router-->>App: "渲染目标页面"
```

**图示来源**
- [lib.rs:96-113](file://apps/desktop/src-tauri/src/lib.rs#L96-L113)
- [router.ts:70-84](file://apps/web/src/router.ts#L70-L84)

**章节来源**
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

### 前端搜索聚焦：`tooldock:focus-search`
命令面板监听 `tooldock:focus-search`，并在收到事件时调用内部聚焦逻辑。这使后端显示主窗口时可以直接唤起搜索体验。

```mermaid
sequenceDiagram
    participant Backend as "后端"
    participant Window as "Webview"
    participant CommandPalette as "命令面板"

    Backend->>Window: "显示主窗口"
    Backend->>Window: "派发 tooldock:focus-search"
    Window->>CommandPalette: "监听器触发聚焦"
```

**图示来源**
- [lib.rs:16-35](file://apps/desktop/src-tauri/src/lib.rs#L16-L35)
- [command-palette.vue:57-57](file://apps/web/src/modules/command-palette/command-palette.vue#L57-L57)

**章节来源**
- [command-palette.vue:57-57](file://apps/web/src/modules/command-palette/command-palette.vue#L57-L57)

### macOS 特定集成
- 激活策略：设置为 `Accessory`，表示该程序可作为菜单栏工具存在，而不是主应用窗口应用。
- 模板图标：托盘图标启用模板模式，自动跟随系统外观变化。
- 最低系统版本：Tauri 打包配置要求 macOS 12.0。

```mermaid
flowchart TD
    Mac["macOS 应用"] --> Policy["ActivationPolicy::Accessory"]
    Mac --> Template["托盘图标模板模式"]
    Mac --> LaunchAgent["LaunchAgent 自动启动"]
    Mac --> MinVersion["最低系统版本 12.0"]
```

**图示来源**
- [lib.rs:62-64](file://apps/desktop/src-tauri/src/lib.rs#L62-L64)
- [lib.rs:72-85](file://apps/desktop/src-tauri/src/lib.rs#L72-L85)
- [lib.rs:45-53](file://apps/desktop/src-tauri/src/lib.rs#L45-L53)
- [tauri.conf.json:31-41](file://apps/desktop/src-tauri/tauri.conf.json#L31-L41)

**章节来源**
- [lib.rs:62-85](file://apps/desktop/src-tauri/src/lib.rs#L62-L85)
- [tauri.conf.json:31-41](file://apps/desktop/src-tauri/tauri.conf.json#L31-L41)

## 依赖关系分析
ToolDock 的后端依赖 Tauri 及其生态插件，前端依赖 Vue Router 和 Naive UI。

```mermaid
graph LR
    A["Cargo.toml"] --> B["tauri 2"]
    A --> C["tauri-plugin-shell"]
    A --> D["tauri-plugin-single-instance"]
    A --> E["tauri-plugin-global-shortcut"]
    A --> F["tauri-plugin-autostart"]
    G["tauri.conf.json"] --> H["main 窗口"]
    G --> I["安全 CSP 配置"]
    J["router.ts"] --> K["Vue Router"]
    L["App.vue"] --> M["Naive UI 主题"]
```

**图示来源**
- [Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)

**章节来源**
- [Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)
- [App.vue:1-52](file://apps/web/src/App.vue#L1-L52)

## 性能与资源特性
- 构建优化：Release 配置启用 `panic = "abort"`、单代码生成单元和 LTO，有利于减小体积和提升启动性能。
- 窗口行为：关闭窗口时隐藏而非退出，减少重复创建窗口的开销。
- 托盘与快捷键：轻量系统级交互，避免频繁跨进程 IPC。
- 前端路由：按需懒加载页面组件，降低初始加载压力。

**章节来源**
- [Cargo.toml:24-28](file://apps/desktop/src-tauri/Cargo.toml#L24-L28)
- [lib.rs:154-162](file://apps/desktop/src-tauri/src/lib.rs#L154-L162)
- [router.ts:1-84](file://apps/web/src/router.ts#L1-L84)

## 故障排查指南

### 全局快捷键无法注册
- 现象：控制台输出快捷键注册失败，提示可能被其他应用占用。
- 原因：系统或其他应用已注册相同快捷键。
- 建议：更换快捷键组合；在后续设置扩展中提供可配置快捷键。

**章节来源**
- [lib.rs:126-146](file://apps/desktop/src-tauri/src/lib.rs#L126-L146)

### 托盘图标为空或缺失
- 现象：托盘图标显示异常或回退到窗口图标。
- 原因：托盘图标 PNG 缺失或加载失败。
- 行为：代码会尝试使用默认窗口图标；若仍失败则抛出预期错误。
- 建议：确保 `icons/tray-icon.png` 存在且可被 `include_bytes!` 读取。

**章节来源**
- [lib.rs:72-85](file://apps/desktop/src-tauri/src/lib.rs#L72-L85)

### 仪表盘与工作流跳转无效
- 现象：点击托盘菜单中的仪表盘或工作流后页面未跳转。
- 原因：
  - 前端路由尚未初始化。
  - `__TOOLDOCK_ROUTER__` 未挂载。
  - 前端事件监听未生效。
- 建议：确认 Vue Router 模块已加载，检查 `router.ts` 是否在应用启动时执行。

**章节来源**
- [lib.rs:96-113](file://apps/desktop/src-tauri/src/lib.rs#L96-L113)
- [router.ts:70-84](file://apps/web/src/router.ts#L70-L84)

### 命令面板未聚焦
- 现象：显示主窗口后命令面板没有自动聚焦。
- 原因：前端未监听 `tooldock:focus-search` 或监听器未绑定。
- 建议：确认命令面板模块已加载并注册对应事件监听。

**章节来源**
- [lib.rs:16-35](file://apps/desktop/src-tauri/src/lib.rs#L16-L35)
- [command-palette.vue:57-57](file://apps/web/src/modules/command-palette/command-palette.vue#L57-L57)

### 自动启动未生效
- 现象：重启后未自动启动。
- 原因：LaunchAgent 权限或配置未正确安装。
- 建议：检查应用签名、权限和 Tauri 自动启动插件的安装结果。

**章节来源**
- [lib.rs:45-53](file://apps/desktop/src-tauri/src/lib.rs#L45-L53)

## 结论
ToolDock 当前以托盘、全局快捷键和自动启动为核心系统能力，通过事件派发与前端路由桥接完成用户交互。它没有暴露传统 Tauri IPC 命令，而是采用更贴近系统集成的方式：窗口管理、托盘菜单、快捷键和自动启动插件共同构成后端能力，前端通过 `CustomEvent` 和 `__TOOLDOCK_ROUTER__` 完成导航与搜索聚焦。未来扩展时可在此基础上增加权限校验、参数化 IPC 命令和前端统一事件总线，以提升可测试性和可维护性。

## 附录：IPC 调用示例与最佳实践

### 从前端触发系统级操作的建议模式
由于当前后端未暴露 `#[tauri::command]`，推荐以下模式：

1. **通过托盘菜单触发后端动作**  
   前端不直接调用系统 API，而是通过托盘菜单或快捷键间接触发后端行为。例如，点击“在浏览器中打开”由后端决定打开本地开发地址或扩展后的本地静态服务器。

2. **通过 `window.eval` 派发前端事件**  
   后端通过 `window.eval` 派发 `tooldock:navigate` 或 `tooldock:focus-search`，前端监听这些事件并执行路由跳转或 UI 聚焦。这是当前 ToolDock 的主要跨层通信方式。

3. **使用 `__TOOLDOCK_ROUTER__` 作为导航桥接**  
   前端将 Vue Router 挂载到 `window.__TOOLDOCK_ROUTER__`，后端优先使用该对象执行 `push`；若不存在则回退到 `location.assign`，保证兼容性。

4. **在新增系统能力时补充权限声明**  
   新增后端能力时，应在 `capabilities/default.json` 中声明所需权限，例如 `core:tray:default`、`core:window:default`、`shell:allow-open`。

5. **对不可信输入进行校验**  
   虽然当前后端派发路径为常量字符串，但未来若允许前端传入路径，应增加白名单校验、禁止危险协议和外部跳转。

6. **保持错误可观测**  
   对快捷键注册、托盘图标加载、窗口操作等可能失败的步骤记录日志或返回明确错误信息，便于调试。

7. **macOS 集成注意事项**  
   - 使用 `ActivationPolicy::Accessory` 使应用符合菜单栏工具语义。
   - 使用模板图标提升主题一致性。
   - 使用 LaunchAgent 时注意签名与权限。

**章节来源**
- [lib.rs:16-113](file://apps/desktop/src-tauri/src/lib.rs#L16-L113)
- [default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)
- [router.ts:70-84](file://apps/web/src/router.ts#L70-L84)