# ToolDock：macOS 本地开发者工具箱技术路线与 AI Vibe Coding 提示词

## 1. 项目定位

ToolDock 是一款常驻 macOS 菜单栏的本地开发者工具箱，用来解决以下问题：

- UUID、Base64、JSON 格式化等工具分散在不同网站。
- 经常忘记工具网站、书签位置或本地端口。
- 为使用一个简单工具而打开浏览器、搜索网站的操作成本过高。
- 新增工具需要修改大量菜单、路由和界面代码。
- 在线工具可能上传或泄露剪贴板、Token、配置文件等敏感信息。

产品需要具备以下核心能力：

1. 常驻 macOS 菜单栏。
2. 支持全局快捷键快速呼出。
3. 支持桌面窗口和浏览器两种访问方式。
4. 本地服务端口自动分配，不要求用户记忆端口。
5. 所有普通文本转换默认在本地完成。
6. 支持插件化扩展。
7. 支持打包为 DMG 并通过 GitHub Releases 发布。
8. 每个迭代阶段都必须产生可以实际使用的版本。
9. 全程采用 AI Vibe Coding，但必须保留架构文档、测试和验收标准。

---

## 2. 开源项目调研结论

### 2.1 PasteMemo-app

参考项目：

`https://github.com/lifedever/PasteMemo-app`

PasteMemo 适合作为以下方面的产品参考：

- 菜单栏常驻。
- 全局快捷键唤起。
- 快速面板。
- 键盘优先交互。
- macOS 权限处理。
- DMG 发布体验。
- 剪贴板内容识别。

但是，不建议直接在 PasteMemo 代码上二次开发。

PasteMemo 当前是 Swift 6 原生 macOS 项目，最低平台配置为 macOS
14，主要代码位于 Swift Package 的 `Sources`
中。它非常适合原生剪贴板应用，但与“HTML 工具生态、Web
插件、运行时加载工具”的技术方向差异较大。

另外，PasteMemo 使用 GPL-3.0 许可证。

结论：

> PasteMemo 只参考产品形态和 macOS 交互，不作为 ToolDock 的代码底座。

---

### 2.2 IT-Tools

参考项目：

`https://github.com/CorentinTh/it-tools`

IT-Tools 与本项目的业务目标高度一致：

- 已经包含大量开发者工具。
- 使用 Vue 和 TypeScript。
- 工具代码按目录组织。
- 已提供创建新工具的脚手架命令。
- 支持 Vitest、Playwright、ESLint。
- 前端可以直接构建成静态资源。

IT-Tools 官方提供 `pnpm run script:create:tool my-tool-name`
创建工具模板，代码主要使用 Vue 和 TypeScript。

IT-Tools 使用 GPL-3.0 许可证。直接复制、修改或打包其代码发布时，ToolDock
也应继续采用 GPL-3.0。

结论：

> 推荐 Fork IT-Tools，以其工具集合和 Vue 前端作为第一阶段基础，再增加
> Tauri 桌面壳、菜单栏、快捷键、本地服务和插件系统。

因为本项目明确计划在 GitHub 开源，所以 GPL-3.0
可以接受，并能显著缩短基础工具的建设路径。

如未来存在闭源商业化要求，则不应直接复制 IT-Tools
代码，需要重新实现工具逻辑并采用 Apache-2.0 或 MIT 许可证。

---

### 2.3 DevToys

DevToys 也是高度相似的开源开发者工具箱，并且使用 MIT
许可证。它已经具备扩展机制和跨平台能力。

但 DevToys 的扩展主要采用：

- C#。
- .NET 8。
- MEF 动态扩展机制。
- NuGet 扩展包。
- Blazor Hybrid UI。

DevToys 扩展本质上是 .NET Class Library，并通过 MEF 和 Reflection 加载。

虽然 DevToys 在 macOS 上通过 WebKit 渲染 UI，但其插件开发更偏
C#/.NET，而不是普通 HTML、TypeScript 插件。

结论：

> DevToys
> 适合参考插件管理、工具分类和智能识别设计，但不作为本项目代码底座。

---

## 3. 最终技术选型

### 3.1 推荐技术栈

| 层级 | 技术选型 | 主要职责 |
|----|----|----|
| 桌面容器 | Tauri 2.x | 窗口、菜单栏、快捷键、开机启动、系统能力、打包 |
| 前端框架 | Vue 3 + TypeScript | 工具界面、搜索、路由、插件容器 |
| 构建工具 | Vite | 开发服务器、静态资源构建 |
| 包管理 | pnpm workspace | Monorepo、依赖管理 |
| UI 样式 | 保留 IT-Tools 现有组件体系和 UnoCSS | 减少重构，保持工具页面一致 |
| 状态管理 | Pinia | 收藏、最近使用、设置、插件状态 |
| Rust 后端 | Tauri Commands + Rust Service | 系统能力、本地服务、插件安装、文件操作 |
| 本地服务 | Rust Axum 或受控本地 HTTP 服务 | 浏览器访问、插件静态资源 |
| 配置存储 | Tauri Store | 用户设置、收藏、最近使用 |
| 数据存储 | SQLite，按需引入 | 历史记录、插件索引、复杂数据 |
| 前端单测 | Vitest | 工具逻辑和组件测试 |
| 端到端测试 | Playwright | Web 模式和核心流程测试 |
| Rust 测试 | Cargo Test | 插件解析、本地服务、权限模型 |
| CI/CD | GitHub Actions | 测试、构建、签名、发布 |
| 更新 | Tauri Updater + GitHub Releases | 检查和安装新版本 |

Tauri 支持使用现有 Web 前端框架，并提供 macOS、Windows、Linux
等平台构建能力。

Tauri 原生提供菜单栏、全局快捷键、开机启动等能力，适合实现常驻工具箱。

---

### 3.2 为什么不首选 Electron

Electron 的主要优势是：

- Node.js 生态成熟。
- 动态加载 JavaScript 插件更直接。
- 打包和自动更新方案成熟。

但是本项目优先考虑：

- macOS 常驻运行时的内存占用。
- 安装包体积。
- 使用系统 WebView。
- 系统权限边界。
- 工具逻辑主要是纯前端计算，不依赖完整 Node.js 环境。

因此推荐使用 Tauri。

