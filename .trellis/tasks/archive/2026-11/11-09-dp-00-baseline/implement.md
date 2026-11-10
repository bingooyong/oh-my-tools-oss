# DP-00 执行计划

## 进入条件

- [x] 已核验前置任务：无。
- [x] 阅读本任务 prd/design 与 implement/check JSONL；核对当前 dirty worktree。
- [x] 2026-11-09 用户已明确要求 “review and start”，进入 DP-00 只读实施。

## 最小实施切片

- [x] **00.1**（目标 S/M，单次约 1–5 个实现文件及相关测试）：采集 OS、架构、Xcode/Swift、工具路径和版本；每条命令独立记录退出码。
- [x] **00.2**（目标 S/M，单次约 1–5 个实现文件及相关测试）：只读审阅 dsh package.json 的 dev:web 调用链、pnpm/Node 配置与补丁结构；验证外层双引号中 PWD 提前展开的纯字符串实验。
- [x] **00.3**（目标 S/M，单次约 1–5 个实现文件及相关测试）：只读采集 Colima profiles、tmux session 标识和 TCP LISTEN；提交脱敏 baseline 与风险清单。

每个切片先落必要的负向/回归测试，再写最小实现；若超过约 5 个实现文件或独立验收结果超过 3 项，先在本任务下拆分可验证小任务。不得一次性把整项交给实现代理。

## 验证方法

以下是**拟执行命令**，本轮未执行。脚本入口、Scheme 和测试类过滤名由 DP-01/对应实现任务建立并核验，不得把 0 tests 当通过。
DP-01 的构建命令需覆盖 Debug/Release × arm64/x86_64 四组合；测试只能在实际可运行架构上执行，交叉编译不等于 Intel 实机测试。

```sh
sw_vers
uname -m
xcodebuild -version
swift --version
command -v colima tmux pnpm
colima version
tmux -V
pnpm --version
colima list --json
tmux list-sessions -F "#{session_id} #{session_name}"
lsof -nP -iTCP -sTCP:LISTEN -Fpcun
```

针对每条验收记录 command、UTC、OS/arch/Xcode/CLI 版本、exitCode、摘要、源码行和脱敏证据路径。
真实 start/stop 的授权门禁与隔离测试分开；缺失必需条件为 BLOCKED，失败为 FAIL。

## 完成与回滚

- [x] Given/When/Then 全部有证据；检查 G-09, G-12 对应项。
- [x] 写入 `apps/mac-devpilot/docs/TRACEABILITY.md`（DP-00 使用 planning/baseline.md），并完成独立复核。子任务仅验收本阶段证据贡献；完整 Gate 由 DP-09 聚合，不能要求未来模块先通过。
- [x] 只保留已脱敏的审计文档；没有运行态变更可回滚。不得为补齐证据执行真实服务动作。
- [x] 只处理本任务改动；不得批量撤回或提交其他工作树内容。

实际执行结果见 planning/baseline.md 与 evidence/DP-00；产品构建说明仅为后续任务说明。
