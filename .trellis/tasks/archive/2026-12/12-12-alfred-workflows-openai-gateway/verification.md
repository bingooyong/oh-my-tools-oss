# W0 路由验收计划

使用合成文本，逐行独立初始化模式。仅提交输入法文本，尚未按 Return。副作用计数依次为全局模式切换、文件动作、网关请求、流程执行。查询本身单独断言交付给预期模式一次。

|初始模式|输入|预期模式|完整余串|预期副作用计数|实测|
|---|---|---|---|---|---|
|菜单进入文件|`invoice.pdf`|文件|`invoice.pdf`|0/0/0/0|PASS（合成输入）|
|文件|`/svc demo`|文件|`/svc demo`|0/0/0/0|PASS（合成输入）|
|Bot|`整理这段文本`|Bot|`整理这段文本`|0/0/0/0|PASS（合成输入）|
|默认剪贴板|`/etc/hosts`|剪贴板|`/etc/hosts`|0/0/0/0|PASS（合成输入）|
|工作流|`普通任务文本`|工作流|`普通任务文本`|0/0/0/0|PASS（合成输入）|
|纯检索锁定|`/svc demo`|剪贴板|`/svc demo`|0/0/0/0|PASS（合成输入）|

2026-12-13 在独立 AppKit 进程中使用 `NSTextView.insertText` 写入每一行。`verifyLiveRouting` 验证当前模式、输入框和单次查询回调的完整文本、纯检索锁定状态以及零提交回调。文件模式由 `/find ` 初始化。实际菜单点击、系统输入法和真实出站计数留作人工验收。

完整路由规则见 [W0 合同](research/local-bot-plan-summary.md)。目标模式普通输入和纯检索锁定输入必须保留完整余串，不能回落到剪贴板之外的模式。确认面类别数及同时可见峰值待 App 集成后实测。

## 2026-12-13 W0 runtime evidence

- PASS — `python3 apps/mac-devpilot/scripts/verify-settings-window.py` completed with exit 0. The synthetic harness verified the retained settings window, focus return from the clipboard panel, Chinese marked-text key handling, text and PNG copy paths, service confirmation and cancellation, window-close confirmation revocation, browser gating, and isolated synthetic data. The copied report is under `apps/mac-devpilot/build/evidence/settings-window/`.
- PASS — the harness uses an isolated synthetic configuration and named pasteboard. It performs no real service, browser, login-item, Keychain, or network action.
- PASS — `ServiceMenuView` legacy compatibility confirms an ownerless stop proposal only when the button's proposal ID still matches `pendingStop`, then calls `confirmStop()`.
- PASS — `SettingsWindowController.windowWillClose` cancels pending port recovery and service stop confirmation when the retained window closes. This covers native window lifecycle paths that do not trigger SwiftUI `onDisappear`.
- PASS — `ServiceCatalogModel` advances its observation generation when a service operation starts, stop preparation begins, or stop confirmation is accepted. A stale pre-operation observation cannot overwrite the post-operation status. The regression is covered by `ServiceCatalogModelTests.staleObservationCannotOverwriteCompletedStop`.
- PASS — `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel` completed with 605 tests in 55 suites. The focused `WorkflowContractsTests` run completed with 10 tests in 1 suite.
- PASS — strict `swift-format` lint passed for all changed W0 Swift sources and `git diff --check` passed.
- PASS — Debug and Release Xcode builds completed for arm64 and x86_64, `bash apps/mac-devpilot/scripts/verify.sh smoke` exited 0, and the settings, ports, clipboard hotkey, clipboard preview, and clipboard sampler harnesses completed their synthetic checks.
- PASS — `apps/mac-devpilot/build/MacDevPilot.app` was packaged with the local Release build and ad-hoc signature. Its executable SHA-256 is `55dc74fea3ff5c02a54d588111c2e7fc72fc0a3a74abb2ac19f851414cea050d`.
- BLOCKED — `bash apps/mac-devpilot/scripts/verify-native-ui.sh` is intentionally compile-only at present. `MacDevPilotUITests.testMenuBarSettingsAndAccessoryActivation` calls `XCTFail` until a fake-backed menu-bar UI test App exists. The recorded command exit is 65 and must remain separate from product runtime acceptance.
- PASS — the Release app was copied to `/Applications/MacDevPilot.app`, its installed executable SHA-256 matched the packaged executable, and it launched as `/Applications/MacDevPilot.app/Contents/MacOS/MacDevPilot` with PID 64816 at verification time. A rollback copy is retained under `apps/mac-devpilot/build/rollback-20261213T050527Z/MacDevPilot.app`; the recorded bundle, hash, signature, and process evidence is in `install-evidence.json`.
- NOT_RUN — physical global hotkey, real menu-bar interaction, VoiceOver, Chinese input method outside the synthetic marked-text path, macOS 14/Intel hardware, Keychain ACL, real file search, workflow execution, and gateway transport.

## 2026-12-13 W0 routing recheck

