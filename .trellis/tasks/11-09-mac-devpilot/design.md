# Mac DevPilot 总体技术设计

## 工程边界

规划工程根为 `apps/mac-devpilot/`，结构沿用源 PRD：

```text
apps/mac-devpilot/
  MacDevPilot.xcodeproj/
  Apps/MacDevPilot/{Screens,Components,Resources}/
  Packages/DevPilotCore/{Package.swift,Sources}/
  Tools/DevPilotRunner/
  Tests/{CoreTests,AdapterTests,IntegrationTests,UITests,Fixtures}/
  config/devpilot.example.yaml
  docs/{baseline.md,PRD.md,SDD.md,DESIGN.md,SECURITY.md,TRACEABILITY.md,ACCEPTANCE.md,ADR/}
  scripts/{verify.sh,doctor.sh,build-app.sh,package.sh}
  README.md
```

以上目录是未来产物，本轮不创建空产品骨架。DP-01 明确 SPM test target 对 Tests 目录的引用，避免仅创建未参与构建的测试文件；Xcode 的 UITests target 使用同名 Scheme test action。
DP-00 baseline 暂存在 planning/baseline.md，DP-01 形成工程 docs 入口与来源链接；拆分 PRD/SDD 时保留原需求 ID，不复制出相互冲突的规范。

## 模块分工与接口冻结点

| 层 | 所有者 | 输入/输出 | 禁止事项 |
| --- | --- | --- | --- |
| SwiftUI + AppCoordinator | DP-07 | 用户动作 → MainActor snapshot | View 内执行 Process/IO/kill |
| Domain/Contracts | DP-02 | 类型化 config、ProbeResult、OperationResult | 无类型字典横贯模块 |
| OperationCoordinator/ProbeScheduler | DP-02/DP-07 | serviceID + action / visibility → 单飞任务 | 重入、无限重试、陈旧结果覆盖新状态 |
| ProcessExecutor/ToolLocator/Journal | DP-03 | CommandSpec → exit/stdout/stderr/time/diagnostics | Shell 拼接、无限缓冲、未知后代终止 |
| ColimaAdapter | DP-04 | profile + action → probe/operation | 退出码即状态、自动修复/删除 |
| PortInspector/Identity/SafeTerminator | DP-06 | query/identity/confirmation → listeners/result | 端口即身份、无复核信号 |
| ConfigRepository | DP-08 | YAML/draft → validated immutable snapshot | 自动执行、坏配置覆盖旧值 |
| TmuxAdapter + bundled Runner | DP-05 | trusted launch definition → ownership + health | 同名接管、kill-server |

DP-02 先固定 ServiceAdapter、ProcessExecuting、PortInspecting、IdentityProviding、Clock、ConfigSnapshot 和确认凭据接口。DP-04/06/08 在这些契约上并行，变更公共接口由主实施者集成并重跑契约测试。

## 状态与数据流

查询路径：可见性/用户刷新 → ProbeScheduler 合并任务 → Adapter/PortInspector → ProbeEvidence → Domain 状态归约 → MainActor UI。
动作路径：确认/信任检查 → OperationCoordinator(serviceID) → CommandPolicy → ProcessExecutor/Runner → 复探 → operation 与 snapshot 分开更新。
配置路径：YAML → Yams/Codable → schema/policy → 不可变快照 → Registry；保存先验证版本、备份、原子替换。热更新不会重放动作或改写正在执行的 operation。

`running` 需要服务专属证据；`stopped` 不能由解析失败得出。Colima 支持 Broken，dsh 支持 Starting/Unhealthy/PortConflict/External；矛盾或查询失败为 Unknown 并保留证据。
同一 service/profile 不并发 start/stop/restart；重复同动作复用进行中的 operation，冲突动作返回明确忙碌结果。不同服务互不阻塞。采用可注入时钟，取消必须处理实际持有的子进程并复探。

## Runner 与所有权

Runner 打包进 App helper 目录。结构化启动请求绑定 serviceID、operationID、配置摘要、信任状态与绝对路径；使用私有权限文件/握手，记录 runner PID/start-time/path/UID、sessionID 和后代关系。
Tmux 使用 -d/-s/-c 与安全 session 名；真实版本的多 argv 直启必须隔离验证。检测前缀歧义、同名外来 session、请求文件替换与陈旧 state.json。
HTTP 探测仅 loopback，不能把外部服务的 200 响应当自有健康；停止后仍监听必须回报残留或重生。

## 配置、迁移与依赖

Yams 是原 PRD 指定候选依赖，DP-02 核验许可证/版本并锁定；不新增其他隐式依赖。未知 schema 只读，未知 v1 字段拒绝写回，保留原文件；详见 ADR-004。
示例路径与端口在 DP-00 核验，配置模板使用用户绑定目录。基础工具路径与刷新为 P0，登录项和通用 command 为 P1。

## UI 与可访问性

采用 MenuBarExtra(.window) + Settings；视图与 actor/IO 分开。八画板/七类屏幕映射及 token 见 planning/DESIGN.md。临时合同明确不是 Stitch 生成物；真实画板到来后由 DP-07 更新。
TERM 和 KILL 为独立确认，陈旧指纹使确认失效。任何仅凭颜色或 hover 的核心状态/动作不能通过验收。

## 运行、回滚与发布

默认不自启动服务，Quit 保留受管服务，重启进入 ReadOnly Reconciling。本地开发优先 Debug/ad-hoc；正式分发需证书、签名、公证和明确上传授权。
每阶段按本任务补丁回滚，运行态只清理测试自有资源，保留用户配置/日志/状态。不得对 dirty worktree 执行整体 reset/clean。

## 决策依据

规划 ADR：001 原生工程、002 所有权、003 依赖/范围、004 配置契约，均位于 `docs/mac-devpilot/planning/ADR/`。
安全细节由 planning/SECURITY.md 约束；外部 API 与 CLI 的版本行为仍需对应任务核实，当前设计不声称已完成平台试验。
