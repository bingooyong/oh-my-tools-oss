# Research: dsh 启停入口、信任路由与真实验收路径

- Query: 为什么重启后 DeepSeek Harness 仅显示“配置”，如何使启停入口明确并验收当前启动/停止链路。
- Scope: internal, read-only repository research; no production service mutation, user config, profile, log or credential reads.
- Date: 2026-11-13

## Findings

### 入口丢失原因与最小修复

- `apps/mac-devpilot/Apps/MacDevPilot/ServiceMenuView.swift:158` 在 enabled 且未信任时用“配置”替代“启动”；底部文案只说先去设置中信任。按钮和齿轮共用零参数 `onOpenSettings`（:9、:159），无法告诉设置页具体服务ID。
- `SettingsWindowController.swift:68` 只保留通用 `showSettings()`，新窗口 `SettingsView` 默认 Services（:115），但复用窗口会保留原pane。`ServicesSettingsEditor.synchronize()` 在没有选中项时选排序首项（`ServicesSettingsView.swift:89`），通常为Colima。因此点击dsh的“配置”也不能保证到dsh，是真实发现性缺口。
- 最小修复可让卡片保持明确的“启动…”或“设置并启动”入口，未信任时路由到 Services + 此服务的稳定ID，并提示“先检查并信任配置，再启动”。保留审核步骤；不要使单击导航隐式approve或start。
- 复用现有 `ServicesSettingsEditor.select(_:)`（:94）。路由应支持已打开的设置窗口、不因切换pane丢弃其他服务草稿、清除/调整让目标不可见的搜索或筛选。可由窗口controller持有导航对象和一个editor，避免重建整个root view。
- 目前 Settings 没有直接启停控制，信任后要回菜单。要实现闭环而不扩张架构，可在 Services 设置的操作区加入受现有状态/信任控制的明确启动入口或完成后明确告诉用户回菜单；必须按PRD决定，不应让“信任配置”偷偷启动。

### 信任不是运行状态

- `ServiceCatalogModel.swift:152` 的approve记录绑定配置revision并reload；:192的start会独立重新查询repository.isTrusted，检查revision+snapshot，而不只信任UI集合。
- `ServicesSettingsView.swift:346` 显示信任确认，文本明确“信任后可手动启动；此操作本身不会启动服务”。target捕获serviceID+revision（:525），变更配置后不能用旧确认授权。
- `ServiceCatalogModel.swift:278` startup仅捕获当次启动时 enabled+autoStart服务；必须已经trusted。编辑设置/信任本身不会加入本次startup批次。
- 服务自启默认关闭；电脑重启会清掉tmux进程。App登录启动和服务autoStart独立，仅开启DevPilot不会自动起dsh。此次用户要求是启停验收，不应顺手开启登录项或全局自启。

### dsh运行路径和401

- `LocalServiceCatalogRuntime.swift:86` 仅默认toolPaths + enabled ID dsh.web + 整个ServiceCatalogRecipes.dsh配置相等时走已知dsh路径。修改命令/健康配置/工具路径会变成generic managed driver；不得为绕过故障随意改其identity/health范围。
- legacy observe（:118、:305）以session+port判断stopped/unhealthy；HTTP200–399才显示running，401保持unhealthy但标题“需要认证”。`ServiceDashboardModel.swift:58` canStart要求session+port都absent；:64 canStop要求都present，不以HTTP2xx为必要条件。
- legacy start（runtime :151）先refresh，调用dashboard.startDsh并等待完成；`DshLifecycleController.swift:216` 启动成功要求新创建tmux pane和监听进程的身份/祖先/前台组核验，不需要HTTP2xx。因此401本身不阻止启动完成或Stop确认。
- Runtime legacy失败提示（:159）目前是笼统“启动未完成，请检查工作目录、依赖与端口”；具体 `dshOperationError` 已存在，若真实验收失败可按实际错误改善诊断，不要提前扩大范围。
- legacy Start并未在命令中将stdout重定向到recipe里的dev-web.log（controller :672）；实际输出在tmux PTY。不要为了验收采集pane/log，因为可能有带token地址。

### 重启后启动的检查点

