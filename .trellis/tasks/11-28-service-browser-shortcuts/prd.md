# DevPilot 服务端口展示与 Chrome 快捷访问

## Goal

用户在菜单栏服务列表直接看到服务端口，并可一键在 Google Chrome 打开对应网页，不必记忆或查找端口。用户于本轮明确选择“创建任务并继续实现”。

## Background

- `ServiceMenuView.serviceCard` 目前只投影名称、运行状态、操作和更新时间，未展示访问入口。
- `TmuxProcessConfiguration` 已有 `expectedPorts` 与必填 `health.url`；后者由 `LoopbackURLPolicy` 约束为无凭据、无查询参数的本机 HTTP(S) 地址。Colima 没有网页入口。
- 用户消息中的 8091/8081 是示例，产品必须展示和打开配置中的真实端口，不写死示例值。

## Requirements

1. 服务卡片显示配置端口；多个预期端口去重后完整展示。标注为“配置端口”，避免把配置误称为已观测监听。
2. 有效 HTTP 检查地址生成独立网页入口，保留其 scheme、loopback host 与有效端口，路径归一为 `/`，不打开 `/health` 等检查路径。预期端口不包含检查端口时，入口仍明确标出自身端口。
3. 使用可见的 Chrome 按钮打开该入口；没有 HTTP 依据的额外端口只展示，不猜测其协议。Colima 不显示虚构端口或网页入口。
4. 仅显式点击打开浏览器。打开操作通过可注入的 AppKit 控制层执行；View 不执行进程、网络探测或直接系统 IO。Chrome 未安装、打开失败显示固定、可理解的提示，不输出原始系统错误。
5. 状态未知或 HTTP401/403 不阻断手动访问；只读旧配置与已知端口冲突不提供可用浏览器动作。打开网页不授予信任、不启动/停止服务、不修改配置、偏好或健康状态。
6. 保留稳定服务 ID、菜单宽度、既有操作与低空闲开销；新行支持暗色、键盘、辅助功能标签与长地址截断/提示。

## Acceptance Criteria

- 配置 8091 的服务在卡片显示 8091；Chrome 动作准确收到本机 8091 根地址，绝不打开硬编码 8081。
- 覆盖多端口、无 expectedPorts、HTTP/HTTPS 默认端口、IPv4/IPv6/localhost、health 子路径、非法或非本机 URL、Colima。
- 原生隔离 harness 验证按钮到可注入 opener 的目标传递、Chrome 缺失/失败提示、冲突/只读禁止打开，以及没有真实浏览器或真实服务操作；生成菜单截图并目视检查。
- Core 全量测试、Swift6 严格编译、触及文件格式检查、Debug/Release universal 构建、bundle/helper 检查与 `git diff --check` 通过，或明确记录验证缺口。

## Out of Scope

不增加 URL 配置字段或 schema 迁移；不推断所有 TCP 端口都是网页；不扫描额外进程；不改变启停/所有权/信任/自动启动；不安装替换当前运行 App、不发布远端版本。本次交付本地可运行构建及证据。
