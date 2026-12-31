# 仓库交付文档重构验收

2026 年 12 月 15 日在主工作树完成。根 README 提供 Web、Tauri ToolDock 和 SwiftUI Mac DevPilot 入口。根 AGENTS 保留原规则并补充包级路由。新增 Mac DevPilot 的 AGENTS，覆盖 Swift、Xcode、Runner、安全隔离和原生验收。Web、Tauri 与 Plugin SDK 沿用根 AGENTS 指向的现有 Trellis 规范。Core、PetKit 和原生夹具使用同一份 Mac DevPilot 指引。

DevPilot 应用 README、文档索引、安装、发布、产品概览、历史验收及测试指南按用途互相链接。发布说明涵盖三种签名配置、准确标签打包、安装摘要和运行路径核验。历史记录保留各自的日期、版本和覆盖范围。

## 检查结果

- Orca 两位实施 worker 分别负责根 README 和代理指引。一位独立 worker 交叉检查十份文档与脚本、发布工作流及历史证据。复核指出的 Swift Build、Playwright 浏览器、Rust 构建目标、V2.1 夹具依赖和历史发布状态已修正。
- 使用 Markdown 解析器检查 10 份交付文档，核对 167 处内部链接及其标题锚点和 Git 跟踪情况。根 Trellis 管理块与 HEAD 逐字节一致，原有隐私与数据兼容约束保留。
- 核对构建、打包和视觉脚本的 `--help`。Swift Build 的 `--show-bin-path` 对 Core 和 PetKit 均返回夹具使用的 `.build/out/Products/Debug`。
- `python3 -m unittest apps/mac-devpilot/scripts/test_package_release_signing.py -v` 通过 39 项。Trellis 上下文校验及 `git diff --check` 通过。

复跑 V2.1 视觉对照需要包含匹配脚本、Swift 夹具和清单的源码快照及外部设计包。本次是文档验收，应用构建、安装、实机 GUI 及远端发布结果沿用有出处的历史记录。
