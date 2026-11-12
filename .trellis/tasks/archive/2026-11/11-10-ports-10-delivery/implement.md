# PORT-10 实施计划

## 进入条件

- [x] 用户完整Ports目标已授权实施与本地交付；主会话仍需核验前置PORT-09最终aggregate，当前必需G01–G08/G09a/G10–G15/G16a全PASS。
- [x] 阅读本子任务三份文档、父prd/design/ui-design/acceptance和curated jsonl；核对dirty基线。
- [x] 任务仍planning时不得改产品；由主会话按依赖运行start。

## 切片

- [x] 10.1 冻结验收摘要和版本说明，构建universal并校验签名/许可/哈希。
- [x] 10.2 准备稳定Applications安装及回退；实施批准须覆盖当时的本地交付范围，核对现有自启设置。
- [x] 10.3 必需Ports门禁全部PASS且实际交付后更新HANDOFF/traceability/evidence并归档本模块；原通用Runner/YAML产品任务的未完状态另保留，不能拿此条豁免Ports G16a。G16b仅依据2026-11-11用户“暂时不需要”旁白的明确决定记DEFERRED-user，不记PASS。

每次约1–5个实现文件及必要测试；更多则拆子切片再派发。实现/check默认Trellis子代理，主会话串行运行Swift构建避免共享缓存竞态；各代理不覆盖他人文件。

## 验证

预期测试：bundle/helper smoke, universal package verification。新增测试名仅为计划，实施后必须确认实际发现数>0。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter 'Port|Lsof|SafeProcessTerminator|ProcessDetails'
```

复用父implement.md的全量/四组合/native harness门禁；尚不存在的integration/ports入口不写成已可用命令。本轮复用已冻结的393/38与四组合记录，并完成Release universal构建及安装包/helper核验，结果见delivery.json。完成后更新父矩阵和实际证据，未知平台能力不当作PASS。
