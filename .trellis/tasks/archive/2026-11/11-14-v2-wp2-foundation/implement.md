# WP2 Execution plan (not started)

## Prerequisites

- [WP1 增量架构与兼容性 ADR](../11-14-v2-wp1-architecture/prd.md)

- [ ] 当前阶段PRD/设计收敛，技术 ADR 与测试资源方案有可复核证据。
- [ ] 展示最终计划，取得后续明确阶段批准；再启动此子任务而非父任务。
- [ ] 校验 `implement.jsonl` / `check.jsonl`，刷新过期上下文。

## Ordered steps

- [ ] 阅读源文档、现有 native specs 与父任务研究记录。
- [ ] 先冻结 DTO/接口/错误/安全证明；Xcode/SPM共享工程文件指定单一owner。
- [ ] 模块注册与独立可用性/开关
- [ ] 统一 Observation envelope 与 Application Query 接口
- [ ] 可取消 EventBus/调度、操作关联及脱敏审计
- [ ] 原生主窗口/导航和轻量菜单入口
- [ ] 新增命名空间配置与 Keychain reference 边界；按批准 ADR 迁移
- [ ] 针对真实新增行为写最小回归并执行；保留失败证据。
- [ ] 按[资源矩阵](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)记录本工作包适用场景、预算及实际结果。
- [ ] 独立 reviewer 检查边界与验收覆盖，再进行原生/资源/集成检查。
- [ ] 更新对应 specs 与需求追溯；按阶段范围完成文档和提交审查。

## Validation plan

当前阶段重点用例：

- 旧 config.yaml/信任/所有权/偏好原字节保留且不自动授信
- 损坏、新版本、未知执行字段均不产生行动
- 旧 UI/HTTP401/403/Stop 证明/Ports/Smart Break 回归
- 退出取消所有新订阅/任务/窗口
- 依赖/模块缺失显示 Unknown 或配置引导
- 无新常驻 helper，无 shell 拼接

真实 native 代码变更按影响运行：

```sh
bash apps/mac-devpilot/scripts/verify.sh unit
bash apps/mac-devpilot/scripts/verify.sh build
bash apps/mac-devpilot/scripts/verify.sh bundle
git diff --check
```

这些是待执行命令，本轮没有运行。WP0只进行只读/隔离基线核验；WP1文档方案检查无需产品build。`build`覆盖 Debug/Release×arm64/x86_64；`bundle`需要相应Debug构建先完成。

不得使用当前 `verify.sh all/contract/integration/ui` 作为通过证据（目前显式BLOCKED）。不得运行可能启动生产App的旧 `native-ui` 验收路径。各阶段须补齐 test-owned harness；函数/脚本存在不代表已通过。

WP13/14适用矩阵包含真实系统UI、Intel/macOS14/Smart Break物理信号等独立检查；无法运行时记录缺口并遵守P0发布门禁。集成测试仅使用临时Git仓库、private tmux、动态端口、合成证书/Token和明确拥有的容器/有限子进程。

## Ownership and rollback points

- 候选文件范围：`apps/mac-devpilot/Packages/DevPilotCore/`
- 候选文件范围：`apps/mac-devpilot/Apps/MacDevPilot/`
- 候选文件范围：`apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj`

未来并行写操作按源DAG使用独立Worktree，禁止同一共享文件并行owner。先评审跨度再分配 trellis-implement；trellis-check 为独立复核。生产App/配置/备份不参与测试或回滚实验。

## GATE-V20 — V2.0 阶段验收与本地候选

本工作包拥有该阶段门禁，任务关闭前执行累计适用 P0/资源/兼容验收并生成本地候选证据。前置工作包：WP0, WP1, WP2；前一门禁：无（首期）。禁用功能需证明无法触发，未上线功能不计成功验收。

- [ ] 汇总累计适用 Q/RTM/E2E，确认 P0 无失败或缺证据，Q-016 符合冻结预算。
- [ ] 记录 Debug/Release 与两架构构建、签名/helper/配置兼容、本地候选校验；平台实测与编译分列。
- [ ] 更新本阶段报告、限制与回滚信息；前一门禁未通过时不接受本阶段。

WP13/WP14 不需在本阶段启动，它们仅承担最终 V2.4 汇总。公开发布/安装另需具体授权。
