# Project Workspace --- 项目工作空间 PRD + SDD

## 1. 目标

以项目为中心关联服务、容器、端口、环境变量引用、Agent、Worktree
和健康检查，实现项目一键启动、停止、诊断。

## 2. 功能

-   项目注册、路径校验、分组。
-   多 Profile：local-dev、test、demo。
-   服务依赖 DAG。
-   启动前预检查。
-   按拓扑顺序启动，按反向拓扑停止。
-   每个服务独立健康检查。
-   展示整体状态和失败节点。
-   项目级快捷打开 IDE、浏览器和 Terminal。

## 3. 项目描述文件

`.ohmytools/project.yaml` 字段： - schemaVersion -
project.id/name/root - profiles\[\] - services\[\] -
environmentRefs\[\] - ports\[\] - links\[\] - agentDefaults

Service 字段： - id/name/kind - executable/arguments -
workingDirectory - dependencies\[\] - envRefs\[\] - healthCheck -
startupTimeout - stopPolicy - enabled

## 4. 编排规则

-   检测依赖图环路。
-   同一依赖层可并行启动，但并发数可配置。
-   依赖失败时阻断下游。
-   Start 必须幂等或先检查当前状态。
-   Stop 按反向依赖顺序。
-   命令退出码 0 不代表服务健康。
-   支持取消；取消后只清理本次创建的进程，不停止用户原本运行的进程。

## 5. 健康检查

类型：process、tcp、http、command（仅登记命令）、dockerContainer。每项设置
timeout、interval、successThreshold、failureThreshold。状态包含来源和时间。

## 6. UI

项目详情包含
Header（项目/Profile/Branch/Worktree）、Services（拓扑与状态）、Resources（端口/容器）、Agent
Sessions、Logs、Actions（Start/Stop/Restart/Doctor）。

## 7. 验收

-   YAML Schema 校验失败不执行命令。
-   依赖环检测有效。
-   启动/停止顺序正确。
-   下游依赖失败时阻断。
-   取消操作不遗留子进程。
-   同一服务并发 Start 不重复启动。
-   Secret 只通过 Keychain reference 注入。
