# Mac DevPilot 安全合同（规划）

来源：PRD/SDD §2.4～2.6、§4.6～4.9、§7，以及执行提示词 §1。属于每个 DP 任务的完成条件，不是本机安全审计结果。

## 执行与权限

- 应用仅本机当前用户运行，不提权、不读取凭据文件、不自动安装工具。
- **ADR-HOSTS-01（窄范围例外 — 仅限 SwitchHosts `/etc/hosts` 写入）**：上述“不提权”原则的**唯一**例外是原生 Hosts 管理功能（详见 [hosts-manager.md](../../../.trellis/spec/mac-devpilot/native/hosts-manager.md)）。仅当用户在 `SettingsWindowController` 的 `.hosts` 面板中通过 `ConfirmationArbiterStore` 显式按钮确认 Unified Diff（屏蔽 Return 键）后，才允许通过交互式系统管理员授权框（常量 stdin `/usr/bin/osascript`、`on run argv`、零动态插值）执行单次原子 `/etc/hosts` 替换与可选 `/usr/bin/killall -HUP mDNSResponder`。以下做法**明确禁止**：修改 `sudoers`、缓存或保存管理员密码、任意命令执行器（如 `/bin/sh -c` `cmd_runner`）、Wave 1 常驻 LaunchDaemon、以及直接从 `MenuBarExtra` 触发提权。其余全部模块与能力仍严格遵守“不提权”。
- 任何 YAML、路径、参数、环境覆盖和日志内容均按不可信数据处理。
- `CommandSpec` 只提供 executableURL、argv、cwd、environmentDelta、timeout 和 outputLimit；无字符串 Shell 模板、eval 或 P0 Shell 后备。
- ToolLocator 校验真实路径与执行权限；参数长度、路径、token 和允许能力由 CommandPolicy 校验。
- `${HOME}` 与 `${workingDirectory}` 仅在指定路径字段解析；其他参数按字面值处理或按 schema 拒绝，不执行插值。
- App → tmux → Runner → pnpm 是四个边界。tmux 本身可能解释命令，必须验证目标版本的多 argv 行为；外层 `Process.arguments` 安全不能替代内层验证。

## 所有权与生命周期

- 所有权由应用启动记录和实时身份共同证明：operationID、serviceID、精确 sessionID/name、realpath cwd、runner path、PID、进程启动时间、UID、端口和父子关系证据。
- 同名 session、相同端口、旧 state.json、单一健康 HTTP 响应都不是充分证据。
- 记录由用户私有权限目录原子写入；Runner 读取已校验且与当前授权摘要绑定的结构化请求。
- App 重启先只读协调；不重放旧动作、不自动启动。Quit 默认保留受管 tmux 服务和 Colima。
- 超时区分 CLI 子进程和服务健康；取消仅针对持有的进程，随后复探。禁止递归杀未知后代。
- Stop 结束后检查 session、port、HTTP；残留、身份不明、重生分别显示，不虚报 Stopped。

## 结束进程

1. 扫描并展示完整身份及所有受影响端口；受管服务优先 Stop Service。
2. 用户确认 SIGTERM，确认凭据绑定精确 identity 与本次请求。
3. 发信号前重新核对 PID、UID、启动时间、可执行路径和端口归属；有任何变化即拒绝。
4. 等待可配置宽限期，再查询是否释放或重生。
5. 默认 `enableForceKill=false`。开启后，SIGKILL 仍需新的独立确认以及重新核验。

不同 UID、系统关键对象、当前 App、权限不足或身份不完整均拒绝。`requireConfirmationForTerminate=false` 是非法配置，不能绕过确认。TOCTOU 不能宣称被彻底消除；记录残余竞态及保守拒绝策略。

## 配置、健康与日志

- 解析、导入、热更新、恢复默认值均不能执行服务；改动 executable/argv/env/cwd 后原信任失效。
- 未知 schemaVersion 保留原字节并只读；无效配置保留最后可用快照与原文件，不擅自重置。
- 持久化通过验证、备份和同卷原子替换；目录当前用户私有。符号链接/目录替换风险必须测试。
- health 只允许 loopback HTTP/HTTPS；解析后目标、DNS 变化和每跳重定向均须受约束，不能跟随到远端。设置超时和响应大小上限。
- stdout/stderr 持续消费，UI 合计默认 1 MiB/operation，截断后继续排空；磁盘日志轮转。
- 不记录真实 token、cookie、API key、敏感 env 或 URI query；诊断导出先脱敏并提供预览。测试只用合成值。

## 开发与测试隔离

- DP-00 只读：不启动 dsh、不 start/stop Colima、不 kill/tmux kill-*、不 sudo、不绑定真实 3080。
- 单元测试使用 fake executor、clock、port inspector 和 signal sender。
- 集成使用临时目录、`tmux -L devpilot-it-<unique>`、测试创建的进程及动态 loopback 端口。
- “3080 被外部占用”通过 fake 3080 记录或配置化动态端口替身验证；禁止借用用户真实 listener。
- 清理依据测试创建记录和实时指纹，只结束精确测试资源，禁用 `tmux kill-server`。
- 目标 Mac 真实 start/stop 需要另行明确授权；缺少授权记录为 BLOCKED，不自行改变服务状态。
- 不改 deepseek-harness 源码/依赖以迎合应用，不推送、不打 tag、不上传 DMG 或公证材料。

## 复核清单

检查实现必须给出 G-03～G-08、G-10 的负向测试及真实源码位置；只搜索禁止词或只看“测试全绿”不构成安全证明。清理步骤也必须通过相同所有权检查。

授权与各动作的必要证据以 ADR-002 的 LaunchAuthorization/OwnershipVerdict 合同为准；不是要求每次停止都必须存在健康 HTTP/监听端口。已证明的 Runner 与身份不明的残留后代分开处理。
