# DP-00 技术设计

## 模块与边界

只读探测在单独有超时的命令中执行；tmux 无 server 与工具缺失是有效观察。不得读取 env、密钥文件或输出完整进程 argv。补丁仅审阅必要结构，不复制业务值。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `docs/mac-devpilot/planning/baseline.md`
- `docs/mac-devpilot/planning/evidence/DP-00/`

## 依赖与失败语义

前置：无。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

只保留已脱敏的审计文档；没有运行态变更可回滚。不得为补齐证据执行真实服务动作。
