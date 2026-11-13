# DeepSeek Harness 启停验收

## 结果

本任务验收通过。已安装 `/Applications/MacDevPilot.app`；最后一次经实际 App 启动成功，监听 PID 55612 连续运行超过128秒，3080匿名HEAD返回401。最终保留服务运行。完整脱敏证据：`apps/mac-devpilot/docs/evidence/DshLifecycle/verification.json`。

## 实际 App 验收

操作面为已安装 App 的设置→服务→DeepSeek Harness。按钮由 CUA 实际点击，独立只读 CLI 只记录会话/PID/端口/匿名HEAD，未读取token、浏览器凭据、业务日志、tmux输出或profile。

| 项目 | 实际结果 |
| --- | --- |
| 未信任启动引导 | 菜单保留“启动…”并按服务ID打开设置；合成原生回归覆盖无隐式信任/启动 |
| 审核及信任配置 | 实际点击信任，保存本地记录，没有隐式启动 |
| 修复版启动 | 显示“服务已启动”；pane53009、监听53193、HTTP401 |
| 停止→取消 | 原pane/监听PID保持、HTTP401继续响应 |
| 停止→停止服务 | 显示“服务已停止”；会话及3080监听消失 |
| 正常退出、重新打开 | App完全退出；重开后信任保留，自启关闭，服务仍停止 |
| 重开后再次启动 | 显示“服务已启动”；pane55419、监听55612、HTTP401 |
| 持续运行 | 监听进程运行128秒后仍响应；刷新显示服务已启动/需要认证 |
| 用户状态保持 | 全部偏好与验收前一致，config/last-good与信任后文件一致；本次只新增明确确认的dsh信任 |
| 安装包 | App/helper双架构及签名、只读DMG挂载、完整bundle/payload匹配通过 |

HTTP401表示服务已响应并要求认证，不等同于200–399健康检查通过。配置标准与服务停止资格没有因为401被放宽。

## 故障与修复证据

首个入口候选的第一次Start/Cancel/Stop成功，App重开后的Start实际启动服务但误报失败。后续诊断依次观察到unsafeSession、unsafeStartFinalRecheck、identityChanged。保留全部失败轮次，不将其计为PASS。

原因是首次监听出现后立即进行完整多次进程核验，正常启动期间的最终快照变化提前终止等待。确定性group/socket变化回归在旧实现失败，在修复后通过。修复只在初始完整策略核验通过后，对限定的最终观测变化重新获取整份证明；辅助进程消失还需独立退出证据。绑定初始pane/server/root出生身份、原始超时、一次创建；完整证明才能成功。原有Stop、错误身份、未知可见性拒绝不变。临时公开阶段诊断枚举已删除。

## 自动检查

- 全量Core：516 tests /49 suites，Swift6 warnings-as-errors PASS。
- 随后补充真实有限子进程测试：NativeProcessInspectorTests 4 tests /1 suite PASS。posix_spawn自有sleep、捕获真实身份、自然退出、hasExited、waitpid回收。产品源码未变化。
- 定向实现测试50/4，独立复核67/4 PASS；后者与全量有一次冗余运行，不重复计数。
- Debug/Release × arm64/x86_64构建 PASS。
- 原生设置Harness：50服务/15预览，目标ID导航、草稿/信任门禁、启停、确认取消、表面隔离、关闭/导航撤销 PASS。
- 严格Swift格式、Ruff、diff、Trellis上下文校验与独立完整差异/spec审查 PASS。

## P0/P1

无已确认未解决的P0/P1。本任务修复：启动入口缺失/目标不明确，以及启动期最终观测变化导致实际已运行却报失败。停止确认归属及迟到请求清理有回归覆盖。

## 验收范围和保留限制

- 实际安装版Settings按钮已点击；真实菜单栏图标/卡片命中没有在本轮重证。菜单路由由合成原生回归覆盖。
- Harness的SwiftUI动作是生产回调程序化调用；Stop确认使用真实NSButton，不把它描述为全部SwiftUI按钮自动点击。
- 新增原生测试最初强求可读取SZOMB失败；本机libproc在waitpid前已经返回ESRCH。调整为真实退出契约后通过，未宣称本机实测可读取SZOMB分支。
- 未重新启动整台Mac；验证的是已重启机器上的服务初始缺失及App正常退出/重开。Intel/macOS14运行、VoiceOver播报未测试。
- Colima、登录项和服务自启未改动。其他Smart Break/审计/原始DP任务保留自己的未完成验收范围。

## 产物与恢复

- DMG：`apps/mac-devpilot/build/DshLifecycleFinal-20261113/MacDevPilot-0.1.0-macos-universal.dmg`
- SHA256：`ba96a4536fd7c425366c81a95a756a62f2b45cdbe6e4b50402c273162deb9b55`
- 本地ad-hoc候选，无Developer ID公证；没有覆盖既有GitHub Release/tag。
- 私有回滚由`apps/mac-devpilot/build/dsh-lifecycle-stage.txt`指向，保留原App、偏好、配置及诊断候选；备份不提交。
