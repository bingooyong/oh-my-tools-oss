# oh-my-tools

oh-my-tools 收录浏览器工具箱和两个独立的 macOS 菜单栏应用。以下命令都从仓库根目录执行。

## Web 工具箱

在浏览器里做 JSON 格式化与转换、Base64 编解码、UUID 生成等日常操作。双因素验证码管理（`/2fa`）和 CPA ↔ sub2api 账号格式转换（`/cpa-sub2api-converter`）在浏览器本地处理。

使用 Node.js 22 和 pnpm 9（至少 9.11），与 CI 的工具链一致。

```sh
pnpm install
pnpm dev
```

打开 Vite 在终端打印的地址。用 `pnpm web:build` 生成 `apps/web/dist/`。

[新增 Web 工具](docs/04-development/create-a-tool.md) · [IT-Tools 上游 README](apps/web/README.md)

## ToolDock（Tauri）

把同一套 Web 工具放进 macOS 菜单栏应用。点击菜单栏图标或按 `⌘⇧T` 打开窗口，窗口内按 `⌘K` 呼出命令面板，可输入 `pwd`、`uuid` 或 `ts`。在 `/workflows` 页面可调整这些快捷操作。

准备上面的 Node.js 和 pnpm，再安装 Rust stable 与 Xcode 命令行工具。

```sh
pnpm install
pnpm tauri:dev
```

Tauri 会自行启动 `http://localhost:5174` 上的 Vite 服务。发布工作流使用 `v*` 标签构建通用 macOS 安装包。

[ToolDock macOS 打包指南](docs/05-release/macos-universal.md) · [ToolDock 发布工作流](.github/workflows/release.yml)

## Mac DevPilot（SwiftUI）

独立的 macOS 原生菜单栏应用，用来管理 Colima 环境和本机开发服务，查看 TCP 监听端口。源码还包含剪贴板历史、命令工作台、桌宠与智能休息。

从源码运行需要 macOS 14 或更新版本、支持 Swift 6 的 Xcode 和 Python 3。

```sh
apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local
```

本地应用的启动步骤见应用 README。下载 DMG 后按安装指南操作。原生应用的发布工作流使用 `mac-devpilot-vX.Y.Z` 标签。

[安装指南](apps/mac-devpilot/docs/INSTALL.md) · [发布流程](apps/mac-devpilot/docs/RELEASE.md) · [Mac DevPilot 发布工作流](.github/workflows/mac-devpilot-release.yml)

[功能与架构介绍](apps/mac-devpilot/docs/DEV-PILOT-OVERVIEW.zh-CN.md) · [应用 README](apps/mac-devpilot/README.md) · [Mac DevPilot 文档索引](docs/mac-devpilot/README.md)

## 发布与验证

在 GitHub Releases 上按上述标签查找已发布的桌面安装包。[GitHub Releases](https://github.com/bingooyong/oh-my-tools/releases)

- Web 与 ToolDock 在 CI 中运行 Web 单元测试、插件 SDK 测试及桌面 Rust 库测试。本地对应命令是 `pnpm test:all`。[CI 工作流](.github/workflows/ci.yml)
- Mac DevPilot 有独立 CI，运行 Core 测试、双架构构建与应用包校验。[Mac DevPilot CI 工作流](.github/workflows/mac-devpilot.yml)

V2 产品规划、需求与路线图单独存档。实际交付范围以各应用的发布说明和对应验证记录为准。[V2 规划文档包](docs/Oh-My-Tools-V2.0-Documentation/README.md)

## 许可与鸣谢

本仓库采用 GNU GPL v3.0。`apps/web/` 源自 Corentin Thomasset 的 IT-Tools，上游基线提交为 `d505845f918e946ec300af7b36efc107e2f66e9e`。再分发时请保留上游署名和许可。

[LICENSE](LICENSE) · [NOTICE](NOTICE) · [上游源码](https://github.com/CorentinTh/it-tools) · [上游版本记录](docs/upstream-it-tools.md)
