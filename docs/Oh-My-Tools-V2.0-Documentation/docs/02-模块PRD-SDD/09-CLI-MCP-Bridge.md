# CLI + MCP Agent Bridge --- PRD + SDD

## 1. 目标

为脚本和 AI Agent 提供统一本地查询入口。CLI 供人和脚本使用，MCP
供兼容客户端调用。不得绕过业务服务直接修改 UI 状态或数据库。

## 2. CLI 命令规划

``` text
ohmytools status
ohmytools services list
ohmytools services inspect <service-id>
ohmytools ports list
ohmytools projects list
ohmytools projects inspect <project-id>
ohmytools agents list
ohmytools worktrees list
ohmytools doctor run [--profile basic]
ohmytools logs tail <source-id> [--lines 200]
ohmytools tls inspect <host> [--port 443]
ohmytools report export --format markdown
```

P0 只读命令。P1 可增加受控启动命令；破坏性命令仍需交互确认。

## 3. MCP 首期工具

-   get_system_status
-   list_services
-   inspect_service
-   list_ports
-   list_projects
-   inspect_project
-   list_agent_sessions
-   list_worktrees
-   run_environment_doctor
-   get_log_excerpt
-   inspect_tls_endpoint

每个工具定义 JSON Schema、超时、最大输出长度、权限等级和错误码。

## 4. Transport

首选 stdio。MCP stdio 由客户端启动子进程，通过 stdin/stdout 交换
JSON-RPC；日志只写
stderr。参考：https://modelcontextprotocol.io/specification/2025-03-26/basic/transports

默认不开放 localhost HTTP 监听。

## 5. 安全模型

-   首版只读。
-   MCP Server 环境变量 allowlist。
-   不向 MCP 暴露 Keychain 全部凭证。
-   不暴露任意 shell 执行工具。
-   日志摘要脱敏并限制长度。
-   TLS 工具只访问用户指定目标。
-   项目路径 canonicalize。
-   记录工具名、调用时间和结果摘要，不记录敏感参数。
-   写工具需独立权限开关和本地 UI 确认。

MCP
本地子进程继承当前用户权限，不能因为"本地运行"就假定天然安全：https://modelcontextprotocol.io/docs/tutorials/security/local-server-security

## 6. 架构

建议拆分 `OhMyToolsCore`、`ohmytools` CLI、`ohmytools-mcp` MCP stdio
executable。CLI/MCP 通过共享 Core
调用用例；若需连接主应用实时状态，再评估
XPC，不未经评估增加常驻后台服务。

## 7. 验收

-   MCP stdio 不污染 stdout，日志写 stderr。
-   JSON-RPC 测试通过。
-   不暴露任意命令执行。
-   输出脱敏和截断。
-   MCP 关闭无孤儿进程。
-   未授权写操作返回 PolicyDenied。
