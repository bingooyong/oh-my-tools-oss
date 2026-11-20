# WP12 Execution plan (not started)

## Prerequisites

- [WP3 Agent Center 与会话监督](../11-14-v2-wp3-agents/prd.md)
- [WP4 Git Repository 与 Worktree 安全管理](../11-14-v2-wp4-worktrees/prd.md)
- [WP5 Agent 与 Worktree 并行闭环](../11-14-v2-wp5-agent-worktree/prd.md)
- [WP6 Project Workspace 与服务 DAG](../11-14-v2-wp6-workspace/prd.md)
- [WP7 本地 Container Host 管理与项目接入](../11-14-v2-wp7-containers/prd.md)
- [WP8 Environment Doctor 只读诊断](../11-14-v2-wp8-doctor/prd.md)
- [WP9 GitLab 多实例只读集成](../11-14-v2-wp9-gitlab/prd.md)
- [WP10 Log Center 有界读取与脱敏](../11-14-v2-wp10-logs/prd.md)
- [WP11 TLS 与公有证书只读诊断](../11-14-v2-wp11-tls/prd.md)

- [ ] 当前阶段PRD/设计收敛，技术 ADR 与测试资源方案有可复核证据。
- [ ] 展示最终计划，取得后续明确阶段批准；再启动此子任务而非父任务。
- [ ] 校验 `implement.jsonl` / `check.jsonl`，刷新过期上下文。

## Ordered steps

- [ ] 阅读源文档、现有 native specs 与父任务研究记录。
- [ ] 先冻结 DTO/接口/错误/安全证明；Xcode/SPM共享工程文件指定单一owner。
- [ ] 版本化 CLI read commands 与 JSON 输出
- [ ] stdio MCP schema/协议与只读工具清单
- [ ] 本地数据访问/会话权限/资源预算/取消边界 ADR
- [ ] 独立 executable target（经设计批准）与打包许可清单
- [ ] 针对真实新增行为写最小回归并执行；保留失败证据。
- [ ] 按[资源矩阵](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)记录本工作包适用场景、预算及实际结果。
- [ ] 独立 reviewer 检查边界与验收覆盖，再进行原生/资源/集成检查。
- [ ] 更新对应 specs 与需求追溯；按阶段范围完成文档和提交审查。

## Validation plan

当前阶段重点用例：

- 无任意shell/写工具/监听端口
- stdout只含协议消息；日志stderr且脱敏
- 未登记路径/Host/超大输出/越权调用被拒绝
- 只读API不绕过原App信任/进程控制证明
- App不可用/退出/并发客户端返回明确信息且正常收尾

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

- 候选文件范围：`apps/mac-devpilot/Packages/`
- 候选文件范围：`apps/mac-devpilot/Tools/`
- 候选文件范围：`apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj`

未来并行写操作按源DAG使用独立Worktree，禁止同一共享文件并行owner。先评审跨度再分配 trellis-implement；trellis-check 为独立复核。生产App/配置/备份不参与测试或回滚实验。
