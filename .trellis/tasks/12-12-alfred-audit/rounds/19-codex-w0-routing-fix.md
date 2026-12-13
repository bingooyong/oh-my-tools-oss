# Round 7 — Codex W0 routing fix review

**审计日期：2026-12-13**

**范围：** 复核 W0 active-mode fallback、纯检索锁定和 IME 路由边界，并检查本轮局部修复后的 Core/App 构建与合成证据。

## Findings fixed

### H1 — active-mode fallback

已在规划合同和 App 路由器中收紧路由优先级。

- W0 合同明确先判断 marked text、纯检索锁定和当前模式。目标模式的所有输入保留在当前模式，只有 `currentMode == clipboard` 且未锁定纯检索时才允许默认前缀解析或剪贴板回落（`research/local-bot-plan-summary.md:28-38`）。
- Workflows 和文件搜索的 design/implement 均引用同一规则。文件模式的普通查询、`find` 和 `open` 子命令不回落剪贴板（`12-12-alfred-workflows-openai-gateway/design.md:48`; `12-12-alfred-file-search/design.md:62`; `12-12-alfred-file-search/implement.md:31`）。
- `QuickCommandRouter` 在选中目标模式时原样返回输入，并在纯检索锁定或 marked text 时禁止全局前缀路由（`apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift:38-60`）。
- `WorkflowContractsTests` 新增纯检索锁定回归，确保 `/svc demo` 保留完整字面值（`apps/mac-devpilot/Packages/DevPilotCore/Tests/DevPilotCoreTests/WorkflowContractsTests.swift:46-52`）。

## Verification

- Core full test suite passed with 606 tests in 55 suites using Swift 6 warnings-as-errors.
- Focused `WorkflowContractsTests` passed with 10 tests.
- Strict `swift-format` passed for changed routing Swift files.
- `git diff --check` passed.
- Debug/Release arm64/x86_64 builds passed.
- App smoke passed.
- Settings synthetic harness passed on the second isolated run. The first concurrent run hit a transient `Clipboard fixture lost focus before key 36` harness assertion and was rerun after the build completed.
- Physical hot keys, real menu interaction, VoiceOver, macOS 14/Intel, real file search/workflow execution, gateway, Keychain, package installation, and runtime routing table execution remain NOT_RUN.

## Verdict

**APPROVE for the W0 routing entry gate.** Runtime routing acceptance remains NOT_RUN until the rows in `12-12-alfred-workflows-openai-gateway/verification.md:7-12` run in an independent GUI session.
