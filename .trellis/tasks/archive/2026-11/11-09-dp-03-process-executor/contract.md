# DP-03 实施边界与冻结接口

2026-11-09。DP-02 已通过 29 tests、Swift 6 与四组合构建；用户继续实施已授权。DP-01 原生交互按 ADR-005 独立补验。

## 行为缺口与责任

Core 已有 CommandSpec/ProcessExecuting DTO，但没有实际的工具发现、执行和诊断存储。新增行为全部位于 Core，不接入 SwiftUI/Runner 业务启动，不改变现有用户服务或配置。没有新依赖。

03.1 主实施者维护 ToolLocator.swift、CommandPolicy.swift、PathResolver.swift 和测试。03.2 实施者仅维护 ProcessExecutor.swift、ProcessExecutorTests.swift 及测试专用 C fixture（由主实施者登记 target）。03.3 实施者仅维护 DiagnosticRedactor.swift、OperationJournal.swift、RedactionTests.swift。公共 ServiceContracts.swift、Package.swift、脚本、证据和文档由主实施者管理。接口冻结后 03.2/03.3 可并行实现；验证和构建串行，先 03.1 再 03.2 再 03.3。

## 工具、路径与命令

- `ToolLocator.locate(_ name: String, override: URL? = nil) throws -> LocatedTool`。用户绝对 override 优先且无效时不悄悄回退；否则仅搜索传入的受控绝对目录，默认 /opt/homebrew/bin、/usr/local/bin、/usr/bin、/bin。不运行 which、不启动 login shell、不读取 shell rc 或全局环境。
- LocatedTool 保存 requestedURL、executableURL（realpath）、source。`locateNodeRuntime(for:)` 只检查 pnpm 的有限 shebang，`/usr/bin/env node` 使用同目录/受控目录中的 node；未验证的 runtime 或 Shell shim 返回诊断，不能偷偷进入 Shell 后备。
- `PathResolver(homeDirectory: URL)`，resolvePath(_:workingDirectory:) / resolveArguments(_:workingDirectory:) 只展开整个路径前缀的 HOME/workingDirectory，保留空格/Unicode/引号/分号为字面量；拒绝未知/嵌套 token、NUL、非绝对路径。工作目录本身不得自引用。
- `CommandPolicy(allowedExecutableURLs: [URL]) throws` 在受信代码中建立显式可执行白名单；不从导入配置自动授权。授权绑定 realpath、device/inode/size/mtime/ctime；替换或修改后需要重新授权。`validate(_ command: CommandSpec) throws -> CommandSpec` 返回规范绝对路径，校验 executable 常规可执行文件、cwd 目录、argv/env/NUL/大小、timeout (0,600]s、outputLimit [1,16MiB]。拒绝 Shell、sudo、env 和 osascript 等执行后备；argv 中 Shell 形状文本按字面参数传递。Node 检查证明受控 PATH 可解析常规可执行文件且不是 Shell shim，不证明发行者身份。
- `ProcessExecutionError: Error, Equatable, Sendable`：invalidCommand、executableNotAllowed、invalidExecutable、invalidWorkingDirectory、launchFailed、ioFailed。诊断不携带原始 argv/env/output。
- `ProcessExecutor(policy: CommandPolicy, baseEnvironment: [String:String], terminationGrace: Duration = .seconds(1), drainGrace: Duration = .seconds(1))` 实现 ProcessExecuting。基准 environment 必须明确提供，不继承整个 App 环境。父级 `ControlledEnvironment` 仅提供受控 PATH/HOME/TMPDIR/USER/LOGNAME/LANG，防止隐式凭据传播。

## 子进程和取消

使用 Foundation Process + executableURL/arguments/currentDirectoryURL/environment；stdout/stderr 在独立/非阻塞读取机制持续排空，共享总字节预算。截断后继续消费。任何同步 I/O/Process.run 不在 MainActor。

取消/timeout 只向本次实际持有且实时身份仍匹配的正 PID 发 TERM；禁止调用 Process.terminate（Apple NSTask.h 明确包括 subtasks），改用单目标 Darwin.kill(PID,SIGTERM)，不使用 0/负 PID。保留 POSIX 核验与信号之间的残余竞态说明；不递归查找/终止后代，不按端口/PID 名单结束，不自动 KILL。允许最多 1s TERM 宽限后向调用者报告 timedOut/cancelled，若子进程拒绝 TERM，保留后台 supervision 直至自然退出并回收。ProcessOutput 增加 `cleanupPending: Bool = false`，明确不能声称停止。请求完成必须唤起后续服务复探（computed requiresReprobe）。App 退出时操作进程生命周期仍待最终集成策略，不在本任务自动强杀。

如果已退出 child 的后代仍持有管道，最多 drainGrace 后停止等待并标记 outputIncomplete；不能因此无限挂起或误杀后代。ProcessOutput 增加 `outputIncomplete: Bool = false`，与输出预算 truncated 分开。每个调用 continuation 仅恢复一次；取消发生于 launch 前/后、退出与 timeout 同时发生均须覆盖。

## 诊断

ProcessOutput 的原始字节只供 parser 在内存使用，不能直接落盘/UI/export。DiagnosticRedactor 对合成 secret values、敏感键、Authorization/Cookie 和 URL userinfo/query 脱敏，输入/输出有界；对截断的不完整行保守丢弃，不能泄露半个 secret。诊断无法自动识别任意未标记秘密，导出始终是需预览的 draft。

OperationJournal actor 持有有界最近事件；以明确给定的测试/用户私有目录写入，文件 0600/目录 0700，有限个文件/字节轮转。所有公开 append 入口内部先脱敏；保存结构化 operationID/serviceID/action/stage/time/outcome/exitCode/truncated/outputIncomplete/cleanupPending，而不是原始 command/env。文件名固定，拒绝 symlink/hardlink 与目录替换，不覆盖目录外文件。输出只产生诊断预览模型，不自动发布/复制。测试仅写临时目录。

## 验证顺序

测试先行；03.1 路径/工具/参数规则 → 03.2 自有 C helper argv、并发双流、非零退出、timeout/cancel、TERM 忽略/后代持管道 → 03.3 脱敏与轮转/权限/链接边界。真实 Colima/dsh/3080 零操作。Core 全量、strict format、Xcode 构建和 bundle regression 后独立复核并记录证据。

## 操作系统限制

Foundation 按路径启动，最后核验 executable 到 exec 之间不是原子操作；同 UID 并发修改仍有残余竞态。日志通过已持有目录 FD 的相对操作约束写入位置，每次 append 核验路径身份与 0700 权限；无法保证检测核验后同时发生的目录重命名。这些检查不能防御已掌握同 UID 的恶意进程，不应声称消除了所有 TOCTOU。
