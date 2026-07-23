# Deep Interview Spec — ToolDock / oh-my-tools

## Metadata
- slug: tooldock-mvp
- profile: standard
- type: greenfield
- rounds: 1 (+ pressure refinement in free-text)
- final_ambiguity: 0.0805
- threshold: 0.20
- context_snapshot: .omx/context/tooldock-mvp-20260723T041156Z.md
- source_doc: docs/ToolDock-技术路线与-AI-Vibe-Coding-提示词.md
- crystallized_at: 20260723T042047Z

## Prompt-safe summary
Build **ToolDock**: macOS menu-bar local developer toolbox. Fork IT-Tools (Vue/TS, GPL-3.0), wrap with Tauri 2, deliver menubar + global hotkey + first tools, then push plugins/browser mode/release as far as quality allows. Workload is not a constraint; maximize delivery quality and completeness.

## Clarity breakdown
| Dimension | Score | Notes |
|---|---:|---|
| Intent | 0.95 | Local, private, fast tools; avoid browser/search friction |
| Outcome | 0.88 | First usable then continue through roadmap |
| Scope | 0.92 | as-far-as-possible through phases 0–6 |
| Constraints | 0.95 | Local-first, GPL fork path, quality over schedule |
| Success | 0.88 | Per-phase acceptance criteria in source doc |

## Intent
Make everyday developer utilities (UUID/Base64/JSON/URL/timestamp, etc.) instantly available from macOS menu bar/hotkey, fully local, extensible via plugins, shippable via DMG/GitHub Releases.

## Desired Outcome
- Runnable monorepo: IT-Tools-based web + Tauri desktop
- First usable: menubar, global hotkey, 5 core tools, search/favorites/recent
- Then continue: Worker plugins, browser mode (random localhost), iframe sandbox, packaging/update as far as unblocked
- Architecture docs, tests, acceptance evidence retained throughout

## In-Scope (this Autopilot run)
1. Phase 0: fork/scaffold, pnpm workspace, Tauri 2, architecture docs/ADRs, web+tauri dev green
2. Phase 1: menubar, show/hide, quit policy, global hotkey, launch-at-login setting, single instance
3. Phase 2: tool registry, 5 tools, search/favorites/recent, clipboard UX, unit tests
4. Phase 3+: Worker plugin SDK path if prior phases solid
5. Phase 4+: local browser mode on demand
6. Phase 5+: iframe sandbox/permissions if reachable
7. Phase 6: CI/release/updater skeleton; real signing/notarization only if secrets available

## Out-of-Scope / Non-goals
Per doc §23: accounts, cloud sync, marketplace, remote exec, multi-device, team share, plugin payments, arbitrary shell automation, LAN public access, browser extension, full IDE, AI chat, native binary plugin loading.

## Decision Boundaries
**Agent may decide without asking:**
- Exact monorepo paths, dependency versions within chosen stack
- Implementation sequencing details within a phase
- Best libraries/patterns for registry, store, hotkey, tests
- Whether to keep/minimalize inherited IT-Tools tools beyond the first five for MVP UX

**Must ask / stop:**
- License strategy change away from GPL-3.0 fork path
- Production credentialed signing/notarization if secrets missing (then deliver unsigned pipeline + docs instead)
- Any feature that violates local-first / non-goals

## Constraints
- Stack: Tauri 2 + Vue3/TS + Vite + pnpm workspace + Pinia + Vitest (+ Playwright as needed) + Cargo tests
- Default runtime: desktop window + menubar; no default fixed open port
- Ordinary text transforms offline
- Product name ToolDock; repo oh-my-tools (bundle id/package naming agent-decidable, prefer `tooldock`)
- Every phase must leave a usable intermediate

## Acceptance criteria (run-level)
### Phase 0
- pnpm install/dev/test green; tauri dev loads same frontend; README macOS setup; architecture docs present

### Phase 1
- Menubar open/hide; global hotkey (doc default Cmd+Shift+T or best available); close window keeps app; single instance

### Phase 2
- Registry-driven tools; UUID/Base64/JSON/URL/timestamp; search/favorites/recent; local-only; unit tests for tool logic

### Later phases
- Follow source doc acceptance per phase; stop at hard blockers with documented residual

## Assumptions & resolutions
1. User chose `as-far-as-possible` and authorized quality-first best-option selection → no workload tradeoff questions.
2. GPL-3.0 via IT-Tools fork accepted for open-source path (doc §2.2/§24).
3. First usable (0–2) is mandatory checkpoint before stretching into 3–6.
4. Apple signing secrets may be absent → Phase 6 produces pipeline + unsigned/local build path + docs rather than blocking earlier phases.

## Execution contract
- execution_stride: milestone
- completion_unit: progressive phases 0→6 with mandatory first-usable checkpoint after phase 2
- stop_condition: roadmap exhausted OR hard blocker (secrets/license/platform) with residual documented
- allow_task_shrink: false for first-usable; later phases may partially complete with explicit residual
- quality_policy: prefer correctness, tests, architecture docs over speed
