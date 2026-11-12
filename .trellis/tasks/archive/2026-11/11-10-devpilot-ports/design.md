# Ports 技术设计

状态：设计合同已按本文实施，PORT-09当前范围验收聚合已独立核对完成；原生菜单/键盘/视觉已有实际证据，VoiceOver按2026-11-11用户决定延期，尚未交付。需求见prd.md；视觉见ui-design.md；官方与本地依据见research两份审计。本文保留设计时的逻辑名称；实际类型/入口及验证映射以native/ports.md和acceptance.md为准。

## 1. 复用边界

保持Swift6/macOS14+、SwiftUI/AppKit和Combine，复用ProcessExecuting/CommandPolicy/ToolLocator/ControlledEnvironment。绝对路径lsof、参数数组、3秒默认超时与2MiB上限，无shell/sudo/自动依赖。

沿用ServiceContracts.swift已有ProcessIdentity/PortListener/PortInspection/PortInspecting/IdentityProviding/ConfirmationProof/SignalAction。不能复制来源中同名且可空的ProcessIdentity；缺身份以独立partial metadata表达。现有public Codable的PortListener/PortInspection保持字段和解码语义不变；新增PortSocketObservation与PortScanSnapshot承载更丰富数据，通过显式legacy adapter转换。NativeProcessInspector底层读取可小范围提取，dsh的terminal/group/路径限制保持独立。

现有ProcessExecutor的SIGTERM只清理自己持有的命令子进程，不是任意监听者终止API。一般进程动作只有DP-06拥有。复用DiagnosticRedactor与OperationJournal私有存储/轮转，扩展真实typed端口事件；不把JSON塞stdout或伪造serviceID。

没有现成ServiceRegistry，新增固定已知服务关联/动作路由即可；不建插件注册框架。dsh生产接口是DshLifecycleManaging，Colima是ColimaMaintaining；不能假定存在ServiceAdapter.stop()。

## 2. 数据流与同源状态

```mermaid
flowchart TD
  UI[原生服务/端口菜单] --> VM[PortsViewModel]
  VM --> Inventory[共享PortInventoryService actor]
  Monitor[dsh监听与冲突检查] --> Inventory
  Inventory --> Scanner[受控lsof扫描器]
  VM --> Details[按需身份/详情]
  VM --> Resolve[只读服务关联]
  Resolve --> Proof[dsh实时会话/父链核验]
  VM --> Router[确认与动作路由]
  Router --> Existing[既有dsh准备/确认Stop]
  Router --> Safe[DP-06安全终止]
  Safe --> Inventory
  Safe --> Details
  Safe --> Audit[私有结构化审计]
```

App coordinator组合一个inventory及同一组service controllers；端口展示、dsh端口状态、Start冲突与动作后复探共享scanner合同。tmux/HTTP仍是独立带时间证据，不把HTTP401并入归属。

展示用immutable snapshot可缓存；动作前强制fresh，snapshotID/generation/scope/observedAt随结果传播。单飞按scope合并，局部port/target结果不能替换全局库存或让未查询行消失。共享task内先发布快照再完成，旧generation不得覆盖新结果。

可见页面持有刷新需求，默认打开即查、每10秒；隐藏停止周期。最后一个查询消费者取消才取消该请求，动作持有的fresh查询不能被切Tab取消；已确认动作有独立生命周期。快速重开若遇已取消任务需重试，不把取消当成功。

dsh启动保持最终fresh session/port preflight，外部占3080显示冲突和详情导航；Unknown拒绝执行。扫描不保留端口，绑定仍可竞争失败，不自动清占用者。

## 3. 领域及接口合同

| 概念 | 拟合同 |
| --- | --- |
| 完整身份 | ProcessIdentity保持非可空PID/UID/start/executable；native proof另持精确sec/usec与真实/有效UID，展示Date不能独自决定信号 |
| socket记录 | 新增PortSocketObservation保留PID、FD、地址、port、family、protocol、TCP state、command、numericUID及可选完整身份；旧PortListener不改schema |
| 列表行 | 同一出生身份+port汇总IPv4/IPv6/多FD但保留明细；不同PID或同PID新身份不合并；未知birth只在当前snapshot内稳定 |
| scan | transport、parse completeness、coverage独立，ready/partial/failed/cancelled+issues+generation+timestamp；ready仅是可见范围正常 |
| 归属 | service association、launch ownership、UID关系、protection、available action分开；currentUser不表示App创建 |
| 详情 | 完整identity为缓存键，路径/cwd/argv权限独立；PID换代使旧响应失效 |
| confirmation | UI只持展示DTO，真实授权在controller私有one-use proof中；绑定全部socket集合/action/config/policy/expiry |
| outcome | targetExited与listenersReleased分开；新身份占原端点为reoccupied，复探不完整为unverified |

冻结的逻辑接口：`ListenerScanning.scan(scope:) async -> ListenerScanResult`（不含inventory generation）、`PortInventoryService.snapshot(refresh:scope:) async -> PortScanSnapshot`、`ProcessDetailsProviding.details(identity:) async -> ProcessDetailsResult`、`KnownServiceResolving.resolve(snapshot:configuration:) async -> ServiceAssociationResult`、`SafeProcessTerminating.prepare(target:) / confirm(planID:)`。完整字段、legacy adapter和消费者映射见research/contracts.md；PORT-02实施这个选择，不能再在扩展旧DTO/新wrapper之间自行取舍。

