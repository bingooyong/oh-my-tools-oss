# 架构决策记录（ADR）

## ADR-001：SwiftUI + AppKit 原生架构

状态：Proposed。保留 SwiftUI 主 UI，复杂窗口和菜单栏行为用 AppKit
补充。Apple MenuBarExtra 支持常驻菜单栏入口和 window
风格弹层：https://developer.apple.com/documentation/swiftui/menubarextra

## ADR-002：参数数组执行外部命令

状态：Accepted。统一 ProcessExecutor，设置
executableURL、arguments、currentDirectoryURL、environment。禁止 shell
字符串拼接，避免注入和变量展开错误。

## ADR-003：Agent Provider Adapter

状态：Proposed。每种 CLI 单独 Adapter，声明能力和兼容版本。不将任何一家
Agent 的私有会话文件格式作为通用协议；无法判断时显示 Unknown。

## ADR-004：每个并行任务独立 Worktree

状态：Proposed。减少并发修改冲突。删除前检查 dirty/untracked/unmerged。

## ADR-005：SQLite + JSON + Keychain

状态：Proposed。SQLite 保存索引和历史，Codable JSON 保存设置，Keychain
保存凭证。

## ADR-006：Docker Host Adapter

状态：Proposed。长期采用 Docker Engine API；首期可用 CLI Adapter。检测
daemon/client
版本并按能力降级。参考：https://docs.docker.com/reference/api/engine/

## ADR-007：GitLab 首期只读

状态：Proposed。仅项目、MR、Pipeline、Job；Token Keychain，最小 read_api
权限。写操作单独 ADR。

## ADR-008：日志只索引用户登记来源

状态：Proposed。不扫描 Home
全部文件；每个来源明确路径、轮转、脱敏和保留策略。

## ADR-009：TLS 诊断与私钥操作分离

状态：Proposed。默认只读公有证书和握手信息；私钥留在 Keychain，不导出。

## ADR-010：MCP 默认 stdio + 只读

状态：Proposed。优先 stdio，不开常驻 HTTP 端口。MCP
子进程继承用户权限，需过滤环境变量、限制文件/网络/工具能力。参考：https://modelcontextprotocol.io/specification/2025-03-26/basic/transports

## ADR-011：不新增常驻 Helper

状态：Proposed。模块生命周期绑定主应用；CLI/MCP 按需启动。若需后台
Helper，先提交 ADR 并评估退出和权限边界。

## ADR-012：最低 macOS 版本不擅自提高

状态：Accepted。WP0 读取当前 deployment
target。任何提高最低版本的提议必须评估目标用户并审批。