- `LocalMaintenanceRuntime.controlledSearchDirectories`（`ServiceDashboardModel.swift:425`）按 `.local/bin`、`Library/pnpm`、最多16个最新严格稳定NVM版本、Homebrew/system目录查找；不读取shell PATH、不启动登录shell。
- `ToolLocator.swift:43` 首个“普通文件且可执行”的候选胜出；不会在发现阶段执行版本查询或证明pnpm内部store健康。旧占位副本若仍可执行，可能被找到后运行失败。真实环境要仅检查路径/元数据/必要的受控工具版本，勿输出环境或凭据。
- `DshLifecycleController.locateTools`（:582）需要tmux、pnpm、node和固定/usr/bin/env；嵌套policy校验pnpm所需Node与清洁PATH匹配（:659）。不要用任意shell包装替代。
- `validateLaunchFiles`（:618）要求cwd可读可执行，`tmp/fix-connection.patch.yml`可读普通非符号链接文件，package.json有非空dev:web脚本；不读取patch内容。
- `launchCommand`（:641）仅保留HOME/USER/LOGNAME/TMPDIR/LANG/PATH，`env -i`去除PNPM_HOME及旧tmux环境，设置verify_deps_before_run=false、COREPACK_ENABLE_NETWORK=0、COREPACK_ENABLE_DOWNLOAD_PROMPT=0，使用绝对patch路径和skip-build选择。Corepack不能临时下载缺失版本。
- start最长60秒（options :12），要求session和3080都确定不存在；已有/未知会话必须保留。失败后未核验的进程不能随意kill。
- Stop（:114、:284）要求单窗口单pane、detach、未共享、正确UID/cwd/可执行文件/出生时间/祖先/前台进程组/监听一致；确认30秒失效，发送一次固定C-c并观察session+listener消失，最长20秒。没有强制兜底。

### 可复用测试与命令

- `DshLifecycleIntegrationTests.swift:86` 真实macOS有限Node fixture、独占TMUX_TMPDIR+socket、动态非3080端口、真实controller start/stop及兄弟session保留；检查PNPM_HOME剔除、verify deps/Corepack环境、argv literal。不是生产dsh验收替代。
- `ServiceCatalogModelTests.swift:194` 未信任Start在任何runtime动作/探测前拒绝；:241信任确认过期revision拒绝；:223 startup只一次；:311配置变更不能换startup批次。
- `CatalogHTTPObservationTests.swift` 验证legacy401/403不会授予额外动作；真实managed harness保留204/503证据。
- `Tests/NativeSettingsHarness/NativeSettingsHarness.swift` 覆盖50服务、设置保留/复用、独立草稿、Stop/Cancel/键盘；`--interactive`可供CUA交互。它的菜单内容放在普通NSWindow，不能证明真实MenuBarExtra命中测试。
- 推荐针对入口和选择路由增加原生断言，再用实际已安装App完成用户明确授权的dsh start→stop→start。只记录session标识、PID、端口、匿名HEAD状态、操作时间与按钮结果，不采集tokens/业务日志/argv。

```sh
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter 'ServiceCatalogModelTests|DshLifecycleTests|DshLifecycleIntegrationTests|CatalogHTTPObservationTests'
python3 apps/mac-devpilot/scripts/verify-settings-window.py --output-dir apps/mac-devpilot/build/evidence/dsh-lifecycle-native
```

## Files found

- `Apps/MacDevPilot/ServiceMenuView.swift` — 卡片动作分支和无服务目标的配置导航。
- `Apps/MacDevPilot/SettingsWindowController.swift` — 设置窗口生命周期、pane状态。
- `Apps/MacDevPilot/ServicesSettingsView.swift` — editor选中ID、草稿、信任确认。
- `Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift` — 可信配置、动作队列、startup与refresh。
- `.../LocalServiceCatalogRuntime.swift` — legacy/generic派发和HTTP展示桥接。
- `.../ServiceDashboardModel.swift` — dsh动作资格、受控工具发现和native runtime装配。
- `.../DshLifecycleController.swift` — 已知模板启动、进程归属与确认停止。
- `.../DshStatusMonitor.swift` — tmux/端口/无凭据HTTP独立观测。
- `Tests/NativeSettingsHarness/NativeSettingsHarness.swift` — 可扩展的原生合成设置验收。

## Related specs

