# Mac DevPilot · Trellis 实施规划

> 2026-11-10新增：用户提供Ports PRD/SDD，已建立[Ports模块规划](PORTS-PLAN.md)，新建8个子任务并复用DP-06安全终止。Ports任务当前仅planning；不改变原通用DP任务完成状态。

日期：2026-11-09。规划基于用户指定的四份输入文件，使用本机 Trellis 0.6.17。

规划基线包含 1 个父任务、DP-00～DP-10 共 11 个子任务、33 个实施切片。2026-11-09 用户要求 `review and start` 后已进入实施：DP-00 只读基线、DP-02 领域/配置契约、DP-03 受控执行与诊断、DP-04 Colima 适配器完成并归档；DP-01 构建、启动与 accessory policy 通过，菜单/设置点击验收仍未通过。DP-05 纯 Core 授权/只读切片已开始；ADR-005 不解除 ADR-003 的身份/配置前置，完整生命周期仍需 DP-06、DP-08。

## 阅读入口

| 产物 | 用途 |
| --- | --- |
| [父任务 PRD](../../.trellis/tasks/11-09-mac-devpilot/prd.md) | 目标、范围、验收标准 |
| [父任务设计](../../.trellis/tasks/11-09-mac-devpilot/design.md) | 原生工程边界、接口与数据流 |
| [父任务实施计划](../../.trellis/tasks/11-09-mac-devpilot/implement.md) | 顺序、检查点与验证命令 |
| [任务清单](../../tasks/todo.md) | 11 项任务与 33 个切片 |
| [DAG 数据](planning/dag.json) | 可机器检查的依赖图 |
| [需求追溯](planning/TRACEABILITY.md) | F/US/T/G 到任务的映射 |
| [安全合同](planning/SECURITY.md) | 进程、配置、命令与测试隔离约束 |
| [视觉合同草案](planning/DESIGN.md) | 八画板到 SwiftUI 的映射；不是 Stitch 生成稿 |
| [验收账本](planning/ACCEPTANCE.md) | G-01～G-12 的证据格式与当前状态 |
| [规划校验记录](planning/PLAN-VALIDATION.md) | Trellis、DAG、覆盖与独立复核结果 |

## 产品目标与范围

在 macOS 菜单栏查看、管理本机 Colima profiles、dsh/tmux 服务和 TCP 监听端口。使用 Swift 6、SwiftUI/AppKit、Foundation Process，最低 macOS 14，目标 arm64 与 x86_64。规划工程根为 `apps/mac-devpilot/`，独立于现有 Vue/Tauri 工程。

P0 包括 F-001～F-009，以及工具路径覆盖、手动刷新、可见时自动刷新这些必要基础能力。设置界面支持已知 `colima` / `tmuxProcess` 配置；应用启动或加载配置不自动运行服务。

P1 保留登录启动、通用 Command Service、模板及高级扩展。P2 的依赖编排、Docker Compose 等适配器、远程/AI 执行入口不进入当前 MVP。本地 `.app` 是交付目标，Developer ID、公证和外部分发是条件任务。

## 依赖图

```mermaid
flowchart TD
  D00[DP-00 只读基线] --> D01[DP-01 原生工程]
  D01 --> D02[DP-02 领域与契约]
  D02 --> D03[DP-03 执行与诊断]
  D03 --> D04[DP-04 Colima]
  D03 --> D06[DP-06 端口与身份]
  D02 --> D08[DP-08 配置仓库]
  D03 --> D08
  D03 --> D05[DP-05 tmux与dsh]
  D06 --> D05
  D08 --> D05
  D02 --> D07[DP-07 SwiftUI]
  D04 --> D07
  D05 --> D07
  D06 --> D07
  D08 --> D07
  D04 --> D09[DP-09 集成验收]
  D05 --> D09
  D06 --> D09
  D07 --> D09
  D08 --> D09
  D09 --> D10[DP-10 本地交付与条件发布]
```

