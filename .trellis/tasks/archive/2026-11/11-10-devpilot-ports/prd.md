# DevPilot 本地监听端口管理

## 目标与用户价值

在现有原生菜单栏App内查看、搜索和定位本机当前权限可见的TCP LISTEN端口；在精确身份核验和明确确认后结束允许操作的开发进程。可核验的dsh复用既有服务停止流程，端口清单与服务卡片共享监听证据。

## 来源与授权

用户指定 `/Users/example/Downloads/Oh-My-Tools-Ports-PRD-SDD-V1.0.md`；原文完整快照见 `research/source-prd-sdd-v1.0.md`。用户先明确确认“创建任务并规划”，随后在最终计划交付后以目标“完成 docs/mac-devpilot/PORTS-PLAN.md”授权实施。实施沿用默认只读；当前交付门禁按以下用户最新决定调整。

2026-11-11用户针对旁白播报明确回复“什么场景需要旁白播报？暂时不需要”。据此仅将VoiceOver延期：原PORT-G16拆为G16a（实际菜单/键盘/视觉，仍必需）和G16b（VoiceOver，DEFERRED-user）。G16b不记PASS，本次本地交付不以其为阻塞；其余需求和安全门禁不变。原始需求快照和规划复核保留历史要求。

## 规划开始时的已确认事实（历史基线）

| 事实 | 证据 |
| --- | --- |
| 原生Swift6/macOS14+，不属于Vue/Tauri App | `apps/mac-devpilot/Packages/DevPilotCore/Package.swift:1`；`MacDevPilot.xcodeproj/project.pbxproj:86` |
| 已有身份/监听/确认合同；没有ServiceRegistry或通用终止实现 | `ServiceContracts.swift:97,115,144,155`；详见research/repository-audit.md |
| dsh的当前Stop是外部会话核验，不是持久托管所有权 | `DshLifecycleController.swift:17,68,184`；prepareStop会生成/替换确认，不能用作扫描归属查询 |
| 现有配置来源为UserDefaults；YAML仓库尚未接入 | `MaintenancePreferences.swift:29,123`；旧DP-08仍待实施 |
| 菜单确认须位于同一面板，已有新修复不得回退到独立alert | 当前 `ServiceMenuView.swift:38,563,611` 与native/lifecycle-settings.md |
| 已有DP-06安全终止规划，应复用而不是新建第二套终止器 | `.trellis/tasks/11-09-dp-06-ports-safety/` |
| lsof4.91需明确FD/UID/族/状态/NUL记录；不能证明所有系统进程可见 | research/macos-listener-identity.md |
| 未建立macOS14公开的原子身份绑定强制信号能力 | 同上；新SDK声明不能代表最低系统运行能力 |

本地审计文件含完整repo-root路径和行号；上表缩写的Core文件均位于 `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/`。本轮开始时main上4个dirty文件的内容hash记录在research/preserved-worktree.json，规划不得修改其字节。

## 范围与优先级

一期分两个可验收里程碑，最终覆盖来源§1和PORT-01～12：

- **M1核心**：监听清单/搜索/详情、dsh关联与冲突、确认后SIGTERM、保护策略、部分可见/失败、必需结构化审计、基本持久化、原生交互和安全测试。
- **M2完整一期**：收藏/筛选/变化提示、刷新间隔等设置、日志保留策略、性能与全量验收、本地交付。P1先后排序不代表从本次规划删除。

解决来源路线矛盾：PORT-10的基础审计是P0，必须先于真实信号；不能等到V1.1才补。高级日志浏览器不在本轮。强制结束为条件能力，默认禁用且平台门禁未通过时不可用；一期正常结束不依赖其开放。

## 需求与可观察验收

以下PORT-xx为来源“用户故事”ID，实施阶段同名ID在dag.json另列，不混用。

| ID | 要求 | 验收行为 |
| --- | --- | --- |
| PORT-01 | 当前权限可见的TCP LISTEN列表 | 地址/port/PID/名称/族可见；ESTABLISHED不入列表；未知覆盖不称全机完整 |
| PORT-02 | 按端口/PID/进程名搜索 | 本地5000行合成数据过滤p95<300ms；无网络/每行进程查询 |
| PORT-03 | 详情与工程定位 | 按需读取cwd/路径/PPID/UID/birth，未知就说明；argv展开才读取且先脱敏/隐藏后发布 |
| PORT-04 | 确认后正常结束 | 全部受影响端口、精确身份和操作显示；30秒单次proof，发送前复查，一次SIGTERM、等待/复探，不把退出码当释放 |
| PORT-05 | 服务关联与停止 | dsh用实时会话+父链证据，标“dsh · 外部核验”；只有真实所有权才标管理；停止路由既有controller，零通用listener信号 |
| PORT-06 | 系统/他人/未知保护 | PID<=1/App/祖先/关键系统/真实或有效UID不符/不完整身份/候选服务不明均禁止；无提权、批量kill或force fallback |
| PORT-07 | 启动冲突诊断 | fake3080被外部占用时显示占用详情并拒绝Start；释放后需再次检查，绝不自动结束占用者 |
| PORT-08 | 手动与可见时刷新 | 默认打开即刷、可见10秒；可设置，隐藏停止周期；single-flight和generation防旧结果覆盖 |
| PORT-09 | 收藏/排序/变化提示 | 端口收藏持久化且不等于托管；未监听是中性状态；部分/首次快照不报下线 |
| PORT-10 | 本地审计 | 必需字段含时间/端点/PID/identityDigest/动作/结果/原因/耗时；发送前完整写入意图并再次复核，写入失败零信号；无raw argv/env/token |
| PORT-11 | 多监听者/双栈 | 同实例同port汇总保留FD/地址/族；不同PID独立；确认覆盖被UI筛掉的目标端口 |
| PORT-12 | 权限/扫描失败 | ready/partial/failed/cancelled分开；未知不画空闲，保留旧快照时显示过期；从未保证不可见进程数 |

