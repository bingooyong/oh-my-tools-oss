# PORT-04 实施计划

## 进入条件

- [x] 最终父计划得到实施批准；核验当前前置 PORT-03 的实际验收。
- [x] 阅读本子任务三份文档、父prd/design/ui-design/acceptance和curated jsonl；核对dirty基线。
- [x] 用户完整Ports目标已授权实施，主会话已按依赖启动并完成本阶段Core实现。

## 切片

- [x] 04.1 复用native BSD/path读取实现通用IdentityProviding，提取最小公共底层并回归dsh。
- [x] 04.2 详情按需与独立权限错误、身份缓存；原生参数buffer限制64KiB，仅读取argc头并发布隐藏标记，不解析/发布argv或环境字符串。
- [x] 04.3 argc头受限读取与全部参数值默认隐藏与可打开目录/明确loopback协议目标验证。

每次约1–5个实现文件及必要测试；更多则拆子切片再派发。实现/check默认Trellis子代理，主会话串行运行Swift构建避免共享缓存竞态；各代理不覆盖他人文件。

## 验证

实际测试：ProcessDetailsTests, ProcessArgumentPrivacyTests, DshLifecycleTests。测试发现与实际结果见证据；不用零测试记录代替通过。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter 'Port|Lsof|SafeProcessTerminator|ProcessDetails|KnownService|DshLifecycle'
```

已执行定向及最新全量Core回归，实际证据和源码/用例映射见本任务prd.md与父acceptance.md。四组合及原生交互属于模块门禁；没有据此标记G16通过或开始交付。