旧PortInspecting适配器保留PID/FD/address/port/identity，显式丢弃新增family/name等展示字段；只有无issue且可见范围ready才error=nil，其余映射typed错误。新inventory、UI、冲突、DP-06直接用rich snapshot，不能通过legacy adapter授权。PortInspection.isComplete只是查询成功，不升级为系统全知。确认使用socket语义集合与FD/birth，防新增监听或FD复用改变影响面。

## 4. Scanner与parser

候选：`/usr/sbin/lsof` + `["-nP", "+c", "0", "-iTCP", "-sTCP:LISTEN", "-Ts", "-F0pcuftPnT"]`。字段和exit1空输出必须由PORT-02的有限自有监听fixture验证后冻结；目前只有官方文档研究。

- p/u/c是进程级，f/t/P/n/repeated T是文件级；NUL结束字段但LF结束set。用有界byte状态机，不按人类表格空格切分。
- 仅TCP与ST=LISTEN进入列表；保留FD，family不靠wildcard猜测，IPv6 bracket/zone不能简单split冒号。unknown optional字段可跳过，关键缺失/冲突/非法/未终止记录明确issue。
- PID/port/UID校验上限，跨process/file set不能借用上一记录；非LISTEN/箭头远端地址拒绝。输入超限和最后半记录不作为完整监听证据。
- exit0+完整合法记录+无诊断可ready；usable+warning/partial为partial；timeout、坏数据或工具故障failed；exact exit1/双流空只有该版本fixture证实后才表示“当前可见范围未发现”。
- 不用-w隐藏诊断；raw stderr只在parser内存，UI保留typed原因/脱敏摘要。永不虚构隐藏进程数量，不保证root/SIP不可见对象不存在。
- 冲突按地址重叠判定IPv4/IPv6/wildcard，dual-stack是否覆盖不明时保守unknown/conflict。权限不完整不能作释放成功或动作授权。
- 不每次对每行运行ps/cwd；身份只在必要归属/详情/动作时有限查询。缓存本地过滤目标5000行p95<300ms。

## 5. 详情、隐私及打开动作

按用户选中/展开才查询PID，前后比对identity；读取受bytes/argument count/time限制，缺cwd仍可展示其他字段。argv不可成为身份或可执行配方；环境不展示、不保存，若backend返回包含环境的blob只解析argc界内且立即丢弃其余。

所有未明确允许公开的参数值默认隐藏，不能只靠token关键字猜。敏感键/URI query/userinfo/不明长值脱敏；解析、bounds或脱敏无法保证就显示“参数已隐藏/不可用”。raw argv在进入Published/cache/journal前截断或抹除；折叠视图不是隐私保护。不提供原始秘密查看/导出。

复制port/PID/已脱敏文本。目录打开前复核本地可访问目录，用NSWorkspace。Web必须有明确协议和已验证loopback HTTP目标，不因80/443/node猜协议，不用wildcard直接拼URL，不携token/query/userinfo。当前外部dsh不得因401打开token网页；unknown协议禁用。

## 6. 服务关联、状态与动作路由

独立只读核验复用DshLifecycleController内部verifiedSnapshot逻辑但不调用prepareStop、不清空pending、不创建确认。精确server/session/pane、UID/birth/cwd、前台组与listener父链同时成立才关联“dsh · 外部核验”；true managed需要未来持久启动记录+实时proof。

PORT-05将monitor和preflight接入同源inventory，保持三维session/TCP/HTTP不被合成假健康。相同3080+另一个node为conflict；tmux存在但无listener不得冒称dsh运行。

真服务Stop只用同controller和shared operation state：prepareStop→同面板确认→stop→复探。关联不明、服务操作中、容器/虚拟机代理候选均不能掉到通用TERM/KILL。Colima卡片启停继续可用，但一期没有host-port→container/VM证明，不能为清代理端口停止VM。

筛选“关联服务”并显示外部/托管子徽标，避免“已管理”误导。隐藏服务组件不解除路由保护或改变inventory证据。

## 7. DP-06安全终止和审计

`selected → fresh identity+all target sockets → policy → 30秒确认 → consume once → revalidate → append intent → cancellation check → second fresh revalidation → one SIGTERM → bounded wait/rescan → result audit`