## 关键产品边界

- 图标菜单栏不加名字；现有服务页保持紧凑，新增“服务 / 端口”页，Ports在360–420pt建议范围内采用400pt；同面板确认，设置沿用原生窗口。
- 关联、管理所有权、当前UID和保护状态分别表达。“我的进程”只代表当前用户，不代表由DevPilot启动。
- 配置在现有UserDefaults机制下新增版本化命名空间；不悄悄导入/改写示例YAML，不影响Colima/dsh显示、自启及登录项。无效执行设置保持原数据并回只读。
- 不推断HTTP协议，不把HTTP401当未监听。打开目录/URL仅使用验证后的本地目标；不收集token URL或业务日志。
- SIGKILL未验证平台能力时不可用，即使偏好请求开启也拒绝；后续开放须单独身份绑定、可用性和二次确认测试，不用私有SDK数字常量绕过。
- 用户已明确选择“默认只读，设置中开启后才能结束进程”；`enableTermination=false`。开启只显示逐次确认入口，身份复查/保护规则不变；现有服务卡片启停不受影响。

## 非范围

UDP、抓包、防火墙、远程扫描、root常驻、自动清端口、容器/VM端口归属控制、通用Runner/持久托管改造、任意shell配置、真实日志/token读取、原始argv导出、遥测、远端发布/公证。Docker/Colima宿主机代理只读提示，不能杀代理或停止整个VM来清端口。

## 验收与完成标准

- [x] acceptance.md的PORT-G01～G16及其分项有fresh证据或明确状态；没有证据的必需项BLOCKED，失败FAIL。本次本地交付必需PORT-G01–G08、G09a、G10–G15、G16a全部PASS；G09b为N/A-unsupported且force不可用；G16b按2026-11-11用户决定记DEFERRED-user，未验证且不记PASS。
- [x] 源需求12项逐条可追溯到任务、实现与测试；M1/M2范围不得静默缩减。
- [x] 严格Swift6/并发、Core全量、四组合构建、格式/脚本/plist/bundle通过；196tests历史结果不代替本轮验证。
- [x] 隔离真实TCP/helper/tmux；不启停用户Colima/dsh或操作真实3080，清理只管理本次创建的身份。
- [x] 独立fake App的G16a实际菜单hit test、键盘、浅深/长列表/空态/错误态与设置回归有记录；编译和截图不能代替原生交互。G16b VoiceOver按用户决定延期，保留未验证状态。
- [x] 仅本次必需G01–G08/G09a/G10–G15/G16a全部PASS允许本地package/install/archive；任一必需项FAIL/BLOCKED不得交付。G09b及G16b采用上述明确状态。包具双架构/签名/许可/hash与回退；按实施批准范围执行。

## 规划收敛与当前实施状态

无阻断规划的产品问题。数据模型、偏好与备份、动作提交时序、服务审计和交付门禁已冻结在research/contracts.md，并注入全部实现/检查上下文。未实施的平台能力和测试门禁仍是实施验收项，不视为已通过。

本模块已完成实现、验收与本地交付。最新全量393 tests / 38 suites通过，四组合构建通过；独立fake App完成实际菜单、键盘、搜索/详情/收藏验收，9组模型检查与9张预览留证。G08真实router→Dashboard→controller→私有tmux整链PASS。全部本轮必需门禁PASS；G09b为N/A-unsupported，G16b为用户明确延期的DEFERRED-user。

PORT-10于2026-11-11完成Release universal打包和`/Applications/MacDevPilot.app`安装；PID20050、accessory模式及运行路径已核验，设置完整保持。包、签名、许可、哈希与旧App/设置回退见`apps/mac-devpilot/docs/evidence/Ports/delivery.json`。原DP-06的Ports贡献已完成，完整原产品G-04/G-06/G-07聚合仍保留原任务状态，不扩大本模块完成声明。