- `.trellis/spec/mac-devpilot/native/service-catalog.md`
- `.trellis/spec/mac-devpilot/native/lifecycle-settings.md`
- `.trellis/spec/mac-devpilot/native/tmux-authorization.md`
- `.trellis/spec/mac-devpilot/native/processes.md`
- `.trellis/spec/mac-devpilot/native/index.md`

## External references

No external API research needed for this repo-local routing and existing lifecycle investigation. Current implementation uses AppKit/SwiftUI and Swift6; macOS14+ product target. tmux behavior tests already have real native fixtures.

## Caveats / Not Found

- No current user config, trust file, installed bundle, live session, process or HTTP state was inspected by this subagent. Conclusions about current state rely on screenshot plus code; parent must collect fresh evidence.
- Research does not prove productiondsh can start with this machine's current pnpm dependencies, nor that real menu-bar buttons are hittable. Those are the requested acceptance steps.
- Default specs forbid using production services in automated tests. Current user specifically requested local dsh lifecycle acceptance; parent can exercise that authorized user workflow, but ordinary test suites must continue using isolated owned fixtures and no Colima mutation is implied.

## Incremental research: first listener can precede stable startup proof

- Query: 第二次真实UI启动已创建session且3080响应401，但Start结果为笼统失败；当前枚举尚未取得，是否可能是启动期瞬态核验失败，以及可安全重试的边界。
- Date: 2026-11-13
- Evidence scope: parent报告的用户流程结果 + 当前repo代码；本研究没有读取生产进程或日志，也不声称已确认实际错误枚举/根因。

### 代码证据

`DshLifecycleController.performStart`（:216–253）创建会话后仅锚定`created`和完整server record。它轮询到任意listener的第一刻立即调用`verifiedSnapshot`（:241–246）；任何throw直接到外层catch返回失败，最多60秒的启动预算只用于“没有listener”阶段，不会等待已有listener对应的完整进程树稳定。

`verifiedSnapshot`（:284–361）是Stop级完整快照，不是轻量就绪检查：

1. 查询pane、安全布局、server和root，检查UID、parent、cwd、前台组和允许的可执行程序。
2. 读取socket，逐listener读取祖先链和前台terminal/组。
3. 枚举整个前台组，并核验每个成员的祖先和组关系。
4. 重读所有process records、完整server record、整个group、pane和socket集合。
5. 再次重读所有process records和group。

因此以下都是代码可触发的启动瞬态，并非本次已证实事实：

- 临时启动子进程在`members(of:)`之后退出：`NativeProcessInspector.record(for:)`（:26–51）将ESRCH等底层失败映射为`.unsafeSession`。
- 扫描过程中正常启动子进程加入/离开前台组：二次group相等检查（controller :343、:357）抛`.identityChanged`。
- 服务绑定第二个监听socket、文件描述符变化或热启动替换listener：二次socket集合相等检查（:344）抛`.identityChanged`。
- root exec、terminal前台组或某成员记录在读期间变化：NativeProcessInspector中的before/after比较（:38）或controller最终比较（:337–354）抛`.identityChanged`。

同样的枚举也覆盖真正的越权/替换：错误UID/cwd/可执行文件/祖先、PID birth变化、server替换、unsafe tmux布局、其他进程占用port。**不能仅看到“unsafeSession”或“identityChanged”便断定瞬态。** HTTP401不参与`performStart`成功判断，也不是此处失败依据。

### 建议的保守修复边界

先取得实际枚举和失败阶段的脱敏诊断。若证据支持就绪瞬态，可采用仅Start阶段的有界“重新取得完整稳定证明”，不要削弱`verifiedSnapshot`本身或Stop行为：

