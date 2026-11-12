# PORT-07 实施计划

## 进入条件

- [x] 用户已授权完整实施；前置Core功能已接线并回归，完整模块门禁继续由PORT-09验收。
- [x] 阅读本子任务三份文档、父prd/design/ui-design/acceptance和curated jsonl；核对dirty基线。
- [x] 主会话已启动并完成本任务当前范围验收；状态completed，尚未归档。

## 切片

- [x] 07.1 先以合成DTO构建原生列表/详情和样式；若提前设计仅作为准备不宣称功能完成。
- [x] 07.2 接线共享inventory、设置、归属及停止动作；窗口内modal复用现有NSButton行为。
- [x] 07.3 扩展独立fake-backed原生harness完成G16a真实菜单hit test/键盘/视觉；G16b VoiceOver按用户决定延期。实际证据与最终聚合已独立核对；单一owner维护Xcode成员。

每次约1–5个实现文件及必要测试；更多则拆子切片再派发。实现/check默认Trellis子代理，主会话串行运行Swift构建避免共享缓存竞态；各代理不覆盖他人文件。

## 验证

实际入口：`python3 apps/mac-devpilot/scripts/verify-ports-ui.py`；模型检查为PortsViewModelChecks，原生fixture为NativePortsHarness。自动检查已通过；G03/G04与G16a实际交互证据及最终聚合已独立核对，07.3完成。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter 'Port|Lsof|SafeProcessTerminator|ProcessDetails'
```

证据：native-ui.json、native/ports-native-result.json、native-interaction.md与父acceptance.md。07.3的G16a真实菜单/键盘/视觉证据已完成并经最终聚合独立核对；编译、截图及AppKit performClick不能单独完成G16a。2026-11-11用户明确“暂时不需要”旁白，G16b记DEFERRED-user，不是PASS，也不阻塞本次本地交付。
