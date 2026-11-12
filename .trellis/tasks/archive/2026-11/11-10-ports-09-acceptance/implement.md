# PORT-09 实施计划

## 进入条件

- [x] 用户已授权实施；前置功能已实现，当前范围前置功能与PORT-07已完成验证。
- [x] 阅读本子任务三份文档、父prd/design/ui-design/acceptance和curated jsonl；核对dirty基线。
- [x] 验收阶段当前范围已完成，状态completed，尚未归档；PORT-10尚未开始。

## 切片

- [x] 09.1 跑定向负向矩阵并独立审查威胁/跨层data flow。
- [x] 09.2 隔离真实scan/TERM/respawn+G16a UI hit test/键盘/视觉与性能采样；G16b VoiceOver按用户决定延期，实际记录与最终聚合已独立核对。
- [x] 09.3 全量Core、四组合、格式/脚本/plist/bundle；汇总限定范围结果、未完成门禁和回退条件。

每次约1–5个实现文件及必要测试；更多则拆子切片再派发。实现/check默认Trellis子代理，主会话串行运行Swift构建避免共享缓存竞态；各代理不覆盖他人文件。

## 验证

已执行Core393 tests / 38 suites，NativePortsHarness通过9组模型检查并生成9张预览，独立安全复核发现已修复。G08真实router→Dashboard→controller→私有tmux整链PASS：`PortsServiceStopIntegrationTests.readonlyPortsRoutesThroughRealControllerAndPrivateTmuxOnce`专项1 test / 1 suite通过，见 `apps/mac-devpilot/docs/evidence/Ports/service-stop-integration.json`。G03/G04及G16a实际菜单/键盘/视觉已有证据，见同目录native-interaction.md。2026-11-11用户明确“暂时不需要”旁白，G16b VoiceOver记DEFERRED-user而非PASS，本次不阻塞交付；其余门禁不变。完整门禁状态见父acceptance.md。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter 'Port|Lsof|SafeProcessTerminator|ProcessDetails'
```

主会话持有最终四组合、格式/脚本/plist/bundle与统一verification记录。09.2/09.3已依据冻结的最终aggregate独立核对完成（105份源码、9张预览hash和15份命令输出/元数据全部匹配）；本次本地交付必需PORT-G01–G08、G09a、G10–G15、G16a全部PASS；G09b为N/A-unsupported且force不可用；G16b按2026-11-11用户决定记DEFERRED-user，未验证且不记PASS。本任务不提前package/install/archive。