- 保留单次`new-session`提交；沿用原始ContinuousClock deadline和pollInterval，不每次重置，也不重新启动/自动清理会话。
- 每次准备重试前及重试成功后都独立检查原始pane身份相同，并要求safeLayout、未dead、同server完整record。
- `samePane(as:)`（:822）只比较serverPID/sessionID/name/created/windowID/paneID/panePID，**不检查safeLayout、dead或root birth**，故不能把它单独作为重试安全性证明。
- 第一次可稳定读取root时锚定PID、UID、parentPID、startSeconds/startMicroseconds，后续绝不能重新认领不同birth。初始root可能正从env/Node执行阶段转换，不能用完整root record作为跨整个启动阶段的不变条件；最终成功仍须完整allowed executable、cwd、terminal、前台组、listener ancestry验证。
- 最小保守版本只重试能够与硬身份失效区分的“完整观测不一致”阶段（例如group/socket集合变动），并重新证明上述锚。对错UID/cwd/祖先、禁止的root executable、端口外部占用、unsafe layout、root/server/pane替换、取消和配置无效立即失败。
- 若使用当前`.identityChanged`作为有限重试候选，必须先重验锚并确保不把root/server birth替换算成可恢复；但该做法仍缺少具体阶段分类，优先增加私有readiness结果/阶段分类以保留硬拒绝。
- **不要笼统catch `.unsafeSession` 或 `.queryFailed` 然后重试**：当前错误类型没有充分区分暂时消失的子进程与持续违规；需实际错误阶段证据后单独建窄分支。
- 到deadline仍不能形成稳定证明，返回超时/未核验说明，保留进程，不称启动成功。不把401加入allowed health范围，也不提升Stop权限。

### 不依赖时序睡眠的回归形状

现有`DshLifecycleTests.swift`的`LifecycleInspector`（:23）使用NSLock保存records和group，`LifecycleExecutor`（:64）可记录所有命令；`LifecycleFixture.controller`（:186）可覆盖短timeout，足够构造确定性失稳而无需真实进程调度：

1. **一次group集合变化后稳定**：给fake inspector增加受锁保护的`members`返回队列：第一次返回`[20,42]`，最终重读时返回`[20,42,43]`，后续均`[20,42]`。当前代码第一次完整proof必定`.identityChanged`；修复后第二次完整proof成功。断言start `.succeeded`、`new-session`次数1、group读取超过首轮、零`send-keys/kill-session`。
2. **socket集合变化后稳定**：为executor的lsof输出安排确定序列（前置无listener→启动有42 fd3→proof最终读fd9→下一轮均fd9），断言取得一次完整一致proof才成功。
3. **root/server出生变化不是重试认领**：在触发第一次group差异同时更新`records[20]`或`records[10]`的startSeconds，后续所有记录自洽。仍必须返回身份变化，不能重新pin新的root/server而成功；断言无第二次启动或清理命令。
4. **pane替换/attached/dead是硬拒绝**：在首个完整proof失败后改变executor fields中paneID/panePID或attached/dead，重试前独立锚校验应拒绝，不因为最终全量proof在新对象上可成功而认领替代目标。
5. **持续readiness不稳定**：members每次最终读均改变；终止于原deadline并返回非成功，new-session1，零停止/清理；可把fixture timeout提到100–200ms降低测试机负载抖动，判据是结果和动作计数，不按精确时间。
6. **硬拒绝回归保持**：现有`unrelatedListenerWrongUserDirectoryAndForegroundFailClosed`、`fixedHomeStandalonePnpmRootIsEligibleOnlyForConfirmedStop`（后者还要求Start立即`.unsafeSession`）及Stop stale/group/identity/replay测试均保持原意。

代码行号基于本次阅读快照，后续实现可能移动。上述是可选修复设计，并非建议在未取得真实错误证据前直接实施所有重试类别。

## Incremental research: observed unsafeSession needs phase-level narrowing

- Date: 2026-11-13
- New parent evidence: diagnostic App reports `[unsafeSession]` on Start despite a created session and HTTP401 listener; a preceding Stop succeeded. The precise failing guard remains unobserved.

### First discriminate a Start/Stop asymmetry

The first guard to distinguish is **root executable allowlist**. Start calls `verifiedSnapshot(directory:tools:)` with `allowExternalPnpmRoot=false` (:242), whereas `verifyAssociation` and `prepareStop` pass true. `LifecycleTools.rootExecutables` (:735) is exactly located pnpm + located Node + canonical sh/bash/zsh. A standalone `@pnpm/exe` root outside those choices is accepted only after `externalPnpmRootProof` in the Stop path. Consequently, a successful later Stop does **not** prove that the same root executable was acceptable for Start. If pnpm changes its root executable during startup, the first run could be checked before that transition and the second afterward. This is a hypothesis; no executable was inspected in this research.

