# DP-03 受控执行器、工具发现与诊断

## 目标

提供不经 Shell 的 CLI 执行能力、明确取消语义和有界脱敏输出。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：F-002, F-009, F-010(P0基础部分)。
- 前置依赖：DP-02。依赖验收完成后方可实施；父子链接不是执行排序。
- 贡献门禁证据：G-03, G-07, G-09, G-12。
- 既有核心用例：T-CONF-01。
- 本轮状态：completed；60 tests / 6 suites、四组合构建与独立复核通过，详见本任务 review.md 和 DP-03 verification.json。

## 可观察验收标准

- [x] **Given** 路径含空格、引号、Unicode、分号或命令替换文本；**When** 经执行器传给测试 helper；**Then** 原样参数或按策略拒绝，不创建攻击哨兵文件。
- [x] **Given** stdout/stderr 同时大量输出且子进程挂起；**When** 达到上限或 timeout；**Then** 双流不中断消费、不死锁、内存有界；只取消实际持有进程并复探服务。
- [x] **Given** 输出含合成 token/cookie/query；**When** 记录和导出诊断；**Then** 敏感值不落日志，截断标记、退出码和阶段仍可诊断。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。
