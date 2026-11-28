# 自动启动与 LaunchAgent

<cite>
**本文引用的文件**   
- [lib.rs](file://apps/desktop/src-tauri/src/lib.rs)
- [Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- [Cargo.lock](file://apps/desktop/src-tauri/Cargo.lock)
- [default.json](file://apps/desktop/src-tauri/capabilities/default.json)
- [0004-menubar-lifecycle.md](file://docs/adr/0004-menubar-lifecycle.md)
- [CHANGELOG.md](file://CHANGELOG.md)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构定位](#项目结构定位)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考虑](#性能考虑)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：LaunchAgent 文件结构与系统级集成说明](#附录launchagent-文件结构与系统级集成说明)

## 引言
本文围绕 ToolDock 桌面端的自动启动能力展开，重点解释以下方面：
- Tauri 2 中 `tauri_plugin_autostart` 的配置方式。
- macOS 上通过 `MacosLauncher::LaunchAgent` 实现的自动启动机制。
- 自动启动的启用、禁用逻辑在当前代码中的位置与边界。
- 用户偏好存储和系统级集成的现状。
- LaunchAgent 文件结构、启动流程与权限模型。
- 面向系统集成者的完整实现指南。

需要特别注意：当前仓库中的自动启动功能以“注册并声明 LaunchAgent”为主；自动启用的显式开关、用户偏好写入以及 LaunchAgent 文件的生成路径在已分析源码中未出现直接实现。本文会明确区分“已实现行为”和“系统预期行为”。

## 项目结构定位
自动启动相关代码集中在 Tauri 桌面端 Rust 后端：
- 插件声明：[Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- 插件初始化与 LaunchAgent 选择：[lib.rs](file://apps/desktop/src-tauri/src/lib.rs)
- 能力与权限配置：[default.json](file://apps/desktop/src-tauri/capabilities/default.json)
- 版本与功能记录：[CHANGELOG.md](file://CHANGELOG.md)
- 菜单栏生命周期设计决策：[0004-menubar-lifecycle.md](file://docs/adr/0004-menubar-lifecycle.md)

```mermaid
graph TB
    A["应用入口<br/>apps/desktop/src-tauri/src/lib.rs"] --> B["Tauri 构建器"]
    B --> C["Shell 插件"]
    B --> D["单实例插件"]
    B --> E["自动启动插件<br/>tauri-plugin-autostart"]
    B --> F["全局快捷键插件"]
    E --> G["macOS LaunchAgent 自动启动"]
    H["包依赖<br/>apps/desktop/src-tauri/Cargo.toml"] --> E
    I["能力定义<br/>apps/desktop/src-tauri/capabilities/default.json"] --> B
```

**图示来源**   
- [lib.rs:32-53](file://apps/desktop/src-tauri/src/lib.rs#L32-L53)
- [Cargo.toml:13-23](file://apps/desktop/src-tauri/Cargo.toml#L13-L23)
- [default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)

**章节来源**   
- [lib.rs:1-194](file://apps/desktop/src-tauri/src/lib.rs#L1-L194)
- [Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [default.json:1-14](file://apps/desktop/src-tauri/capabilities/default.json#L1-L14)

## 核心组件
- `tauri_plugin_autostart`：作为 Tauri 插件被初始化，负责跨平台自动启动能力。
- `MacosLauncher::LaunchAgent`：macOS 上选择 LaunchAgent 作为自动启动后端。
- `run()`：Tauri 应用初始化入口，集中注册 Shell、单实例、自动启动、全局快捷键等插件。
- 菜单栏与窗口控制：隐藏而非退出，配合自动启动形成常驻体验。

当前实现的关键点：
- 自动启动插件被初始化时传入 `MacosLauncher::LaunchAgent`。
- 第二个参数为 `None`，表示使用默认启动选项。
- 源码中没有调用自动启动的查询、启用或禁用 API，因此“是否启用自动启动”的状态判断与用户设置不在本仓库中体现。

**章节来源**   
- [lib.rs:32-53](file://apps/desktop/src-tauri/src/lib.rs#L32-L53)
- [0004-menubar-lifecycle.md:1-20](file://docs/adr/0004-menubar-lifecycle.md#L1-L20)
- [CHANGELOG.md:1-26](file://CHANGELOG.md#L1-L26)

## 架构总览
下图展示 Tauri 应用启动时插件装配顺序，以及自动启动在整体架构中的位置。

```mermaid
sequenceDiagram
    participant OS as "操作系统"
    participant App as "ToolDock 应用"
    participant Tauri as "Tauri 运行时"
    participant AutoStart as "自动启动插件"
    participant LA as "LaunchAgent"
    participant Tray as "菜单栏托盘"
    participant Window as "主窗口"

    OS->>App: "用户启动应用"
    App->>Tauri: "初始化 Builder"
    Tauri->>AutoStart: "注册 tauri_plugin_autostart"
    AutoStart->>LA: "选择 LaunchAgent 后端"
    Tauri->>Tray: "创建菜单栏托盘"
    Tauri->>Window: "显示主窗口"
    Note over AutoStart,LA: "自动启动后端已注册；<br/>当前代码未显式启用或禁用自动启动"
```

**图示来源**   
- [lib.rs:32-53](file://apps/desktop/src-tauri/src/lib.rs#L32-L53)
- [0004-menubar-lifecycle.md:1-20](file://docs/adr/0004-menubar-lifecycle.md#L1-L20)

## 详细组件分析

### Tauri 自动启动插件初始化
在应用初始化阶段，自动启动插件通过 `tauri_plugin_autostart::init` 注入到 Tauri 构建器中。其关键参数是：
- 第一个参数：`MacosLauncher::LaunchAgent`，指定 macOS 使用 LaunchAgent。
- 第二个参数：`None`，表示不传递额外启动选项。

这意味着：
- 该实现选择 macOS 的系统级登录项机制。
- 没有自定义启动命令、工作目录、环境变量或延迟启动等高级配置。
- 自动启动的“启用状态”不在当前代码中管理。

```mermaid
flowchart TD
    Start(["应用初始化"]) --> InitBuilder["初始化 Tauri Builder"]
    InitBuilder --> RegisterShell["注册 Shell 插件"]
    InitBuilder --> RegisterSingleInstance["注册单实例插件"]
    InitBuilder --> RegisterAutostart["注册自动启动插件"]
    RegisterAutostart --> SelectLauncher["选择 MacosLauncher::LaunchAgent"]
    SelectLauncher --> DefaultOptions["使用默认启动选项 None"]
    DefaultOptions --> Ready(["插件可用"])
```

**图示来源**   
- [lib.rs:32-53](file://apps/desktop/src-tauri/src/lib.rs#L32-L53)

**章节来源**   
- [lib.rs:32-53](file://apps/desktop/src-tauri/src/lib.rs#L32-L53)

### 菜单栏、窗口生命周期与自动启动的关系
菜单栏生命周期文档明确指出，macOS 激活策略为 `Accessory`，关闭窗口仅隐藏进程，退出只能通过托盘菜单。这与自动启动配合后，用户体验通常是：
- 应用首次运行后，可配置自动启动。
- 之后用户注销再登录时，系统通过 LaunchAgent 拉起应用。
- 应用进入菜单栏常驻模式，不再占用 Dock 图标。

```mermaid
stateDiagram-v2
    [*] --> 已安装
    已安装 --> 已启动 : "用户启动或系统自动启动"
    已启动 --> 已隐藏 : "关闭窗口"
    已隐藏 --> 已显示 : "托盘点击或快捷键"
    已显示 --> 已隐藏 : "关闭窗口"
    已隐藏 --> 已退出 : "托盘退出"
    已显示 --> 已退出 : "托盘退出"
    已退出 --> [*]
```

**图示来源**   
- [lib.rs:55-150](file://apps/desktop/src-tauri/src/lib.rs#L55-L150)
- [0004-menubar-lifecycle.md:1-20](file://docs/adr/0004-menubar-lifecycle.md#L1-L20)

**章节来源**   
- [lib.rs:55-150](file://apps/desktop/src-tauri/src/lib.rs#L55-L150)
- [0004-menubar-lifecycle.md:1-20](file://docs/adr/0004-menubar-lifecycle.md#L1-L20)

### 自动启动启用/禁用逻辑现状
当前源码只做了两件事：
1. 引入并初始化自动启动插件。
2. 将 macOS 启动器设置为 `LaunchAgent`。

源码中并没有：
- 查询自动启动是否已启用。
- 根据用户设置启用或禁用自动启动。
- 将自动启动偏好写入用户配置。
- 暴露前端可用的自动启动开关。

因此，从仓库证据看，自动启动的“用户开关层”尚未实现；它更像一个基础设施能力预留。

**章节来源**   
- [lib.rs:32-53](file://apps/desktop/src-tauri/src/lib.rs#L32-L53)

### 用户偏好存储
当前仓库中与自动启动相关的用户偏好存储并未出现在已分析的 Rust 代码中。如果未来要支持“用户可选择是否自动启动”，建议：
- 新增一个布尔型用户偏好字段，例如 `auto_start_enabled`。
- 在应用设置界面中暴露开关。
- 每次切换时调用自动启动插件的启用或禁用 API。
- 将状态持久化到用户配置目录。

这部分属于扩展建议，不是当前已实现逻辑。

[本节为扩展设计建议，不直接分析具体文件]

### 权限要求与安全模型
macOS LaunchAgent 是用户会话级别的自动启动机制，通常不需要管理员权限。但自动启动涉及以下安全边界：
- 应用必须对目标 LaunchAgent 文件所在目录具有写入权限。
- 应用只能操作当前用户账户下的 LaunchAgent 配置。
- 如果应用被签名，打包后的二进制路径会影响 LaunchAgent 启动的应用路径。
- 未签名或 ad-hoc 签名的应用在自动化场景下可能受到 macOS 安全策略影响。

当前仓库发布说明提到 macOS 打包可能是 ad-hoc 或未签名，因此在生产环境应结合代码签名与公证流程保证自动启动稳定性。

**章节来源**   
- [CHANGELOG.md:1-26](file://CHANGELOG.md#L1-L26)
- [0004-menubar-lifecycle.md:1-20](file://docs/adr/0004-menubar-lifecycle.md#L1-L20)

## 依赖关系分析
自动启动功能的依赖链如下：
- 应用 crate `tooldock_lib` 依赖 `tauri-plugin-autostart`。
- `tauri-plugin-autostart` 依赖 `auto-launch`、`serde`、`serde_json`、`tauri`、`tauri-plugin`、`thiserror`。
- 注意：`auto-launch` 在 Cargo.lock 中保留 Windows 相关依赖（如 `winreg`），表明底层库仍包含多平台实现，但本应用只在 Tauri 插件层面选择 `LaunchAgent`。

```mermaid
graph LR
    ToolDock["tooldock_lib"] --> TauriPluginAutostart["tauri-plugin-autostart 2.5.1"]
    TauriPluginAutostart --> AutoLaunch["auto-launch 0.5.0"]
    TauriPluginAutostart --> Serde["serde"]
    TauriPluginAutostart --> SerdeJson["serde_json"]
    TauriPluginAutostart --> TauriCore["tauri"]
    TauriPluginAutostart --> TauriPlugin["tauri-plugin"]
    TauriPluginAutostart --> ThisError["thiserror"]
```

**图示来源**   
- [Cargo.toml:13-23](file://apps/desktop/src-tauri/Cargo.toml#L13-L23)
- [Cargo.lock:3558-3569](file://apps/desktop/src-tauri/Cargo.lock#L3558-L3569)
- [Cargo.lock:211-219](file://apps/desktop/src-tauri/Cargo.lock#L211-L219)

**章节来源**   
- [Cargo.toml:13-23](file://apps/desktop/src-tauri/Cargo.toml#L13-L23)
- [Cargo.lock:3558-3569](file://apps/desktop/src-tauri/Cargo.lock#L3558-L3569)
- [Cargo.lock:211-219](file://apps/desktop/src-tauri/Cargo.lock#L211-L219)

## 性能考虑
- LaunchAgent 由系统调度，在用户登录时加载，不会增加应用正常启动的额外负担。
- 当前代码没有主动轮询自动启动状态，也没有频繁读写文件系统，因此不存在明显性能热点。
- 如果后续加入用户设置驱动的启用/禁用逻辑，应避免在热路径中重复解析 LaunchAgent 文件或用户配置。

[本节为通用性能指导，不直接分析具体文件]

## 故障排查指南
常见问题与排查方向：

| 问题 | 可能原因 | 排查建议 |
| --- | --- | --- |
| 应用无法自动启动 | 自动启动未被启用 | 检查是否调用了自动启动启用 API；当前源码未实现启用逻辑 |
| 自动启动成功但应用异常退出 | 应用路径或签名不正确 | 确认打包产物路径与签名状态 |
| 自动启动权限失败 | 用户目录无写权限 | 检查用户目录及 LaunchAgent 写入权限 |
| 开发调试时自动启动不稳定 | ad-hoc 签名或沙盒限制 | 结合代码签名与公证流程验证 |
| 快捷键或托盘交互异常 | 菜单栏生命周期与自动启动共同作用 | 先验证手动启动是否正常，再验证自动启动 |

**章节来源**   
- [CHANGELOG.md:1-26](file://CHANGELOG.md#L1-L26)
- [lib.rs:55-150](file://apps/desktop/src-tauri/src/lib.rs#L55-L150)

## 结论
本项目在 Tauri 2 中引入了 `tauri_plugin_autostart`，并在 macOS 上选择了 `LaunchAgent` 作为自动启动后端。这构成了自动启动的基础设施，但当前源码尚未实现：
- 自动启动状态的查询。
- 自动启动的启用与禁用。
- 用户偏好的持久化。
- 前端自动启动开关。

因此，现有实现更适合理解为“系统级自动启动能力已接入，但用户控制层尚未完成”。系统集成者可以在这个基础上补充状态管理、用户设置 UI 和 LaunchAgent 文件生命周期管理。

[本节为总结性内容，不直接分析具体文件]

## 附录：LaunchAgent 文件结构与系统级集成说明

### LaunchAgent 文件结构图
LaunchAgent 是 macOS 用户会话服务管理器，自动启动应用通常通过一个 `.plist` 文件描述要启动的程序。概念结构如下：

```mermaid
graph TB
    UserHome["用户主目录"] --> Library["~/Library"]
    Library --> LaunchAgents["~/Library/LaunchAgents"]
    LaunchAgents --> Plist["com.tooldock.autostart.plist"]
    Plist --> BundleID["BundleIdentifier"]
    Plist --> Program["Program 或 ProgramArguments"]
    Plist --> RunAtLoad["RunAtLoad"]
    Plist --> KeepAlive["KeepAlive"]
    Plist --> StandardOut["StandardOutPath"]
    PListErr["StandardErrorPath"] --> Plist
```

说明：
- `~/Library/LaunchAgents` 是当前用户可管理的 LaunchAgent 目录。
- `.plist` 文件中通常需要配置应用标识、程序路径、是否在登录时运行、日志输出等。
- 自动启动插件的职责之一是确保这些元数据与应用安装路径一致。

此图为概念结构，用于帮助理解系统级集成，不对应仓库中的具体文件。

[本图为概念图，不包含图示来源]

### 自动启动流程图
下面展示从应用初始化到系统自动启动的端到端流程：

```mermaid
flowchart TD
    Install["应用安装"] --> Init["应用初始化"]
    Init --> PluginInit["初始化 tauri_plugin_autostart"]
    PluginInit --> LauncherChoice["选择 LaunchAgent"]
    LauncherChoice --> EnableCheck{"是否需要启用自动启动"}
    EnableCheck -->|否| Idle["保持默认状态"]
    EnableCheck -->|是| WriteAgent["写入 LaunchAgent 配置"]
    WriteAgent --> RegisterAgent["向 launchd 注册服务"]
    RegisterAgent --> LoginWait["等待用户登录"]
    LoginWait --> LaunchApp["系统启动应用"]
    LaunchApp --> TrayMode["进入菜单栏常驻模式"]
```

**图示来源**   
- [lib.rs:32-53](file://apps/desktop/src-tauri/src/lib.rs#L32-L53)
- [0004-menubar-lifecycle.md:1-20](file://docs/adr/0004-menubar-lifecycle.md#L1-L20)

### 权限模型说明
| 角色 | 权限范围 | 说明 |
| --- | --- | --- |
| 普通用户 | 读写 `~/Library/LaunchAgents` | 可以管理自身用户的自动启动项 |
| 应用进程 | 写入当前用户 LaunchAgent 目录 | 不应尝试写入系统级 `/Library/LaunchAgents` |
| 管理员 | 可管理系统级 LaunchAgent | 自动启动一般不需要管理员权限 |
| 系统 launchd | 读取并执行 LaunchAgent 配置 | 在用户登录时加载并启动应用 |

### 系统集成实现指南
基于当前仓库的实现，建议按以下步骤完善自动启动：

1. **确认插件已注册**  
   当前已在 `run()` 中初始化 `tauri_plugin_autostart`，并使用 `MacosLauncher::LaunchAgent`。这是正确的起点。

2. **添加自动启动状态查询**  
   在应用启动时查询自动启动是否已启用，以便 UI 正确反映当前状态。

3. **实现启用与禁用逻辑**  
   - 启用：调用自动启动插件的启用方法，使 LaunchAgent 生效。
   - 禁用：调用禁用方法，移除或停用对应 LaunchAgent 配置。

4. **管理 LaunchAgent 文件**  
   - 将 `.plist` 文件放在 `~/Library/LaunchAgents`。
   - 使用唯一且稳定的 Bundle Identifier。
   - 确保 `Program` 指向打包后的应用二进制路径。
   - 避免重复注册多个同名 LaunchAgent。

5. **处理用户偏好**  
   - 新增布尔类型用户偏好，保存自动启动开关。
   - 在设置变更时同步系统状态。
   - 在卸载或升级时清理旧配置。

6. **处理权限与错误**  
   - 捕获并提示权限不足。
   - 处理文件写入失败、launchd 注册失败等情况。
   - 对 ad-hoc 签名或未签名应用给出明确诊断信息。

7. **测试覆盖**  
   - 测试首次启用、重复启用、禁用、恢复。
   - 测试用户登录后自动启动。
   - 测试应用路径变化后的 LaunchAgent 更新。
   - 测试权限拒绝时的降级行为。

**章节来源**   
- [lib.rs:32-53](file://apps/desktop/src-tauri/src/lib.rs#L32-L53)
- [0004-menubar-lifecycle.md:1-20](file://docs/adr/0004-menubar-lifecycle.md#L1-L20)