- 同一完整target identity有一把操作锁。拒绝PID<=1、App/自身祖先、真实或有效UID不同/setuid、关键系统路径/服务、身份/查询不完整、关联服务/容器候选。不能只凭可伪造进程名允许。
- 显示目标PID所有监听端点，包括被搜索/收藏/族筛选隐藏的端口。一个PID一个操作，不按port批量；同port多PID必须分别选定。
- proof在controller私有内存；UI伪造DTO/重放/过期/取消/App重启无效。config/policy/association/birth/UID/path/socket变化失效；新端口出现需重做确认。
- intent写入是await边界，之后必须再次fresh查询目标/关联/端点/策略，并在最终native identity check与同步正PID signal之间不再await或actor hop。写后核验失败记录同operation的no-signal结果，不发送。正PID一次SIGTERM；宽限默认5秒。取消等待不表示撤销信号，不再重复发送；后续只读状态可继续验证结果。
- 目标退出与原端点空闲分开；respawn同端点新PID报告仍占用，不报告released。fresh复探partial则unverified，无强杀兜底。
- typed审计必需timestamp/action/ports/pid/identityDigest/associationID/outcome/reason/durationMs。复用OperationJournal私有0700/0600、FD相对写入/轮转；拓展event兼容老记录。意图事件完整append失败拒绝信号；结果写失败明确动作已执行但审计失败，不重试信号。此处append成功指现有journal完成整条write并返回，无fsync/F_FULLFSYNC或断电持久性承诺，不把它称crash-durable。
- 服务路由Stop同样必须审计：shared action router持有外层proof，绑定显示的完整socket集合、association/config和内层DshStopConfirmation。发送typed意图后复核外层proof，再调用原controller，由其独立重验tmux proof并执行。意图失败零service action，拒绝/结果各有typed事件；只有router是审计owner，不能重复记成功或通用TERM兜底。tmux客户端spawn仍有非原子竞态，明确记录。
- force默认关且能力未证明时不可用，即使用户配置true。macOS14没有本轮建立的公开出生身份原子signal能力；新版SDK proc_signal_with_audittoken存在不等于最低版本可用，也没有已验证任意进程可信token获取。禁私有proc数字常量和proc_terminate（可能自行选KILL）。
- 后续开放force必须平台runtime/version/token/身份连续性与对抗测试均通过，且TERM失败后才显示独立二次确认。确认不是原子身份保证。PORT-G09a（不自动升级及能力不足零KILL）为必需PASS；PORT-G09b仅在能力存在且拟交付时必需PASS，否则明确N/A-unsupported并禁用force，不宣称force成功测试通过。
- 普通POSIX TERM仍存在check-to-signal剩余竞态；复核缩短窗口，不宣称完全消除。

## 8. 偏好、兼容与日志策略

复用同一设置窗口及UserDefaults注入，新增单一`devpilot.ports.preferences` Data(JSON)键，schemaVersion=1；不修改maintenance version/旧dsh键或YAML schema。具体envelope、strict类型、内嵌原值备份及显式恢复顺序见research/contracts.md。未知version/坏类型/oversize加载零写入、危险动作关闭；显式恢复用一个新envelope同时包含默认设置和原值备份，不做跨两个UserDefaults键的伪原子迁移。

用户明确普通进程默认只读。默认：enabled=true、refreshOnOpen=true、interval10s（5–60）、timeout3s（1–10）、showSystem/showIPv6/showLoopback=true、enableTermination=false、allowForceKill=false、favorites=[]、protectedPorts=[]、filter=all、showAssociatedFirst=true。来源示例enableTermination=true由用户选择覆盖；服务卡片原有启停不受影响。保护端口只收紧策略，不可解除系统保护。

所有偏好变更不执行服务或发信号。Ports关闭/隐藏只停周期读取，不停止进程；已确认动作继续。收藏保存port而非PID/ownership，未监听中性；变化提示只来自两次有效快照，首次/partial不报故障，无后台通知授权/遥测。

基础审计是P0，不能因路线图写V1.1而延期。默认1MiB×3轮转，增加有界保留7天/3MiB配置建议及上下限；保留策略仅清journal自有文件。原始命令/环境不入磁盘，typed事件不借stdout封装。

## 9. 原生兼容与验证

见ui-design.md：服务页350pt，端口页400pt、最大560pt滚动内容，保留纯图标标签。详情在同面板导航，确认在同window overlay，复用当前dirty NSButton修复；不新开alert抢点击。

现有四个dirty路径hash见research/preserved-worktree.json，本轮不改。通用scanner接线需回归dsh环境、Stop、预检查、登录/自启、偏好与所有隐藏状态。Production UITest仍不能启动真实App；新增fake-backed真实menu harness。截图只证明外观，visible/key只证明窗口，hit test/键盘/视觉分别取证（G16a）；VoiceOver单列G16b，按用户决定DEFERRED-user，不将其他证据替代其验证。

## 10. 调度、交付与回退

PORT-02/03先只读；PORT-04/05可并行，PORT-08在02后可并行；DP-06依赖详情/服务路由/策略，UI完整接线等安全控制后，最后09验收/10本地交付；G01–G08/G09a/G10–G15/G16a所有必需门禁PASS才允许package/install/archive；菜单/键盘/视觉缺证仍阻塞。G16b仅因2026-11-11用户明确“暂时不需要”而延期，记DEFERRED-user而非PASS。一个owner改Xcode共享文件，主会话串行Swift构建。

回退可隐藏Ports/关闭通用终止、保留只读和旧服务，不清理用户进程/数据。安装前验包并保留旧包，既有autoStart开启时不能把生产重启当无副作用测试。无新依赖、root、远端发布；本模块不补签完整Runner/DP-05/08产品门禁。
