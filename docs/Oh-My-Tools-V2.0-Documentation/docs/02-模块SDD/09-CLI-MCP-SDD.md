# CLI + MCP Bridge --- 详细 SDD

## 1. 组件

-   `OhMyToolsCore`：共享应用服务。
-   `ohmytools`：命令行入口。
-   `ohmytools-mcp`：MCP stdio server。
-   `ToolPolicyRegistry`：工具权限和 Schema。
-   `OutputSanitizer`：脱敏、截断。
-   `InvocationAudit`：调用记录。

## 2. CLI 规范

-   支持 `--json`。
-   标准输出仅输出结果，错误写 stderr。
-   退出码：0 成功、2 参数错误、3 未配置、4 权限拒绝、5 依赖不可用、6
    运行失败。
-   默认只读。
-   输出结构包含 schemaVersion、observedAt、data、warnings。

## 3. MCP 工具定义

每个工具声明： - name / description - inputSchema - permissionLevel -
timeout - maxOutputBytes - allowedResourceScope - errorCodes

P0 只读工具： `get_system_status`, `list_services`, `inspect_service`,
`list_ports`, `list_projects`, `inspect_project`, `list_agent_sessions`,
`list_worktrees`, `run_environment_doctor`, `get_log_excerpt`,
`inspect_tls_endpoint`。

## 4. Transport 与进程

使用 stdio JSON-RPC。stdout 只能写协议消息，诊断日志写 stderr。处理
SIGTERM/EOF 时取消在途任务并正常退出。不开放监听端口。

## 5. 授权边界

MCP 不能调用任意 shell；不能读取任意路径；不能直接读取
Keychain；不能导出完整日志；不能执行删除/终止/远程写操作。写工具未来如开放，必须通过本地
UI confirmation bridge，且 MCP 请求本身不能绕过确认。

## 6. 共享状态

优先让 CLI/MCP 调用共享 Core Adapter。若需要主 App 的实时状态，评估 XPC
作为受限 IPC；不要为了 MCP 默认新增 LaunchAgent/Daemon。

## 7. 验收

-   JSON-RPC framing 正确。
-   stdout 无日志污染。
-   EOF/取消可退出。
-   多客户端调用隔离。
-   超时与输出上限生效。
-   未授权工具返回 PolicyDenied。
-   参数路径逃逸被拒绝。
-   环境变量和日志脱敏。
