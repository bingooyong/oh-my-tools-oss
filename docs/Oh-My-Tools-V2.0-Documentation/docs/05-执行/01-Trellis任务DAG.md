# Trellis 实施任务 DAG

## 0. 执行原则

先审计再设计，先底座再模块。不得同时启动多个 Agent
修改同一文件或同一模块。并行任务必须使用独立 Worktree。

## 1. DAG

``` mermaid
flowchart TD
  WP0[WP0 仓库审计] --> WP1[WP1 架构与 ADR]
  WP1 --> WP2[WP2 ProcessExecutor / EventBus / Config]
  WP2 --> WP3[WP3 Agent Center]
  WP2 --> WP4[WP4 Git Worktree]
  WP3 --> WP5[WP5 Agent-Worktree 集成]
  WP4 --> WP5
  WP2 --> WP6[WP6 Project Workspace]
  WP6 --> WP7[WP7 Container Manager]
  WP2 --> WP8[WP8 Environment Doctor]
  WP2 --> WP9[WP9 GitLab]
  WP2 --> WP10[WP10 Log Center]
  WP2 --> WP11[WP11 TLS/PKI]
  WP3 --> WP12[WP12 CLI/MCP]
  WP4 --> WP12
  WP6 --> WP12
  WP7 --> WP12
  WP8 --> WP12
  WP9 --> WP12
  WP10 --> WP12
  WP11 --> WP12
  WP5 --> WP13[WP13 集成验收]
  WP7 --> WP13
  WP8 --> WP13
  WP9 --> WP13
  WP10 --> WP13
  WP11 --> WP13
  WP12 --> WP13
  WP13 --> WP14[WP14 发布与文档收口]
```

## 2. 工作包

### WP0 --- 仓库现状审计（只读）

审计目录、Swift/Xcode、最低 macOS、架构、MenuBarExtra、现有
Colima/dsh/Ports/Smart Break、Process
执行、配置、日志、测试和打包。输出证据化报告，不改代码。

### WP1 --- 总体设计确认

复核 PRD/SDD，形成 ADR，确认模块边界、数据模型、与现有实现冲突及风险。

### WP2 --- 基础架构

ProcessExecutor、ExecutableLocator、ConfigStore/Migration、EventBus、Scheduler、CredentialStore、Redaction、OperationAudit。

### WP3 --- Agent Center

Provider Registry、安装发现、会话索引、启动模板、状态置信度、通知。

### WP4 --- Worktree

Repository discovery、List/Create/Inspect/Remove、Safety
Report、Worktree UI。

### WP5 --- Agent + Worktree

每个 Agent Task 关联 Worktree；任务完成不自动删除 Worktree；E2E
并行验证。

### WP6 --- Project Workspace

project.yaml Schema、Profile、Service
DAG、Start/Stop/HealthCheck，与现有 dsh/Colima/Ports 适配。

### WP7 --- Container

Docker Host discovery、Container
list/inspect/lifecycle、Logs/Stats/Ports；Images/Volumes/Networks 分期。

### WP8 --- Doctor

Checks Registry、只读检查、Finding/Report、修复建议。

### WP9 --- GitLab

Instance config、Keychain、Projects/MR/Pipeline/Jobs、分页/限流。

### WP10 --- Log Center

LogSource Registry、File/Docker/Process
adapters、Tail/Search/Filter、Redaction/Export。

### WP11 --- TLS/PKI

Certificate parser、TLS probe、Trust/Hostname/Expiry、Report。

### WP12 --- CLI/MCP

CLI read commands、MCP stdio、JSON Schema、安全测试。

### WP13 --- 集成验收

跨模块 E2E、P0/P1 门禁、性能、安全审计。

### WP14 --- 发布收口

发布构建、签名/公证、配置迁移、用户文档和发布说明。

## 3. 每个 WP 的 DoD

需求设计更新；代码完成；单元测试通过；Adapter
契约测试通过；真实环境测试完成（适用时）；日志错误完整；安全检查通过；UI
空态/错误态完成；文档更新；无未解释 TODO/FIXME；提交不含 Secret。
