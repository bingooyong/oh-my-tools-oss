# 总体技术架构 SDD

## 1. 架构目标

保持原生
macOS、低资源占用和模块扩展性。所有功能共享基础设施，但模块之间不直接调用其他模块内部
ViewModel。

## 2. 推荐技术栈

  ----------------------------------------------------------------------------------------------
  层                      技术                                    说明
  ----------------------- --------------------------------------- ------------------------------
  UI                      SwiftUI + AppKit                        菜单栏、主窗口、复杂窗口行为

  语言                    Swift 6                                 具体语言模式按现有工程确认

  平台 API                Foundation、AppKit、Security、Network   公开 API

  存储                    SQLite + Codable JSON                   历史与配置分离

  配置                    JSON 规范格式；项目描述文件可选 YAML    解析库做许可证审查

  进程                    Foundation Process                      executableURL + arguments +
                                                                  currentDirectoryURL

  容器                    Docker Engine API / CLI Adapter         首期兼容本地 Socket/CLI

  Git                     Git CLI Adapter                         参数数组执行

  网络                    URLSession                              超时、分页、限流、取消

  测试                    XCTest / Swift Testing                  单元、集成、UI
  ----------------------------------------------------------------------------------------------

## 3. 分层

``` text
Presentation: MenuBar / Dashboard / Feature UI
Application: UseCases / Commands / Queries / Coordinators
Domain: Project / Agent / Worktree / Service / Container / Diagnostic
Adapters: Agent / Git / Docker / GitLab / Logs / TLS / Process
Infrastructure: SQLite / Keychain / FileSystem / EventBus / Notifications
```

## 4. 模块结构

每个模块包含
Domain、Application、Infrastructure、Presentation、Tests。先以目录/Swift
Package 分层，不为小模块强行拆独立进程。

## 5. ProcessExecutor

统一执行外部命令： - executable URL - argument array - working directory
URL - 环境变量 allowlist/override - stdout/stderr 捕获 -
超时、取消、退出码 - 输出长度限制 - 敏感字段脱敏

禁止 `sh -c` 拼接用户输入、拼接命令字符串执行、把 Token
放命令行参数、无约束继承敏感环境变量、同步阻塞主线程。

Apple Foundation Process 提供
executable、arguments、currentDirectoryURL、environment
等独立属性；arguments 不做 shell
展开，应用必须显式处理路径和变量。参考：https://developer.apple.com/documentation/foundation/process

## 6. EventBus

事件至少包括
ServiceStateChanged、AgentSessionChanged、WorktreeChanged、ContainerChanged、PortConflictDetected、DiagnosticCompleted、GitLabSyncCompleted、AppWillTerminate。

事件字段：eventID、occurredAt、source、correlationID、schemaVersion、payload。Payload
禁止 Secret。

## 7. 状态模型

所有状态包含
`state`、`observedAt`、`source`、`confidence`（confirmed/inferred/unknown）、`lastError`。状态过期后显示
Stale/Unknown。

## 8. 生命周期

启动：加载配置与迁移 → Keychain → 模块注册 → 初始化状态 → 启动启用模块 →
首次轻量探测。

退出：设置 terminating → 停止接收新命令 → 取消轮询/网络请求 →
关闭模块窗口 → 停止本应用托管子进程 → flush 必要数据 → 退出。

## 9. 错误模型

dependencyMissing、permissionDenied、invalidConfiguration、commandNotFound、commandFailed、timeout、cancelled、networkUnavailable、authenticationFailed、rateLimited、unsupportedVersion、stateConflict、unsafeOperationBlocked。