当未来出现大量依赖 Node.js 原生模块、必须运行 npm 工具链或需要完整 Node
插件生态时，可以通过 Tauri Sidecar 打包独立 Node.js
服务，而不是一开始就把整个应用迁移到 Electron。Tauri 官方支持将 Node.js
程序打包为自包含 Sidecar，并通过本地 HTTP、标准输入输出或本地 Socket
通信。

---

## 4. 总体架构

    flowchart TB
        User[用户]

        subgraph Entry[访问入口]
            Tray[macOS 菜单栏]
            Hotkey[全局快捷键]
            MainWindow[桌面主窗口]
            QuickPanel[快速工具面板]
            Browser[系统浏览器]
        end

        subgraph Shell[Tauri 桌面壳]
            WindowManager[窗口管理]
            TrayManager[菜单栏管理]
            ShortcutManager[快捷键管理]
            AutoStart[开机启动]
            UpdateManager[自动更新]
            LocalServer[本地 HTTP 服务]
            PluginInstaller[插件安装器]
            PermissionManager[权限管理]
        end

        subgraph Frontend[Vue 应用宿主]
            CommandPalette[命令面板]
            ToolSearch[工具搜索]
            ToolRegistry[工具注册中心]
            GenericRenderer[通用工具渲染器]
            PluginHost[插件运行容器]
            Settings[设置中心]
        end

        subgraph Runtime[工具运行层]
            BuiltinTools[内置工具]
            WorkerPlugins[Worker 逻辑插件]
            IframePlugins[Sandbox Iframe 插件]
            NativePlugins[可信原生插件]
        end

        subgraph Storage[本地数据]
            AppStore[设置与收藏]
            PluginDirectory[插件目录]
            SQLite[可选 SQLite]
        end

        User --> Tray
        User --> Hotkey
        User --> Browser

        Tray --> Shell
        Hotkey --> Shell
        Shell --> MainWindow
        Shell --> QuickPanel
        Browser --> LocalServer

        Shell --> Frontend
        LocalServer --> Frontend

        Frontend --> ToolRegistry
        ToolRegistry --> BuiltinTools
        ToolRegistry --> WorkerPlugins
        ToolRegistry --> IframePlugins
        ToolRegistry --> NativePlugins

        PluginInstaller --> PluginDirectory
        PermissionManager --> PluginHost

        Frontend --> AppStore
        Frontend --> SQLite

---

## 5. 产品入口设计

### 5.1 菜单栏

应用启动后默认常驻菜单栏，不要求主窗口一直显示。

菜单栏菜单建议包含：

    打开 ToolDock
    快速工具
    ----------------
    UUID 生成
    Base64 编解码
    JSON 格式化
    时间戳转换
    URL 编解码
    ----------------
    在浏览器中打开
    复制本地访问地址
    显示当前端口
    ----------------
    插件管理
    设置
    检查更新
    退出

菜单栏左键行为：

- 主窗口隐藏时：显示快速面板。
- 快速面板显示时：隐藏快速面板。
- 按住 Option 点击：打开完整主窗口。

---

### 5.2 全局快捷键

默认快捷键建议：

    Command + Shift + T

快捷键功能：

- 唤起快速工具面板。
- 自动聚焦搜索框。
- 输入 `json`、`uuid`、`base64` 等关键词。
- 回车打开工具。
- Escape 隐藏窗口。

快捷键必须允许用户自定义，发生冲突时给出明确提示。

---

### 5.3 快速工具面板

快速工具面板不是完整主窗口，而是类似 Spotlight 的紧凑界面。

基本交互：

    Command + Shift + T
    输入 json
    回车
    自动读取剪贴板
    展示格式化结果
    Command + Enter 复制并关闭

快速面板应优先支持：

- 模糊搜索。
- 中文、英文关键词。
- 拼音搜索。
- 最近使用。
- 收藏工具。
- 剪贴板自动填充。
- 完全键盘操作。

---

## 6. 本地端口设计

### 6.1 不使用固定端口

不要要求用户记忆类似：

    http://localhost:9527

应用启动时应向操作系统申请随机空闲端口：

    127.0.0.1:0

系统分配端口后，例如：

    http://127.0.0.1:43821

菜单栏中动态显示：

    在浏览器中打开
    复制访问地址
    当前端口：43821

每次端口改变都不会影响用户，因为入口始终位于菜单栏。

---

### 6.2 桌面模式与浏览器模式

### 桌面模式

默认模式。

- Tauri WebView 加载应用内静态资源。
- 不依赖本地 HTTP 服务。
- 不开放端口。
- 安全性最高。
- 启动速度最快。

### 浏览器模式

用户点击“在浏览器中打开”时启动。

- 绑定 `127.0.0.1`。
- 自动分配端口。
- 自动调用系统浏览器打开。
- 浏览器关闭后可以继续保留服务，也可以在空闲一段时间后关闭。
- 菜单栏显示服务状态。

不要绑定：

    0.0.0.0

除非未来明确增加局域网共享功能。

---

### 6.3 为什么不默认使用 Tauri Localhost Plugin

Tauri 官方提供 Localhost 插件，可通过 localhost
加载应用资源，但官方文档明确提示这种模式会引入较大的安全风险，存在疑问时应优先使用默认自定义协议。

因此采用以下原则：

1. 桌面窗口默认使用 Tauri 自定义协议。
2. 本地 HTTP 服务仅用于浏览器访问和插件资源。
3. 本地服务只监听 `127.0.0.1`。
4. 不通过本地 HTTP API直接暴露任意文件系统、Shell 或 Tauri Command。
5. 涉及系统能力的请求必须经过桌面宿主和权限控制。

---

## 7. 插件架构设计

### 7.1 插件分级

ToolDock 插件分为三级。

### 一级：Worker 逻辑插件

这是默认和最推荐的插件类型。

适合：

- 编解码。
- 格式化。
- 文本转换。
- 哈希计算。
- UUID 生成。
- 数据校验。
- 正则测试。
- 时间转换。

特点：

- 插件逻辑运行在 Web Worker。
- 不直接访问 DOM。
- 不直接访问 Tauri API。
- 不直接访问文件系统。
- 默认禁止网络访问。
- UI 由 ToolDock 根据 Schema 自动生成。
- 安全性和一致性最好。

### 二级：Iframe UI 插件

适合：

