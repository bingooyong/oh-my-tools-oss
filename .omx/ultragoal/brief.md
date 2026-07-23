# ToolDock Ultragoal Brief

## Product
ToolDock (repo: oh-my-tools) — macOS menu-bar local developer toolbox.

## Authority
- Spec: `.omx/specs/deep-interview-tooldock-mvp.md`
- Plan: `.omx/plans/tooldock-ralplan-v1.md`
- Test: `.omx/plans/tooldock-test-spec-v1.md`
- Architect: `.omx/plans/tooldock-ralplan-architect-review-v1.md` (approve)
- Critic: `.omx/plans/tooldock-ralplan-critic-review-v1.md` (approve)
- Roadmap: `docs/ToolDock-技术路线与-AI-Vibe-Coding-提示词.md`

## Scope
As-far-as-possible phases 0→6. Quality over schedule.
Mandatory first usable after phase 2 (menubar, hotkey, UUID/Base64/JSON/URL/timestamp, search/favorites/recent).
Then continue Worker plugins, browser mode, iframe sandbox, CI/release as far as unblocked.

## Choice
Full IT-Tools fork (GPL-3.0) + Tauri 2 shell. Strangler monorepo (web baseline first).

## Non-goals
Accounts, cloud sync, marketplace, remote exec, multi-device, team share, payments, arbitrary shell, LAN public, browser extension, full IDE, AI chat, native binary plugin loading.

## Quality gates
Per phase acceptance in plan/test-spec. No network for ordinary tools. Registry anti-drift hard gate at first usable. Signing secrets soft residual for phase 6.

## Story order
TD-0-FORK → TD-0-WS → TD-0-TAURI → TD-0-DOCS → TD-0-VERIFY →
TD-1-* → TD-2-* (TD-2-VERIFY first usable) →
TD-3-* → TD-4-* → TD-5-* → TD-6-*
