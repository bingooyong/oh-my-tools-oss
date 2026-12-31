# DP-09 技术设计

## 模块与边界

自动化、只读 Mac 探测、授权真实生命周期测试分开报告；自动化通过不能代替真实操作验证。性能目标非承诺：p95 首屏 <250ms、扫描 <2s、CPU <2%、10min 稳态内存 <120MB。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `apps/mac-devpilot/docs/ACCEPTANCE.md`
- `apps/mac-devpilot/docs/TRACEABILITY.md`
- `apps/mac-devpilot/docs/evidence/`
- `apps/mac-devpilot/Tests/IntegrationTests/`
- `apps/mac-devpilot/Tests/UITests/`

## 依赖与失败语义

前置：DP-04, DP-05, DP-06, DP-07, DP-08。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

将失败能力降为禁用/只读，保留证据与复现 fixture；清理只限测试自有资源，不掩盖失败或绕过 Gate。