- 复杂可视化工具。
- Markdown 编辑器。
- 图片处理。
- 图表工具。
- 自定义交互页面。

特点：

- 插件自带 HTML、CSS 和 JavaScript。
- 在 Sandbox Iframe 中运行。
- 通过 `postMessage` 与宿主通信。
- 权限必须显式申请。
- 默认不能访问原生 API。

### 三级：Native 原生插件

适合：

- 调用系统命令。
- 运行编译器。
- 调用本地数据库客户端。
- 处理大文件。
- 启动 Sidecar。
- 使用 Rust 原生库。

特点：

- 只能作为可信插件。
- 初期不支持第三方动态安装。
- 必须随主程序一起编译、签名和发布。
- 后期可以研究独立签名和进程隔离。

---

### 7.2 插件包格式

建议插件扩展名：

    .toolpack

本质为 ZIP 文件：

    com.example.base64.toolpack
    ├── manifest.json
    ├── README.md
    ├── LICENSE
    ├── dist
    │   ├── worker.js
    │   ├── index.html
    │   └── assets
    └── icons
        ├── icon.svg
        └── icon@2x.png

---

### 7.3 manifest.json 示例

    {
      "$schema": "https://tooldock.dev/schemas/plugin-manifest-v1.json",
      "schemaVersion": 1,
      "id": "com.example.base64",
      "name": {
        "zh-CN": "Base64 编解码",
        "en-US": "Base64 Encoder"
      },
      "description": {
        "zh-CN": "对文本或文件进行 Base64 编码和解码",
        "en-US": "Encode or decode text and files with Base64"
      },
      "version": "1.0.0",
      "author": "Example",
      "license": "MIT",
      "runtime": {
        "type": "worker",
        "entry": "dist/worker.js"
      },
      "ui": {
        "type": "schema-form",
        "inputSchema": "schemas/input.json",
        "outputSchema": "schemas/output.json"
      },
      "keywords": [
        "base64",
        "encode",
        "decode",
        "编码",
        "解码"
      ],
      "permissions": [
        "clipboard.read",
        "clipboard.write"
      ],
      "compatibility": {
        "minHostVersion": "0.1.0"
      },
      "integrity": {
        "algorithm": "sha256",
        "files": "integrity.json"
      }
    }

---

### 7.4 插件接口

Worker 插件统一导出：

    export interface ToolPlugin {
      metadata: ToolMetadata;

      execute(
        input: unknown,
        context: ToolExecutionContext
      ): Promise<ToolExecutionResult>;

      validate?(
        input: unknown
      ): Promise<ValidationResult>;

      dispose?(): Promise<void>;
    }

执行上下文：

    export interface ToolExecutionContext {
      locale: string;
      theme: "light" | "dark" | "system";
      abortSignal: AbortSignal;

      clipboard: {
        readText(): Promise<string>;
        writeText(value: string): Promise<void>;
      };

      logger: {
        debug(message: string, data?: unknown): void;
        info(message: string, data?: unknown): void;
        warn(message: string, data?: unknown): void;
        error(message: string, data?: unknown): void;
      };
    }

实际注入的能力必须受到插件权限控制。

---

### 7.5 插件权限

建议初期定义以下权限：

    clipboard.read
    clipboard.write
    file.open
    file.save
    file.read
    network.request
    notification.show
    storage.read
    storage.write
    sidecar.execute

规则：

- 插件未声明的权限不能调用。
- 安装插件时展示权限。
- 高风险权限单独标红。
- 权限可以在插件管理页面撤销。
- Worker 插件默认不允许网络访问。
- `sidecar.execute` 只允许内置可信插件。
- 插件不能直接获取任意 Tauri Command。

---

### 7.6 插件安装目录

macOS 建议目录：

    ~/Library/Application Support/ToolDock/plugins/

目录结构：

    plugins
    ├── installed
    │   └── com.example.base64
    │       └── 1.0.0
    ├── cache
    ├── staging
    └── registry.json

安装流程：

    sequenceDiagram
        participant User as 用户
        participant UI as 插件管理页面
        participant Installer as 插件安装器
        participant Validator as 校验器
        participant Registry as 插件注册中心
        participant Runtime as 插件运行时

        User->>UI: 选择 .toolpack
        UI->>Installer: 请求安装
        Installer->>Validator: 校验 ZIP、Manifest、哈希和版本
        Validator-->>Installer: 返回校验结果
        Installer->>UI: 展示权限申请
        User->>UI: 确认安装
        Installer->>Registry: 原子写入插件目录
        Registry->>Runtime: 注册插件
        Runtime-->>UI: 插件可用

必须防止：

- ZIP 路径穿越。
- 软链接逃逸。
- 超大压缩包。
- 重复插件 ID。
- Manifest Schema 不兼容。
- 插件覆盖系统目录。
- 未经允许执行二进制文件。

---

## 8. 工具注册机制

不要在路由、侧边栏、搜索页面分别维护工具列表。

所有工具统一注册到 Tool Registry：

    export interface ToolDefinition {
      id: string;
      name: LocalizedText;
      description: LocalizedText;
      keywords: string[];
      category: ToolCategory;
      icon: string;
      route: string;
      runtime: "builtin" | "worker" | "iframe" | "native";
      permissions: ToolPermission[];
      supportsQuickPanel: boolean;
      supportsClipboardInput: boolean;
      component?: () => Promise<unknown>;
    }

所有功能基于 Registry 生成：

- 左侧菜单。
- 首页工具卡片。
- 搜索结果。
- 命令面板。
- 最近使用。
- 收藏列表。
- 菜单栏快捷工具。
- 插件列表。
- 路由。

---

## 9. 首批工具范围

### 9.1 第一批基础工具

第一批版本只需要做到真正可用，不追求工具数量。

### 生成器

- UUID 生成。
- 随机字符串。
- 密码生成。
- 时间戳生成。
- Lorem Ipsum。

### 编解码

- Base64 编码和解码。
- URL 编码和解码。
- HTML 实体编码和解码。
- Unicode 转换。
- Hex 编解码。

### 格式化

- JSON 格式化、压缩和校验。
- XML 格式化。
- SQL 格式化。
- YAML 与 JSON 转换。

### 开发辅助

- JWT 内容解析。
- Hash 计算。
- 时间戳转换。
- 正则表达式测试。
- 文本 Diff。
- 大小写转换。
- 行排序和去重。

