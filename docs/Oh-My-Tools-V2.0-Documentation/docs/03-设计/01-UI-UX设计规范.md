# Oh My Tools V2.0 UI/UX 设计规范

## 1. 设计目标

延续现有菜单栏轻量、紧凑、信息密度高的设计，同时把复杂管理放在主窗口。视觉风格专业、简洁，不做过度科幻装饰。

## 2. 设计语言

-   深色/浅色主题，默认跟随系统。
-   深蓝黑/中性灰层级背景。
-   靛蓝/蓝紫作为强调色。
-   成功、警告、错误使用低饱和状态色。
-   字体优先 SF Pro / SF Mono。
-   圆角、阴影克制。
-   状态同时使用文字和图标，不只依赖颜色。

## 3. 主窗口信息架构

Sidebar：
Overview、Agents、Workspaces、Projects、Containers、Monitor、Doctor、GitLab、Developer
Tools、Integrations、Settings。

Content： 页面标题、关键状态、搜索筛选、主列表/详情分栏、必要时右侧
Inspector。

## 4. 页面要求

### Overview

System Health、Running Services、Active Agents、Worktrees、Container
Summary、Port Conflicts、Recent Events、Quick Actions。

### Agents

Provider 卡片、Session 列表、状态筛选、Session Inspector、Open Terminal
/ Stop / Refresh。

### Workspaces

Repository 分组、Worktree 状态、Branch/Dirty/Merged、Create
Worktree、Diff Preview、Safe Remove。

### Projects

项目列表、Profile、服务依赖拓扑、Start/Stop、健康检查、关联
Agent/Worktree/Ports/Logs。

### Containers

Host/Engine、Containers、Images、Volumes、Networks、Logs/Stats/Ports；危险操作确认。

### Doctor

检查概览、Finding 详情、证据、建议、报告导出。

### GitLab

实例选择、项目收藏、MR Inbox、Pipeline/Job 状态、Open in Browser。

### Log Center

来源列表、实时日志、级别过滤、搜索和上下文。

### TLS/PKI

目标输入、证书链、SAN、有效期、TLS 协商信息。

### Settings

模块开关、配置、凭证连接状态、隐私与权限。

## 5. 菜单栏 Popover

只保留高频状态：总体健康、常用服务、最近 Agent、端口冲突、Smart
Break、快捷操作和打开主窗口。复杂表格、日志和完整配置不放在 Popover。

## 6. 交互原则

-   危险操作二次确认。
-   列表支持键盘导航。
-   长任务可取消。
-   错误状态提供下一步建议。
-   状态显示更新时间。
-   空状态提供配置引导。
-   首次使用逐模块启用，不一次性请求所有系统权限。

## 7. 可访问性

VoiceOver
标签、键盘可操作、足够颜色对比、状态不只靠颜色、支持减少动态效果。
