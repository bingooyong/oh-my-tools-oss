# WP3 Execution plan (not started)

## Prerequisites

- [WP2 共用底座与原生主窗口](../11-14-v2-wp2-foundation/prd.md)

- [ ] 当前阶段PRD/设计收敛，技术 ADR 与测试资源方案有可复核证据。
- [ ] 展示最终计划，取得后续明确阶段批准；再启动此子任务而非父任务。
- [ ] 校验 `implement.jsonl` / `check.jsonl`，刷新过期上下文。

## Ordered steps

- [ ] 阅读源文档、现有 native specs 与父任务研究记录。
- [ ] 先冻结 DTO/接口/错误/安全证明；Xcode/SPM共享工程文件指定单一owner。
- [ ] Provider Registry、版本/能力矩阵与安全启动模板
- [ ] 长期会话监督/TTY 边界，区别有限命令执行器
- [ ] 会话元数据索引、Unknown/结构化状态解析
- [ ] 原生列表、终端跳转、确认 Stop 与可靠通知
- [ ] 针对真实新增行为写最小回归并执行；保留失败证据。
- [ ] 按[资源矩阵](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)记录本工作包适用场景、预算及实际结果。
- [ ] 独立 reviewer 检查边界与验收覆盖，再进行原生/资源/集成检查。
- [ ] 更新对应 specs 与需求追溯；按阶段范围完成文档和提交审查。

## Validation plan

当前阶段重点用例：

- Provider 缺失/版本不支持/路径改变正确降级
- 无私有会话格式写入、无全文对话抓取
- 仅存活或 tmux 存在不显示可信 Agent 活跃
- PID 复用与外部会话不可获得 Stop 权限
- 长会话取消/退出/pipe 生命周期有真实隔离证据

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
- 候选文件范围：`apps/mac-devpilot/Tools/DevPilotRunner/`

未来并行写操作按源DAG使用独立Worktree，禁止同一共享文件并行owner。先评审跨度再分配 trellis-implement；trellis-check 为独立复核。生产App/配置/备份不参与测试或回滚实验。