---

### 9.2 第一版必须优先完成的五个工具

    1. UUID 生成
    2. Base64 编解码
    3. JSON 格式化
    4. URL 编解码
    5. 时间戳转换

每个工具都必须具备：

- 自动读取剪贴板。
- 一键复制结果。
- 清空。
- 输入错误提示。
- 键盘快捷键。
- 暗色模式。
- 单元测试。
- 不依赖远程服务。

---

## 10. 项目目录结构

    tooldock/
    ├── apps/
    │   └── desktop/
    │       ├── src/
    │       │   ├── app/
    │       │   ├── components/
    │       │   ├── layouts/
    │       │   ├── pages/
    │       │   ├── quick-panel/
    │       │   ├── registry/
    │       │   ├── router/
    │       │   ├── services/
    │       │   └── stores/
    │       ├── src-tauri/
    │       │   ├── capabilities/
    │       │   ├── icons/
    │       │   ├── migrations/
    │       │   └── src/
    │       │       ├── commands/
    │       │       ├── local_server/
    │       │       ├── plugins/
    │       │       ├── security/
    │       │       ├── storage/
    │       │       ├── tray/
    │       │       └── lib.rs
    │       ├── package.json
    │       └── tauri.conf.json
    ├── packages/
    │   ├── plugin-sdk/
    │   ├── plugin-runtime/
    │   ├── tool-core/
    │   ├── tool-registry/
    │   ├── shared-types/
    │   └── ui/
    ├── plugins/
    │   ├── builtin/
    │   │   ├── uuid/
    │   │   ├── base64/
    │   │   ├── json/
    │   │   ├── url-codec/
    │   │   └── timestamp/
    │   └── examples/
    │       ├── worker-plugin/
    │       └── iframe-plugin/
    ├── scripts/
    │   ├── create-tool.ts
    │   ├── create-plugin.ts
    │   ├── pack-plugin.ts
    │   └── verify-plugin.ts
    ├── docs/
    │   ├── 00-product/
    │   ├── 01-architecture/
    │   ├── 02-plugin-spec/
    │   ├── 03-security/
    │   ├── 04-development/
    │   ├── 05-release/
    │   └── adr/
    ├── tests/
    ├── pnpm-workspace.yaml
    ├── LICENSE
    ├── README.md
    └── CONTRIBUTING.md

---

## 11. 分阶段迭代路线

不以日期划分阶段，而以“每个阶段都能投入使用”为原则。

### 阶段 0：代码底座与架构基线

目标：

- Fork IT-Tools。
- 保留必要的基础工具。
- 引入 pnpm workspace。
- 增加 Tauri 2 桌面应用。
- 建立架构文档和 ADR。
- 确保现有 Web 版本仍可以运行。

可使用结果：

- 浏览器中可以继续使用原有工具。
- Tauri 开发窗口可以加载同一个前端。

验收标准：

- `pnpm install` 成功。
- `pnpm dev` 成功。
- `pnpm tauri dev` 成功。
- `pnpm test` 成功。
- README 包含 macOS 开发环境说明。
- 不进行大规模 UI 重写。

---

### 阶段 1：macOS 菜单栏应用

目标：

- 菜单栏图标。
- 打开和隐藏窗口。
- 关闭窗口时不退出应用。
- 全局快捷键。
- 开机启动设置。
- 菜单栏快捷工具。
- 单实例运行。

可使用结果：

- 用户不需要打开浏览器。
- 用户可以通过菜单栏或快捷键使用工具。

验收标准：

- 点击菜单栏可以打开应用。
- `Command + Shift + T` 可以从任意应用唤起。
- Escape 可以隐藏快速面板。
- 关闭主窗口后菜单栏仍存在。
- 重复启动不会产生多个实例。

---

### 阶段 2：工具注册中心和首批工具

目标：

- 建立统一 Tool Registry。
- 实现搜索、收藏、最近使用。
- 实现五个首批工具。
- 支持剪贴板自动输入和结果复制。
- 工具逻辑与 UI 分离。

可使用结果：

- 已经可以作为个人日常开发工具使用。

验收标准：

- 新增工具不需要修改多处菜单和路由。
- 所有工具逻辑都有单元测试。
- 输入错误不会导致页面崩溃。
- 工具执行不调用外部网络。

---

### 阶段 3：插件 SDK 与 Worker 插件

目标：

- 定义插件 Manifest Schema。
- 定义 Tool Plugin TypeScript API。
- 实现 Worker 插件加载。
- 实现插件安装、启用、禁用、卸载。
- 提供插件脚手架。
- 将至少一个内置工具迁移为 Worker 插件。

可使用结果：

- 可以在不修改主应用核心代码的情况下创建新工具。

验收标准：

- `pnpm create:plugin my-plugin` 可以创建模板。
- `pnpm pack:plugin` 可以生成 `.toolpack`。
- 应用可以安装本地 `.toolpack`。
- 插件异常不会导致主窗口崩溃。
- 插件执行支持超时和取消。
- 插件不能直接访问原生 API。

---

### 阶段 4：本地浏览器模式

目标：

- 增加受控本地 HTTP 服务。
- 自动申请空闲端口。
- 菜单栏打开浏览器。
- 菜单栏复制地址。
- 显示服务状态。
- 浏览器模式与桌面模式共享工具逻辑。

可使用结果：

- 用户可以从浏览器标签页中使用 ToolDock。
- 用户不需要知道端口号。

验收标准：

- 只监听 `127.0.0.1`。
- 端口冲突时自动换端口。
- 菜单栏展示真实端口。
- 不向浏览器暴露任意系统能力。
- 本地服务停止后再次打开可以自动恢复。

---

### 阶段 5：Iframe 插件和权限系统

目标：

- 支持自定义 HTML 插件。
- 实现 Sandbox Iframe。
- 实现宿主与插件消息协议。
- 实现权限申请和权限撤销。
- 实现插件完整性校验。
- 增加插件运行日志。

可使用结果：

- 可以扩展复杂工具页面。
- 插件仍然处于受控边界中。

验收标准：

- 插件不能直接调用 Tauri API。
- 未授权时不能访问剪贴板或文件。
- 插件来源和权限在管理页面可见。
- 非法 Manifest 无法安装。
- ZIP 路径穿越测试必须通过。

