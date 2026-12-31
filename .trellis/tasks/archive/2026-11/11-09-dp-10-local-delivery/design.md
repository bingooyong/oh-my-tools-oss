# DP-10 技术设计

## 模块与边界

DP-10.1/10.2 为本地交付；10.3 为条件发布，不阻塞本地包单独交付结论，但若宣称正式分发则必须全部通过。DMG 不等于已公证。

统一架构与接口契约见父任务 `design.md`、`docs/mac-devpilot/planning/SECURITY.md` 及 ADR。
以下均为**未来产物路径**，不代表文件已存在：

- `apps/mac-devpilot/build/MacDevPilot.app`
- `apps/mac-devpilot/scripts/build-app.sh`
- `apps/mac-devpilot/scripts/package.sh`
- `apps/mac-devpilot/README.md`
- `apps/mac-devpilot/docs/DELIVERY.md`

## 依赖与失败语义

前置：DP-09。同任务小步骤按顺序完成；每次交付仅覆盖一个验收切片。
查询失败保留 Unknown/部分可见；命令退出码不替代运行状态。取消不等于已停止服务。

## 回滚策略

保留上一版本 .app 与兼容配置备份；仅更换本地包，不删除用户数据或真实服务。
