# oh-my-tools

[English](README.md) | 简体中文

[![CI](https://github.com/bingooyong/oh-my-tools-oss/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/bingooyong/oh-my-tools-oss/actions/workflows/ci.yml)
[![Mac DevPilot CI](https://github.com/bingooyong/oh-my-tools-oss/actions/workflows/mac-devpilot.yml/badge.svg?branch=main)](https://github.com/bingooyong/oh-my-tools-oss/actions/workflows/mac-devpilot.yml)
[![Latest Tag](https://img.shields.io/github/v/tag/bingooyong/oh-my-tools-oss?label=tag&color=2563eb)](https://github.com/bingooyong/oh-my-tools-oss/tags)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B%20(arm64%20%7C%20x86__64)-0f172a?logo=apple)](#mac-devpilotswiftui)
[![Swift 6](https://img.shields.io/badge/Swift-6-f05138?logo=swift&logoColor=white)](#mac-devpilotswiftui)
[![Vue 3 + Tauri](https://img.shields.io/badge/Vue%203%20%2B%20Tauri-v2-24c8db?logo=tauri&logoColor=white)](#tooldocktauri)
[![License: GPL-3.0](https://img.shields.io/github/license/bingooyong/oh-my-tools-oss?color=16a34a)](LICENSE)
[![GitHub Stars](https://img.shields.io/github/stars/bingooyong/oh-my-tools-oss?style=social)](https://github.com/bingooyong/oh-my-tools-oss/stargazers)

`oh-my-tools` 收录浏览器工具箱和两个独立的 macOS 菜单栏应用。以下命令均从仓库根目录执行。

## Web 工具箱

在浏览器里完成 JSON 格式化与转换、Base64 编解码、UUID 生成等日常操作。双因素验证码管理（`/2fa`）与 CPA ↔ sub2api 账号格式转换（`/cpa-sub2api-converter`）仅在浏览器本地处理。

需要 **Node.js 22** 与 **pnpm 12.30.1**（与 `apps/web/package.json` 及 CI 工具链一致）。

```sh
pnpm install
pnpm dev
```

打开 Vite 在终端打印的地址。使用 `pnpm web:build` 生成 `apps/web/dist/`。

[新增 Web 工具](docs/04-development/create-a-tool.md) · [IT-Tools 上游 README](apps/web/README.md)

## ToolDock（Tauri）

将同一套 Web 工具打包进轻量级 macOS 菜单栏应用。点击菜单栏图标或按 `⌘⇧T` 打开窗口，窗口内按 `⌘K` 呼出命令面板，可输入 `pwd`、`uuid` 或 `ts`。在 `/workflows` 页面可自定义快捷操作。

需要上述 Node.js 与 pnpm 环境，以及 **Rust stable** 和 **Xcode 命令行工具**。

```sh
pnpm install
pnpm tauri:dev
```

Tauri 会自动启动 `http://localhost:5174` 上的 Vite 开发服务。发布工作流使用 `v*` 标签构建通用 macOS 安装包。

[ToolDock macOS 打包指南](docs/05-release/macos-universal.md) · [ToolDock 发布工作流](.github/workflows/release.yml)

## Mac DevPilot（SwiftUI）

独立的 macOS 原生菜单栏应用（当前源码版本 `0.1.9`），用于管理 Colima 环境、本机开发服务与 TCP 监听端口，并集成以下桌面效率能力：

- **剪贴板资料库**：默认本机记录新复制的文本与图片（普通记录默认保留 30 天），支持暂停采集、容量与保留策略、本地 OCR、加密备份、可选定时/休眠锁屏自动清空系统剪贴板，以及按需链接追踪参数净化。
- **快捷命令工作台（`⇧⌘Space`）**：Spotlight/Alfred 风格浮窗，支持授权目录文件搜索（`/find`）、零网络内置微工具（`b64`、`url`、`pwd`、`json`、`ts`、`uuid`、`hash`、`jwt`、`=`、`cleanurl`）、三层翻译（`tr`、`yd`）、确定性工作流（`/wf`）与 OpenAI 兼容网关（`@bot`）。
- **窗口管理**：Loop 风格快速呼出选择器（`⌃⌥Space`）与半透明实时预览浮层、`/win` 内联命令（`/win left 1/2`、`/win right 2/3`、`/win center 80%`、`/win next`、`/win undo`）、Magnet 全局快捷键及 **极简循环预设（仅 7 键，`1/2 → 1/4 → 3/4`）**。
- **防休眠（Keep Awake）**：菜单栏定时胶囊（`15分钟`–`8小时`、`∞`、`直到…`），基于公开 IOKit 断言，支持允许显示器休眠与事件驱动低电量自动停止。
- **本机大模型与剪贴板 AI 智能整理**：通过本机回环（`127.0.0.1`，禁用代理，0 TCC）接入 `llama-server` 或 Ollama 提供离线 `@bot` 推理，并在剪贴板历史中结合 L0 敏感信息分流与 L1 批量整理，敏感内容不送入模型推理。
- **统一快捷键总览、智能休息与桌面桌宠**：支持搜索与冲突提示的快捷键汇总、全屏护眼休息提醒（`⌘⇧P`）、可选桌面桌宠与开源宠物市场，以及按需启动的随包 ToolDock（`http://127.0.0.1:17653/`）。

从源码构建需要 **macOS 14 或更新版本**、**支持 Swift 6 的 Xcode** 以及 **Python 3**。

```sh
apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local
```

本地运行详情见应用 README；下载 DMG 后请按安装指南操作。原生应用发布工作流使用 `mac-devpilot-vX.Y.Z` 标签。

[安装指南](apps/mac-devpilot/docs/INSTALL.md) · [发布流程](apps/mac-devpilot/docs/RELEASE.md) · [Mac DevPilot 发布工作流](.github/workflows/mac-devpilot-release.yml)

[功能与架构介绍](apps/mac-devpilot/docs/DEV-PILOT-OVERVIEW.zh-CN.md) · [应用 README](apps/mac-devpilot/README.md) · [Mac DevPilot 文档索引](docs/mac-devpilot/README.md)

## 发布与验证

Mac DevPilot 源码当前版本为 `0.1.9`。本仓库的 `mac-devpilot-v0.1.0` 至 `mac-devpilot-v0.1.8` 以及 ToolDock 的 `v0.1.0`、`v0.1.1` 标签目前尚未附带已发布的 GitHub Release 安装包：[GitHub Releases](https://github.com/bingooyong/oh-my-tools-oss/releases)。

- **Web 与 ToolDock**：CI 运行 Web 单元测试、插件 SDK 测试与桌面 Rust 库测试（本地可执行 `pnpm test:all`）。[CI 工作流](.github/workflows/ci.yml)
- **Mac DevPilot**：独立 CI 运行 Core 测试、双架构（`arm64` + `x86_64`）构建与包校验。[Mac DevPilot CI 工作流](.github/workflows/mac-devpilot.yml)

V2 产品规划、需求与路线图单独存档，实际交付范围以各应用发布说明和验证记录为准：[V2 规划文档包](docs/Oh-My-Tools-V2.0-Documentation/README.md)。

## 许可与鸣谢

本仓库采用 **GNU GPL v3.0** 协议。`apps/web/` 源自 Corentin Thomasset 的 [IT-Tools](https://github.com/CorentinTh/it-tools)（上游基线提交 `d505845f918e946ec300af7b36efc107e2f66e9e`）。再分发时请保留上游署名与许可。

[LICENSE](LICENSE) · [NOTICE](NOTICE) · [上游源码](https://github.com/CorentinTh/it-tools) · [上游版本记录](docs/upstream-it-tools.md)