---

### 阶段 6：打包、发布和自动更新

目标：

- 构建 DMG。
- 支持 Apple Silicon。
- 支持 Intel Mac，或构建 Universal Binary。
- GitHub Actions 自动测试和构建。
- GitHub Releases 发布。
- Tauri Updater 检查更新。
- macOS 代码签名和公证。

Tauri 可以直接构建 DMG；DMG 是 macOS 应用在 App Store
之外发布时常用的安装方式。

GitHub Actions 可以通过 Tauri Action 构建并上传安装包，同时为 Updater
生成 GitHub Release 更新数据。

公开分发时应配置 Developer ID Application 证书和 Apple
公证。没有可公证的 Apple Developer 凭据时，应用可能仍会显示未验证提示。

验收标准：

- 创建 Git Tag 后触发发布流水线。
- 测试失败时禁止发布。
- Release 包含 DMG、校验文件和更新描述。
- 已签名安装包可正常启动。
- 自动更新失败不影响当前版本使用。
- 支持手动检查更新。

---

## 12. GitHub 工作流

建议分支：

    main
    develop
    feature/*
    fix/*
    release/*

每个 AI 开发任务对应一个 Issue：

    Issue
      -> 创建 feature 分支
      -> AI 修改代码
      -> 执行测试
      -> 更新文档
      -> 生成变更说明
      -> 创建 Pull Request
      -> 人工 Review
      -> 合并

提交信息遵循 Conventional Commits：

    feat: add tray quick actions
    fix: prevent duplicate local servers
    refactor: move tool metadata into registry
    test: add json formatter edge cases
    docs: define worker plugin protocol
    chore: configure macOS release workflow

禁止 AI：

- 一次性重写整个项目。
- 未阅读现有实现就替换框架。
- 删除测试以使流水线通过。
- 使用 `any` 隐藏类型问题。
- 将系统权限全部开放给前端。
- 静默吞掉错误。
- 在没有 ADR 的情况下引入第二套架构。
- 为简单本地工具增加不必要的云端服务。

---

## 13. AI Vibe Coding 总提示词

以下提示词可以作为 Claude Code、Codex 或其他编码 Agent 的项目级提示词。

    # Role

    你是 ToolDock 项目的首席架构师、macOS 桌面应用工程师、Vue/TypeScript 工程师、Rust/Tauri 工程师和测试负责人。

    你的任务是持续建设一个常驻 macOS 菜单栏的本地开发者工具箱。

    项目采用 AI Vibe Coding，但不代表可以牺牲架构、测试、安全性和可维护性。

    # 项目目标

    ToolDock 用于集中提供 UUID 生成、Base64 编解码、JSON 格式化、URL 编解码、时间戳转换等开发工具。

    应用需要：

    1. 常驻 macOS 菜单栏。
    2. 支持全局快捷键快速呼出。
    3. 支持桌面窗口和可选浏览器模式。
    4. 本地端口自动分配，用户不需要记忆端口。
    5. 普通工具默认完全离线运行。
    6. 支持工具注册中心。
    7. 支持 Worker 插件和 Sandbox Iframe 插件。
    8. 支持 DMG 打包、GitHub Releases 和自动更新。
    9. 每个阶段完成后都必须产生一个可以实际使用的版本。

    # 基础技术栈

    - Tauri 2.x
    - Rust stable
    - Vue 3
    - TypeScript strict
    - Vite
    - pnpm workspace
    - Pinia
    - Vitest
    - Playwright
    - GitHub Actions

    项目可能基于 IT-Tools Fork 开发。不得在未分析现有代码前进行大规模重构。

    # 核心架构原则

    1. UI、工具逻辑和系统能力必须分离。
    2. 普通工具逻辑必须实现为纯函数或可测试服务。
    3. 所有工具通过统一 Tool Registry 注册。
    4. 菜单、路由、搜索、收藏和最近使用均从 Registry 生成。
    5. 前端不能直接拥有无限制文件系统、Shell 或进程执行权限。
    6. 本地 HTTP 服务只能监听 127.0.0.1。
    7. 不使用固定端口，必须自动申请空闲端口。
    8. 浏览器模式不得直接暴露高权限 Tauri Command。
    9. 第三方插件默认不能访问网络、文件和系统命令。
    10. 插件权限必须声明、确认、记录并可撤销。
    11. 所有异步任务必须支持错误处理；长任务需要支持取消。
    12. 所有新增能力必须补充文档和测试。

    # 工作方式

    收到任务后必须按以下顺序执行：

    1. 阅读 README、package.json、Cargo.toml、tauri.conf.json 和相关代码。
    2. 描述当前实现和任务影响范围。
    3. 给出本次修改方案。
    4. 只修改与当前任务直接相关的文件。
    5. 完成功能实现。
    6. 增加或更新测试。
    7. 执行类型检查、单元测试、Lint 和构建。
    8. 修复测试和构建问题。
    9. 更新 docs 中对应文档。
    10. 输出变更文件、验证命令、已知限制和后续建议。

    不得只输出示例代码或伪代码。必须直接修改项目并形成可运行结果。

    # 代码要求

    ## TypeScript

    - 启用 strict。
    - 禁止无理由使用 any。
    - 公共接口必须有明确类型。
    - 工具核心逻辑不得依赖 Vue Component。
    - 使用 Result 或明确的错误类型处理可预期错误。
    - 输入必须校验。
    - 复杂逻辑必须有单元测试。

    ## Vue

    - 使用 Composition API。
    - 页面只负责交互和状态组合。
    - 工具算法放在独立模块。
    - 不在多个页面重复实现复制、清空、错误提示等能力。
    - 公共行为抽取为 Composable 或共享组件。
    - 必须支持暗色模式和键盘操作。

    ## Rust

    - 禁止直接 unwrap 不可信输入。
    - Tauri Command 输入必须反序列化并校验。
    - 文件路径必须规范化并限制在允许目录。
    - 本地服务只绑定 Loopback。
    - 插件解压必须防止路径穿越。
    - 系统错误必须转换为可追踪的应用错误。
    - 重要服务增加 Cargo Test。

    # 安全要求

    - 不允许将剪贴板内容发送到远程服务器。
    - 不允许在日志中记录完整 Token、密码或隐私文本。
    - JWT 工具默认只解析，不声称验证签名。
    - 插件不得绕过权限层直接访问 Tauri。
    - Iframe 插件必须配置 Sandbox。
    - postMessage 必须验证消息类型、插件 ID 和会话 ID。
    - 本地 HTTP API 必须限制 Origin。
    - 不得监听 0.0.0.0。
    - 不得执行插件提供的任意 Shell 字符串。
    - 插件包必须限制文件数量、单文件大小和解压后总大小。

    # 文档要求

    持续维护：

    - docs/00-product/product-requirements.md
    - docs/01-architecture/overall-architecture.md
    - docs/01-architecture/runtime-flow.md
    - docs/02-plugin-spec/plugin-manifest.md
    - docs/02-plugin-spec/plugin-api.md
    - docs/03-security/security-model.md
    - docs/04-development/development-guide.md
    - docs/05-release/release-guide.md
    - docs/adr/

    架构图和流程图使用 Mermaid。

    # 每次任务输出格式

    ## 当前实现分析

    说明当前相关代码如何工作。

    ## 修改方案

    说明本次具体设计和为什么这样设计。

    ## 实际修改

    列出修改或新增的文件及其职责。

    ## 验证结果

    列出实际执行的命令和结果：

    - pnpm typecheck
    - pnpm lint
    - pnpm test
    - cargo test
    - pnpm build
    - pnpm tauri build 或对应可执行的检查

    不能执行的命令必须说明原因，不得伪造成功结果。

    ## 风险和限制

    列出仍存在的风险。

    ## 下一步

    只给出与当前阶段相关的下一项建议。

    # 完成标准

    只有满足以下条件才算任务完成：

    - 功能可以运行。
    - 核心路径有测试。
    - 类型检查通过。
    - 不破坏已有工具。
    - 错误状态可见。
    - 文档已更新。
    - 没有新增无边界系统权限。

---

## 14. 阶段 0 提示词：分析代码并建立 Tauri 底座

    请执行 ToolDock 阶段 0：代码底座和架构基线建设。

    ## 背景

    当前仓库可能是 IT-Tools Fork，主要为 Vue、TypeScript 和 Vite Web 项目。

    目标不是重写现有工具，而是在保持 Web 版本可运行的前提下，引入 Tauri 2 macOS 桌面壳。

    ## 任务

    1. 完整分析仓库目录、构建方式、路由、工具注册方式、测试体系和许可证。
    2. 在 docs 中生成：
       - 当前代码架构分析。
       - 目标总体架构。
       - Web 版本到桌面版本的迁移路线。
       - 技术选型 ADR。
    3. 将仓库调整为 pnpm workspace，但避免无意义移动大量文件。
    4. 初始化 Tauri 2。
    5. 让 Tauri 开发模式可以加载当前 Vue 前端。
    6. 保留原有 Web 开发和构建命令。
    7. 增加统一命令：
       - pnpm dev
       - pnpm web:build
       - pnpm desktop:dev
       - pnpm desktop:build
       - pnpm test
       - pnpm typecheck
    8. 增加 macOS 开发环境说明。
    9. 检查 GPL-3.0 的 LICENSE、NOTICE 和上游署名是否完整。

    ## 约束

    - 不重写 UI。
    - 不批量迁移现有工具。
    - 不引入 Electron。
    - 不删除原有测试。
    - 不修改工具业务行为。
    - Tauri 权限保持最小化。
    - 不实现插件系统，当前阶段只预留目录和接口。

    ## 验收标准

    - Web 模式正常运行。
    - Tauri 开发窗口正常运行。
    - 原有核心工具可在 Tauri 窗口中使用。
    - 类型检查和现有测试通过。
    - docs 中包含 Mermaid 总体架构图。
    - 输出实际执行过的验证命令和结果。

---

## 15. 阶段 1 提示词：菜单栏和快速唤起

    请执行 ToolDock 阶段 1：macOS 菜单栏和快速唤起能力。

    ## 目标

    将现有桌面应用改造成常驻 macOS 菜单栏的开发者工具箱。

    ## 功能要求

    1. 创建 macOS 菜单栏图标。
    2. 菜单包含：
       - 打开 ToolDock
       - 打开快速面板
       - 最近使用工具
       - 在浏览器中打开，当前阶段可以置灰
       - 设置
       - 检查更新，当前阶段可以置灰
       - 退出
    3. 点击主窗口关闭按钮时只隐藏窗口，不退出应用。
    4. 实现全局快捷键，默认 Command+Shift+T。
    5. 快捷键可以在设置中修改。
    6. 快捷键冲突时显示错误提示。
    7. 实现单实例运行。
    8. 实现可选开机启动。
    9. 创建紧凑的快速面板：
       - 自动聚焦搜索框。
       - Escape 隐藏。
       - 上下键切换。
       - Enter 打开工具。
    10. 所有菜单栏和快捷键逻辑封装在独立模块。

    ## 交互参考

    可以参考 PasteMemo 的菜单栏常驻、全局快捷键和快速面板体验，但不能复制其具体品牌、图标或不相关剪贴板业务代码。

    ## 安全要求

    - 不增加 Shell 执行权限。
    - 不开放任意文件系统访问。
    - 不允许前端动态执行系统命令。

    ## 测试

    - Rust 单测覆盖菜单命令映射。
    - TypeScript 单测覆盖快速面板搜索和键盘导航。
    - 增加手工验证清单。

    ## 文档

    更新：

    - docs/01-architecture/macos-shell.md
    - docs/04-development/macos-development.md
    - docs/adr/ADR-菜单栏应用生命周期.md

---

## 16. 阶段 2 提示词：工具注册中心和五个核心工具

    请执行 ToolDock 阶段 2：统一工具注册中心和首批五个工具。

    ## 目标

    解决工具菜单、路由、搜索、首页卡片分别维护的问题。

    ## 工具注册中心

    设计并实现 ToolDefinition 和 ToolRegistry。

    以下内容必须从 Registry 自动生成：

    - 工具路由。
    - 侧边栏。
    - 首页工具卡片。
    - 搜索结果。
    - 命令面板。
    - 菜单栏快捷工具候选。
    - 收藏列表。
    - 最近使用列表。

    ## 首批工具

    实现或整理：

    1. UUID 生成。
    2. Base64 编解码。
    3. JSON 格式化、压缩和校验。
    4. URL 编解码。
    5. 时间戳转换。

    ## 每个工具必须支持

    - 输入区和输出区。
    - 从剪贴板读取。
    - 复制结果。
    - 清空。
    - 输入错误提示。
    - 键盘快捷键。
    - 暗色模式。
    - 最近使用记录。
    - 收藏。
    - 纯本地执行。

    ## 架构要求

    - 工具算法是独立纯函数。
    - Vue 组件不能直接包含主要算法。
    - 工具错误使用统一错误结构。
    - 大输入不得阻塞界面；必要时使用 Worker。
    - 不记录用户输入原文到日志。
    - 默认不持久化工具输入内容。

    ## 测试要求

    覆盖：

    - 空输入。
    - Unicode。
    - 中文。
    - Emoji。
    - 非法 Base64。
    - 非法 JSON。
    - 超大时间戳。
    - URL 中的特殊字符。
    - UUID 批量生成。

    ## 文档

    更新：

    - docs/01-architecture/tool-registry.md
    - docs/04-development/create-a-tool.md
    - docs/adr/ADR-统一工具注册中心.md

---

## 17. 阶段 3 提示词：Worker 插件系统

    请执行 ToolDock 阶段 3：Worker 插件系统和插件 SDK。

    ## 目标

    允许开发者通过 TypeScript 创建新工具，并在不修改主应用核心代码的情况下安装。

    ## 必须实现

    1. packages/plugin-sdk。
    2. packages/plugin-runtime。
    3. plugin manifest JSON Schema。
    4. Worker 插件加载器。
    5. 插件安装、启用、禁用和卸载。
    6. 插件版本兼容检查。
    7. 插件执行超时。
    8. 插件取消执行。
    9. 插件错误隔离。
    10. 插件日志。
    11. 插件脚手架。
    12. 插件打包工具。
    13. 插件校验工具。
    14. 示例插件。

    ## 命令

    提供类似命令：

    - pnpm plugin:create my-tool
    - pnpm plugin:dev
    - pnpm plugin:pack
    - pnpm plugin:verify

    ## 插件包

    插件包扩展名为 .toolpack，本质为 ZIP。

    安装时必须校验：

    - manifest Schema。
    - 插件 ID。
    - SemVer。
    - Host 版本范围。
    - 文件哈希。
    - 文件数量。
    - 单文件大小。
    - 解压后总大小。
    - 路径穿越。
    - 重复安装。
    - 非法入口文件。

    ## Worker 边界

    Worker 插件默认：

    - 无 DOM。
    - 无 Tauri API。
    - 无 Node.js API。
    - 无文件系统。
    - 无网络权限。
    - 只能通过宿主注入的受控 API 工作。

    ## 验收插件

    将“Base64 编解码”或“UUID 生成”迁移为 Worker 插件，证明主应用无须硬编码该工具页面。

    ## 文档

    生成：

    - docs/02-plugin-spec/plugin-manifest.md
    - docs/02-plugin-spec/plugin-api.md
    - docs/02-plugin-spec/plugin-package.md
    - docs/03-security/plugin-security.md
    - docs/04-development/create-a-plugin.md

---

## 18. 阶段 4 提示词：随机端口浏览器模式

    请执行 ToolDock 阶段 4：本地浏览器访问模式。

    ## 目标

    用户可以通过菜单栏打开浏览器使用 ToolDock，但不需要知道或记住端口。

    ## 设计要求

    1. 桌面窗口继续使用 Tauri 默认协议，不改为默认 localhost 加载。
    2. 用户点击“在浏览器中打开”时启动本地 HTTP 服务。
    3. 只绑定 127.0.0.1。
    4. 使用端口 0 让系统自动分配端口。
    5. 启动后自动打开系统默认浏览器。
    6. 菜单栏动态显示：
       - 当前端口。
       - 打开浏览器。
       - 复制访问地址。
       - 停止本地服务。
    7. 端口被占用或服务异常时自动恢复。
    8. 应用退出时正确关闭服务。
    9. 浏览器模式与桌面模式复用相同前端和工具逻辑。
    10. 不通过 HTTP API 暴露 Shell、文件系统或任意 Tauri Command。

    ## 安全要求

    - 禁止监听 0.0.0.0。
    - 配置严格的安全响应头。
    - 限制 Origin。
    - 禁止目录遍历。
    - 静态文件只来自应用资源和已校验插件目录。
    - 浏览器模式不能绕过插件权限。
    - 请求和日志中不记录用户工具输入。
    - 对本地高权限接口使用独立会话令牌；没有高权限接口时不要增加多余 API。

    ## 测试

    覆盖：

    - 自动分配端口。
    - 服务重复启动。
    - 服务重复停止。
    - 并发打开浏览器。
    - 非法路径。
    - 路径穿越。
    - 非 Loopback 绑定检查。
    - 应用退出资源释放。

    ## 文档

    更新：

    - docs/01-architecture/local-server.md
    - docs/03-security/local-http-security.md
    - docs/adr/ADR-桌面协议与浏览器模式分离.md

---

## 19. 阶段 5 提示词：Sandbox Iframe 插件

    请执行 ToolDock 阶段 5：Sandbox Iframe UI 插件。

    ## 目标

    允许插件提供复杂 HTML 界面，同时保持宿主与插件之间的安全边界。

    ## 必须实现

    1. Iframe 插件 Runtime。
    2. Sandbox 属性。
    3. Host SDK。
    4. postMessage 消息协议。
    5. 插件会话 ID。
    6. 请求 ID 和响应 ID。
    7. 消息超时。
    8. 消息类型白名单。
    9. 权限确认页面。
    10. 权限撤销。
    11. 插件运行日志。
    12. 插件崩溃恢复。
    13. 示例 Markdown 预览插件。

    ## 消息要求

    每条消息至少包含：

    - protocolVersion
    - pluginId
    - sessionId
    - requestId
    - messageType
    - payload

    宿主必须验证：

    - 消息来源对应当前 Iframe。
    - pluginId 与加载插件一致。
    - sessionId 有效。
    - messageType 在白名单。
    - payload 通过 Schema 校验。
    - 插件已获得相应权限。

    ## 权限原则

    - 默认拒绝。
    - 最小权限。
    - 安装时可见。
    - 第一次调用时可以再次确认。
    - 用户可以撤销。
    - 高风险权限不允许“永久全部允许”。

    ## 禁止

    - Iframe 直接访问 Tauri API。
    - 插件直接调用系统 Shell。
    - 插件动态加载未声明的远程脚本。
    - 使用 eval 或 new Function。
    - 使用通配符接受任意 postMessage Origin。

    ## 文档

    更新：

    - docs/02-plugin-spec/iframe-plugin.md
    - docs/02-plugin-spec/host-message-protocol.md
    - docs/03-security/iframe-sandbox.md

---

## 20. 阶段 6 提示词：GitHub 发布和自动更新

    请执行 ToolDock 阶段 6：macOS 打包、GitHub Release 和自动更新。

    ## 目标

    实现可重复、可审计的 macOS 发布流程。

    ## 必须实现

    1. Tauri DMG 构建。
    2. Apple Silicon 构建。
    3. Intel 或 Universal 构建策略。
    4. 应用版本统一管理。
    5. Git Tag 发布。
    6. GitHub Actions。
    7. 单元测试和构建门禁。
    8. macOS 代码签名。
    9. Apple 公证。
    10. GitHub Release。
    11. SHA-256 校验文件。
    12. Tauri Updater。
    13. 更新失败回退。
    14. 手动检查更新。
    15. Release Notes 模板。

    ## 流水线顺序

    1. 检查版本。
    2. 安装依赖。
    3. TypeScript 类型检查。
    4. ESLint。
    5. Vitest。
    6. Cargo Test。
    7. Web 构建。
    8. Tauri 构建。
    9. 签名。
    10. 公证。
    11. 生成校验文件。
    12. 创建 GitHub Release。
    13. 上传 DMG 和更新文件。

    ## Secret

    文档中说明需要配置的 GitHub Secrets，但不得将真实证书或密码提交到仓库。

    ## 安全要求

    - GitHub Actions 固定第三方 Action 的版本或 Commit。
    - Release 产物必须具有校验文件。
    - 自动更新必须验证签名。
    - 更新失败不能损坏现有安装。
    - 测试失败不得发布。
    - Fork PR 不得获得发布 Secret。

    ## 文档

    生成：

    - docs/05-release/release-guide.md
    - docs/05-release/code-signing.md
    - docs/05-release/notarization.md
    - docs/05-release/auto-update.md
    - docs/05-release/rollback.md

---

## 21. 新增单个工具的通用提示词

    请为 ToolDock 新增工具：{{工具名称}}。

    ## 工具需求

    {{描述工具输入、输出、转换规则和使用场景}}

    ## 开始前

    1. 阅读 Tool Registry。
    2. 阅读现有相似工具。
    3. 阅读 create-a-tool.md。
    4. 确认工具应属于：
       - 内置工具
       - Worker 插件
       - Iframe 插件
    5. 优先选择 Worker 插件；只有需要复杂 DOM 时才使用 Iframe。

    ## 实现要求

    - 创建工具元数据。
    - 添加中英文名称、描述和关键词。
    - 核心逻辑独立于 Vue。
    - 提供明确输入校验。
    - 提供复制、清空和剪贴板输入。
    - 支持暗色模式。
    - 支持键盘操作。
    - 不发送网络请求。
    - 不持久化用户输入。
    - 不记录敏感内容。
    - 大输入需要避免阻塞 UI。

    ## 测试要求

    至少覆盖：

    - 正常输入。
    - 空输入。
    - 非法输入。
    - Unicode。
    - 中文。
    - Emoji。
    - 边界长度。
    - 大输入。
    - 多次连续执行。
    - 取消执行。

    ## 完成后

    - 执行类型检查。
    - 执行单元测试。
    - 执行 Lint。
    - 更新工具文档。
    - 输出修改文件和验证结果。

---

## 22. AI 修复 Bug 的通用提示词

    请修复以下 ToolDock 问题：

    {{问题描述}}

    ## 要求

    1. 先复现问题，不要直接猜测原因。
    2. 找到最小根因。
    3. 说明问题发生链路。
    4. 增加能够稳定复现问题的失败测试。
    5. 修复代码。
    6. 确认新增测试通过。
    7. 确认原有测试没有回归。
    8. 不通过扩大权限、删除校验或吞掉异常解决问题。
    9. 不进行与该问题无关的大规模重构。
    10. 更新相关文档或变更日志。

    ## 输出

    - 根因。
    - 影响范围。
    - 修复方案。
    - 修改文件。
    - 测试结果。
    - 是否存在兼容性影响。

---

## 23. 第一阶段不做的功能

为了保证每个阶段快速形成可用成果，以下功能不应进入最初版本：

- 用户账号。
- 云端同步。
- 在线插件市场。
- 远程工具执行。
- 多设备同步。
- 团队共享。
- 插件在线支付。
- 自动执行任意 Shell。
- 局域网公开访问。
- 浏览器扩展。
- 完整 IDE。
- AI 聊天功能。
- 插件原生二进制动态加载。

这些功能不是永远不做，而是不应该阻塞本地工具箱、菜单栏和插件 SDK
的落地。

---

## 24. 最终决策摘要

### 代码底座

    IT-Tools Fork

保留 GPL-3.0，继承其 Vue、TypeScript、工具目录和工具脚手架。

### 产品参考

    PasteMemo-app

只参考菜单栏、快捷键、快速面板和 macOS 交互。

### 桌面容器

    Tauri 2.x

负责菜单栏、窗口、快捷键、开机启动、本地服务、打包和更新。

### 默认运行方式

    Tauri 桌面窗口 + 菜单栏

不默认开放本地端口。

### 浏览器运行方式

    按需启动 127.0.0.1 随机端口

用户从菜单栏打开，不记忆端口。

### 插件策略

    Worker 插件为主
    Sandbox Iframe 插件为辅
    Native 插件仅限可信内置插件

### 发布方式

    GitHub Actions
    GitHub Releases
    DMG
    代码签名
    Apple 公证
    Tauri Updater

### 第一可用版本

    菜单栏
    全局快捷键
    UUID
    Base64
    JSON
    URL 编解码
    时间戳转换
    搜索
    收藏
    最近使用

该版本完成后，即使插件系统和浏览器模式尚未完成，也已经可以作为日常开发工具持续使用。
