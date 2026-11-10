# DP-05 验证回归修复

DP-05 验证中发现两个可复现问题，独立拆为子任务，避免扩大授权/tmux 核心切片。

## 验收

- [x] 正常执行完全排空返回时，重复执行不累积 pipe FD；超时/取消/继承管道仍有界。
- [x] 文件 URL 中编码 NUL 被拒绝；字面百分号名 `%2500` 不误拒绝。
- [x] 全量 Core、warnings-as-errors、严格格式与 App/Runner 编译通过；独立复核无剩余阻断问题。

## 范围

仅 ProcessExecutor.swift、PathResolver.swift 及对应测试；不操作真实服务、用户 App 或凭据。证据归父任务 DP-05；不改变 DP-05 尚缺 IPC/持久所有权的事实。

验证：父任务 DP-05 verification.json，最终 100 tests/9 suites、四组合构建与独立复核通过。
