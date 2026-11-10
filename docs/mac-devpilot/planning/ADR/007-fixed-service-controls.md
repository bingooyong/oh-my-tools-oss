# ADR-007：已知服务启停与本机偏好

2026-11-10，用户明确要求Colima/dsh启停、可用设置、登录/服务自启、显示组件，并批准规划实现与安装。

## 决策

本轮新增固定dsh模板控制器，不将任意service argv或导入YAML交给tmux，也不扩展metadata-only Runner。模板只允许已保存目录和skip-build布尔值，所有执行工具来自已知绝对路径并检查身份，tmux所有动态参数拒绝命令/format元字符。多参数执行固定`/usr/bin/env -i`并传入最小受控环境，省略PNPM_HOME，强制npm_config_verify_deps_before_run=false，固定pnpm run dev:web与patch派生路径。

这是App自身执行已知命令的授权路径，不建立可离线重放的请求文件，不提供通用Runner执行接口。ADR-003和DP-05/08的通用Runner IPC/配置导入信任要求保持待办，不由这个切片声称完成；禁止将有限模板扩大成任意命令。

停止操作是用户明确确认的会话控制，并非依据名称认领所有权。prepare绑定default server、session/pane身份、UID/启动时间/cwd/前台组、监听者及祖先；仅允许未attached、未共享的一窗口一pane，30秒内确认并重新核验。使用固定pane目标的C-c，交给dsh源码已有终端SIGINT清理流程，随后有界复探。禁止PID列表/进程组信号、kill-server、端口强杀；退出失败如实显示，不自动KILL。残留会话仅在同一pane已死且监听消失时清理。

设置是已知服务的本机偏好，不接管YAML导入。组件显示和随App启动独立，默认只显示、默认不自启。系统登录状态使用SMAppService.mainApp，用户开关才触发注册，系统待批准或签名失败真实展示。保存目录/隐藏组件不触发启动；App启动最多执行一次opt-in服务启动。

## 兼容与验证

保留旧工作目录键、图标菜单、状态/HEAD探测、退出不停止服务。Colima启停复用已有adapter和coordinator。设置窗口由AppKit controller持有并显式激活、可关闭重开。

测试使用隔离tmux/socket/动态端口/fake配置；不得停止用户现有dshweb/3080或Colima，不注册真实登录项。完整本轮验证后按用户要求安装稳定路径并运行，保留回退包。通用DP05/06/08验收仍单独追踪。
