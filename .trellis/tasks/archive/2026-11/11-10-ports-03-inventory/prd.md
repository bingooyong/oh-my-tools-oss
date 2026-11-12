# PORT-03 扫描库存与刷新协调

## 目标

让菜单和服务读到同源、可取消、带覆盖质量的监听快照。

## 范围与前置

源需求和版本裁决以父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md` 为准。前置：PORT-02；父子关系不负责依赖调度。阶段ID与同名用户故事ID不同，映射在父dag.json。

## 验收

- [x] 默认3秒/2MiB受控扫描，失败或部分结果不冒充无端口；历史快照标记过期。
- [x] 同scope请求单飞，局部查询不能覆盖全局缓存；取消最后观察者释放查询，操作独立。
- [x] 切换/重开/旧结果晚到没有倒退；5000行本地过滤p95<300ms有测量。

对应门禁：PORT-G01, PORT-G05, PORT-G11。证据要求见父acceptance.md。

## 边界

不扩大到UDP/容器映射/root/通用Runner，不操作用户真实服务或读取真实业务秘密。保留现有dirty work。本任务已实施并完成限定Core验收；完整模块及原生交互门禁仍由PORT-09汇总。

## 实施状态（2026-11-11）

状态：completed，仅表示本阶段实现及所列Core证据通过，不签署完整Ports交付门禁。

实现：`LsofListenerScanner / PortInventoryService / PortsFiltering / LocalMaintenanceRuntime`。

实际回归：PortInventoryServiceTests.freshBarrierWaitsForScanStartedAfterItsInvocation、lastCancellationAndImmediateReopenWaitForTeardownThenRetry、scopesNeverOverwriteEachOtherEvenWhenTheyCompleteOutOfOrder；PortsFilteringTests.filtersFiveThousandRowsWithinLocalBudget；PortsIntegrationTests.controlledScannerReadsOnlyOwnedListenersAndRemainsBounded。

证据位于 `apps/mac-devpilot/docs/evidence/Ports/`：03-tests.json、03-integration.json、final-core-tests.json。最新全量Core记录为392 tests / 37 suites、Swift6 warnings-as-errors、exit0；各门禁的完整/待验部分见父acceptance.md。