- PASS — `QuickCommandRouter` now defers App routing while the editor has marked IME text and keeps command prefixes literal after `⌃Tab`, `⌘K`, or the mode chip explicitly locks clipboard search. A selected target mode continues to receive its complete input without clipboard fallback.
- PASS — `WorkflowContractsTests` covers the matching Core clipboard-lock contract. The focused suite passed with 10 tests, and the full Core suite passed with 605 tests in 55 suites using Swift 6 warnings-as-errors.
- PASS — strict `swift-format` for the changed App router and Core routing test, `git diff --check`, all four Debug/Release arm64/x86_64 builds, App smoke, and the isolated settings synthetic harness completed successfully.
- PASS — the latest Release package was installed at `/Applications/MacDevPilot.app` and launched from that path with a matching executable hash.
- NOT_RUN — physical global hot-key dispatch, real menu interaction, VoiceOver, macOS 14/Intel hardware, real file search/workflow execution, gateway transport, Keychain ACL, and runtime routing table execution remain outside this synthetic check.

## 2026-12-13 工作台、工作流和网关集成复验

工作台沿用主线 `b91a616` 的全局 `⌥Space`，可在工作流页重新录制。`/wf ` 默认关闭。启用该模式和所选模板后，可输入 `/wf json {"b":2,"a":1}` 运行内置流程。执行前核验模板摘要与节点授权，撤销后再次执行需重新启用。空输入直接提示。关闭工作台取消本面板启动的任务，已关闭面板的结果不能写回下一次会话。自动化范围为一次手动触发后执行本地图，定时与 Cron 属于 Track B S3。

网关页配置 HTTPS 地址、信任分类、模型与会话密钥。私有网关另需授权具体主机和 IP。`GET /v1/models` 支持手填回退，`POST /v1/chat/completions` 支持文本与 SSE。16 KiB 请求、64 KiB 帧和 16 MiB 响应限制独立生效。系统 TLS、实际目标与直连报告都需在发送前通过核验。文件搜索来源及其衍生值禁止出站。20 轮会话在构造下一请求前截断，成功后提交，翻译和 Bot 通过请求 ID 丢弃迟到回调。

本机使用 ad-hoc 签名。API Key 和有道密钥只保留在解锁会话的内存中，屏幕休眠、会话失活和退出时清除，也清理设置页草稿。非秘密配置可以跨启动恢复。EXP-01 Keychain ACL、真实服务端认证、代理及网络环境、真实 IME、VoiceOver 和 Intel 设备仍待实测。

`apps/mac-devpilot/build/phase1/alfred-routing/result.json` 记录 41 项原生断言通过。使用临时目录、独立偏好与命名剪贴板，覆盖关闭后重开、内置流程授权与撤销、空输入、会话清除通知、配置失败保留、地址变化、第 21 轮消息和译文复制。`build/phase1/focused-hotkey.log` 中 69 项定向测试通过，网关使用合成请求与假传输。两个 Trellis 任务的上下文验证、23 份 Swift 源文件的严格格式检查和 Xcode 工程语法检查均通过。

## 2026-12-13 集成回归

- `bash scripts/verify.sh unit` 单独运行通过，60 个套件共 652 项，耗时 27.040 秒。与四组构建并行运行时曾出现 11 个问题，保留 `build/phase1/unit-concurrent-build.txt`。复测使用相同的 Swift 6 警告和计时要求，完整输出见 `build/evidence/unit.txt`。
- `bash scripts/verify.sh build` 的 Debug 和 Release 在 arm64、x86_64 上均退出 0。构建结果由 `build/phase1/verify-build-final.log` 记录。
- 设置窗口合成验收先前在激活切换期间丢失焦点。夹具现在核验前台进程、App 状态与原窗口身份，最多等待 250 毫秒后才派发本地按键。复测通过文本和 PNG 回写、焦点归还、立即关闭与组合输入断言，见 `build/phase1/clipboard-settings-final.log`。`verify-smart-break.py`、`verify-pet-companion.py` 和 `verify-ports-ui.py` 分别退出 0。

## 2026-12-13 main 安装复核

- PASS — `main` 已推送到 `origin/main`，当前提交为 `0521e59`。从该提交重新运行 `apps/mac-devpilot/scripts/build-app.sh --configuration Release --signing-profile adhoc --local`，构建包位于 `apps/mac-devpilot/build/MacDevPilot.app`。
- PASS — `/Applications/MacDevPilot.app` 已替换为该构建包，`codesign --verify --deep --strict` 通过。构建包与安装包的主程序 SHA-256 均为 `ba9d7df68904b696ff8509d83677832cbcdc09cd2f490bba159da35b1118bad8`，当前安装进程为 PID 30646。
- PASS — 安装证据已写入 `install-evidence.json`，包含源提交、主程序和 Runner 哈希、rollback 路径及进程记录。
- NOT_RUN — 完全磁盘访问真实授予、Spotlight、真实用户目录搜索、物理热键、菜单栏、VoiceOver、macOS 14、Intel、Keychain ACL 和外部网关传输。