Do not solve that branch by turning on `allowExternalPnpmRoot` for Start. The explicit current contract and regression intentionally deny that additional launch identity. Obtain the actual static reason first, then assess whether launch discovery/dispatch should select the intended installed tool or whether a newly reviewed binding is necessary.

### Practical diagnostic stages, in order

Capture only fixed enums/labels, Boolean predicates and optionally role counts, never command output, environment, cwd paths, tokens or PTY logs. Diagnostic collection should preserve the same refusal outcome. It can be a temporary private diagnostic sink/unified logging in the diagnostic build; avoid changing public authority/error behavior merely to get visibility.

| Stage | Current code | Narrow reason to retain |
| --- | --- | --- |
| start.server | controller :230–232 | native read failure vs UID/executable mismatch |
| verify.pane | :287–288 | absent / malformed / attached / window count / sharing / dead / copy mode |
| verify.root.read | :290 | native operation and typed ProcessDetailsIssue |
| verify.root.policy | :294–299 | server UID/exe, root UID/parent/cwd, foreground invalid, terminal invalid, executable not allowed (each Boolean separately) |
| verify.listeners | :300–302 | complete inventory but empty / over256 versus query failure |
| verify.listener.ancestry | :305 and ancestry :430 | listener read / intermediate ancestor read / UID mismatch / cycle / escaped root / depth limit |
| verify.listener.policy | :306–310 | cwd / allowed executable / process group / foreground group / terminal |
| verify.group.enumerate | :326 | native group-list error / empty / too large / duplicate / invalid PID |
| verify.group.includesListeners | :327–329 | a listener PID absent from the independently read group |
| verify.group.member | :330–334 | member metadata failure vs ancestry refusal vs group/foreground/terminal mismatch |
| verify.finalProcessRead | :337–354 | typed metadata read failure while re-reading previously accepted member |

`NativeProcessInspector.record` (:26–51) currently discards useful classification. `NativeProcessReader.failure` already returns `.exited` for ESRCH, `.permissionDenied` for EPERM/EACCES, otherwise `.unavailable`; `workingDirectoryURL` also can throw `.workingDirectoryUnavailable`. The generic catch at :50 turns all these into unsafeSession. Instrument before this collapse, preserving only the typed reason and native operation (`bsd.before`, `exe.before`, `cwd`, `bsd.after`, `exe.after`). Caller-role instrumentation is needed to know whether it was the anchored server/root, a listener, or an incidental foreground-group child. Don't infer ESRCH purely from the outer enum.

### What ephemeral startup processes can actually break

- After the group PID list is read, a short-lived child can exit before `record`; `proc_pidinfo`, `proc_pidpath`, or cwd query can fail. This becomes unsafeSession at present, not identityChanged.
- A live group member can become orphaned/reparented before ancestry traversal; ancestor traversal reaches PID1 instead of the tmux pane root, currently unsafeSession. This is not equivalent to a safe known child disappearance and should remain refusal unless fresh evidence proves a narrower interpretation.
- A process can exec while metadata is read. Native before/after stamp/executable checks produce identityChanged, but a transient failed executable/cwd query instead becomes unsafeSession.
- **Member executable/cwd mismatch is not a general group policy.** The controller only enforces expected cwd/allowed executable on the root and actual listener. Incidental group members need UID/ancestry/group/terminal consistency but can legitimately run other helper programs or have other cwd values. Their paths can still fail NativeProcessInspector's safe operand/visibility check.
- Therefore changing the global executable allowlist to admit every startup child would not address most ephemeral-member failures and would unnecessarily weaken the actual root/listener boundary.

### Next test only after the exact stage is observed

If diagnostics prove `.exited` specifically for an incidental group member after enumeration, construct a fake inspector that throws typed “member exited” only on that read and succeeds on a subsequent complete resnapshot. Require stable original pane/server/root anchor and final full proof; keep hard failure when the same exception belongs to root/server, when UID/ancestry is wrong, or when visibility is denied. Current fake `LifecycleInspector` can distinguish role by PID (server10/root20/listener42/additional child43), so this can be deterministic with call-count/queue hooks instead of sleeps. Do not enable this retry solely because the outer enum is unsafeSession.
