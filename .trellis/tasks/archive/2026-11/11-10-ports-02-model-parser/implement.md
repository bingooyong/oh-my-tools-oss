# PORT-02 实施计划

## 进入条件

- [x] 最终父计划得到实施批准；核验当前前置 PORT-01 的实际验收。
- [x] 阅读本子任务三份文档、父prd/design/ui-design/acceptance和curated jsonl；核对dirty基线。
- [x] 用户完整Ports目标已授权实施，主会话已按依赖启动并完成本阶段Core实现。

## 切片

- [x] 02.1 按父research/contracts.md §A实现已冻结rich DTO和legacy adapter；旧Codable保持原样，增加兼容fixture与消费者映射测试。
- [x] 02.2 按文档构造byte fixture状态机与解析器负向测试。
- [x] 02.3 测试创建有限IPv4/IPv6监听与ESTABLISHED连接，验证lsof4.91候选argv及exit1空结果；记录合成实录。

每次约1–5个实现文件及必要测试；更多则拆子切片再派发。实现/check默认Trellis子代理，主会话串行运行Swift构建避免共享缓存竞态；各代理不覆盖他人文件。

## 验证

实际测试：LsofListenerParserTests, PortInventoryModelsTests。测试发现与实际结果见证据；不用零测试记录代替通过。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter 'Port|Lsof|SafeProcessTerminator|ProcessDetails|KnownService|DshLifecycle'
```

已执行定向及最新全量Core回归，实际证据和源码/用例映射见本任务prd.md与父acceptance.md。四组合及原生交互属于模块门禁；没有据此标记G16通过或开始交付。