Trellis 父子任务只表达归属，**不会自动阻止依赖未完成的任务启动**。实施前须同时检查 `dag.json`、前置任务证据和本任务 `implement.md`。

## 相对输入文档的显式调整

1. DP-05 增加 DP-06 和 DP-08 前置：端口身份核验、已验证配置必须先于真实 dsh 生命周期。
2. DP-08 配置仓库提前至 UI 之前；设置界面的绑定留在 DP-07，消除配置与 UI 的循环依赖。
3. DP-03 建立日志脱敏和审计，DP-09 负责验收，不等到集成阶段才补安全基础。
4. F-010 中工具发现/覆盖和基础刷新按 P0 处理，登录启动按 P1；F-011 通用命令仍为 P1。
5. 终止确认不能通过 YAML 关闭；无法证明所有权的 tmux session 在 P0 不接管、不停止。

依据与取舍见 [ADR-003](planning/ADR/003-task-order-and-scope.md)，输入文件本身保持不变。

## 执行节奏与检查点

| 检查点 | 工作 | 进入下一阶段的证据 |
| --- | --- | --- |
| C0 | DP-00 | OS/Xcode/CLI/dsh 参数等的只读基线；未知事实逐项记录 |
| C1 | DP-01～DP-03 | 空原生工程可构建；状态/配置/执行负向测试可重复运行 |
| C2 | DP-04、DP-06、DP-08 可并行 | 共用接口冻结；各模块契约和隔离测试通过 |
| C3 | DP-05，再 DP-07 | dsh 四类证据与所有权闭环；原生 UI 覆盖错误及确认态 |
| C4 | DP-09 | G-01～G-12 有完整证据；必需缺项列 BLOCKED |
| C5 | DP-10 | 本地包可运行且可回滚；条件分发项单列结论 |

每个 DP 的 3 个切片顺序执行，目标是每次约 1～5 个实现文件及相关测试。若实际超过一个可验证工作单元，先细分该任务再编码。并行工作只在独立目录内进行；DP-02 的协议、Package.swift、Xcode 工程和共享 fixtures 由主实施者串行集成。

## 待核验事实及其归属

| 事项 | 当前结论 | 关闭任务 |
| --- | --- | --- |
| macOS、Xcode、Swift、CLI 版本与安装状态 | macOS 26.6.2 arm64、Xcode 27.2、Swift 6.4.2；详见 baseline.md | DP-00 已完成 |
| dsh 目录、脚本参数、补丁语义、真实端口/health endpoint | 目录/参数/补丁存在已查；现有 3080 外部占用；补丁语义/health 运行结果待确认 | DP-00；后续 DP-05/09 |
| tmux 多 argv 是否直接执行 Runner | 必须对目标版本做隔离实验 | DP-05 |
| Yams 版本、MIT 许可证及 Swift 6 兼容性 | 文档指定候选；未安装、未锁定 | DP-02 |
| Stitch 画板与 CC Switch 截图 | 本轮未提供可读取产物 | DP-07；先用明确标注的视觉合同草案 |
| 系统关键进程保护与 identity 可见性 | 采用保守拒绝；需 macOS 验证 | DP-06 |
| 签名、公证、Intel 实机和最低 macOS 实机可用性 | 未探测；不能用交叉编译冒充运行验证 | DP-09/DP-10 |

这些技术未知不阻塞规划落盘，但会阻塞对应实现或验收结论。真实服务 start/stop、远端上传及分发仍遵循输入文档的明确授权边界。

## 后续入口

基线审计已完成：[DP-00](../../.trellis/tasks/archive/2026-11/11-09-dp-00-baseline/prd.md)。当前从 DP-01 继续，查看任务和上下文：

```sh
python3 .trellis/scripts/task.py list
python3 .trellis/scripts/task.py validate .trellis/tasks/11-09-dp-01-native-scaffold
```

已执行 DP-00/DP-01 的 task.py start；父任务在完整产品验收前不归档。DP-00 归档未触发提交；规划、骨架和产品的验证结论分别报告。
