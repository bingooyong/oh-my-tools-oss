# Google Stitch --- Oh My Tools V2.0 UI 设计总提示词

你是一名资深 macOS 原生产品设计师和开发者工具 UX 专家。请为 Oh My Tools
设计一套完整的 macOS AI Developer Workbench 高保真界面。

## 产品背景

Oh My Tools 是原生 macOS 菜单栏工具，已有
Colima、dsh/tmux、本地端口管理、Smart Break。下一阶段增加： 1. AI Agent
Center 2. Git Worktree Manager 3. Project Workspace 4. Docker/Container
Manager 5. Environment Doctor 6. GitLab Integration 7. Log Center 8.
TLS/PKI Inspector 9. CLI/MCP Integration

## 设计原则

-   macOS 原生质感，专业、简洁、高信息密度。
-   延续现有紧凑菜单栏视觉。
-   主窗口负责复杂工作流，Popover 负责快速状态。
-   深色/浅色主题均完整设计。
-   状态文字与图标并用。
-   不使用大面积荧光色、过度渐变和夸张玻璃拟态。
-   使用可理解的示例数据，并标记 Demo。
-   组件应能映射到 SwiftUI 原生组件。

## 必须设计的页面

1.  Overview
    Dashboard：系统健康、服务、Agent、Worktree、容器、端口冲突、最近事件。
2.  Agent Center：Provider 卡片、Session 列表、状态筛选、Session
    Inspector。
3.  Worktree Manager：Repository 分组、Worktree 状态、Diff
    Preview、创建和安全删除。
4.  Project
    Workspace：项目列表、Profile、服务依赖图、启动进度和健康检查。
5.  Container
    Manager：Host、Containers、Images、Volumes、Networks、Logs。
6.  Environment Doctor：诊断结果、Finding 详情、修复建议和报告导出。
7.  GitLab：项目收藏、MR Inbox、Pipeline、失败 Job。
8.  Log Center：来源列表、实时日志、级别过滤、搜索和上下文。
9.  TLS/PKI Inspector：目标输入、证书链、SAN、有效期、TLS 协商信息。
10. Settings：模块开关、配置、凭证连接状态、隐私与权限。
11. Menu Bar Popover：紧凑状态面板，含服务、Agent、端口告警、Smart
    Break。

## 关键交互

-   Agent Unknown 必须明确显示，不得虚构运行阶段。
-   Worktree 删除显示 dirty/untracked/unmerged 风险。
-   Container 删除和 Volume 删除区分危险等级。
-   GitLab 首期只读。
-   Doctor 首期不自动修复。
-   TLS 只诊断用户输入目标。
-   MCP 页面明确展示"只读工具已启用"。

## 交付

输出所有页面高保真设计、导航关系、Loading/Empty/Error/Unknown/Stale/Success
状态、组件库、Design Tokens、DESIGN.md，以及供 SwiftUI
实现的布局和组件说明。

不要只生成一张 Dashboard，必须覆盖全部页面并保持统一设计系统。
