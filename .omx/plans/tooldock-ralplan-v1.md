# ToolDock Ralplan Consensus Plan v1

| Field | Value |
| --- | --- |
| Plan ID | `tooldock-ralplan-v1` |
| Product | ToolDock |
| Repo | `oh-my-tools` (`git@github.com:bingooyong/oh-my-tools.git`) |
| Status | **Consensus / implementation-ready** (architect refinements applied) |
| Architect review | `.omx/plans/tooldock-ralplan-architect-review-v1.md` (**approve**) |
| Mode | Planning only — no product code in this plan |
| Date (UTC) | 2026-07-23 |
| Spec | `.omx/specs/deep-interview-tooldock-mvp.md` |
| Interview | `.omx/interviews/tooldock-mvp-20260723T042047Z.md` |
| Context | `.omx/context/tooldock-mvp-20260723T041156Z.md` |
| Source roadmap | `docs/ToolDock-技术路线与-AI-Vibe-Coding-提示词.md` |
| Companion test plan | `.omx/plans/tooldock-test-spec-v1.md` |
| Ambiguity at crystallize | 0.0805 (threshold 0.20) |

---

## 1. Principles (locked)

1. **Local-first, offline-by-default.** Ordinary text transforms never leave the machine; no fixed public ports; loopback-only for optional browser mode.
2. **Usable intermediate every phase.** Phase exit criteria produce something a developer can run and use; no “big-bang rewrite” gate.
3. **Quality over schedule.** Workload is not a constraint; prefer correctness, architecture docs, tests, and security boundaries over speed.
4. **Registry-driven extensibility.** Tools (and later plugins) register once; menus, routes, search, favorites, recent, and tray candidates are derived—not hand-wired.
5. **Minimal trust surface.** Tauri capabilities stay least-privilege; Worker plugins are default; native binary dynamic load is out of scope; signing secrets never land in the repo.

---

## 2. Decision Drivers (top 3)

| Rank | Driver | Implication |
| --- | --- | --- |
| 1 | **Time-to-first-usable (phases 0–2)** with production-grade quality | Prefer inheriting proven Vue tool UI/logic over greenfield reimplementation. |
| 2 | **Local privacy + security boundaries** | Desktop custom protocol by default; browser mode on-demand `127.0.0.1:0`; plugin sandbox before convenience APIs. |
| 3 | **Open-source path already accepted (GPL-3.0)** | Full IT-Tools fork is license-compatible and unblocks tool inventory + Vitest/Playwright baseline. |

Secondary drivers (agent-decidable within stack): monorepo layout details, dependency pin versions, hotkey conflict UX copy, package/bundle naming (`tooldock` preferred).

---

## 3. Viable Options & Choice

### Option A — Full IT-Tools fork + Tauri 2 shell (chosen)

**Description:** Fork `CorentinTh/it-tools` (GPL-3.0) into the monorepo as the web frontend base; introduce pnpm workspace + Tauri 2 desktop app that loads the same frontend; progressively add menubar, registry discipline, plugins, browser mode, release.

| Pros | Cons |
| --- | --- |
| Immediate large tool inventory + create-tool scaffolding | GPL-3.0 forever while code remains derived |
| Existing Vitest/Playwright/ESLint patterns | Upstream structure may not match ideal monorepo; controlled reshape needed |
| Vue3/TS/Vite already aligned with target stack | May carry UI/features beyond first five tools (acceptable if gated, not rewritten) |
| Shortest path to phase-2 personal daily use | Upstream license/NOTICE diligence required |

### Option B — Selective vendor (copy only five tools / shared utils)

**Description:** Scaffold clean ToolDock monorepo; copy only needed IT-Tools tool modules (and minimal shared UI) under attribution; re-skin registry and shell from scratch.

| Pros | Cons |
| --- | --- |
| Smaller initial surface | High friction extracting tightly coupled IT-Tools pieces |
| Cleaner long-term package boundaries | Still GPL-tainted if substantial code is copied |
| Avoids bulk upstream noise | Loses scaffolding/tests/community tool patterns |
| | Longer path to “first usable”; re-implements glue already solved |

### Option C — Clean reimplement (no IT-Tools code)

**Description:** Greenfield Vue3/TS tools + Tauri; MIT/Apache possible; DevToys/PasteMemo as design references only.

| Pros | Cons |
| --- | --- |
| License freedom for future closed-source | Rebuilds UUID/Base64/JSON/URL/timestamp + search UX from zero |
| Architecture purity | Contradicts locked “quality + completeness as-far-as-possible” velocity intent |
| | Highest risk of missing phase-2 checkpoint quality |

### Decision

**Choose Option A — Full IT-Tools fork + Tauri 2 shell.**

Rationale (locked by interview + source §2.2 / §24):

- Open-source GPL-3.0 path is accepted.
- First usable checkpoint requires five polished tools + menubar without rewriting ecosystems.
- Option B fails “as-far-as-possible” efficiency without license gain if code is still GPL-derived.
- Option C only if license strategy changes (must ask; not silent).

**Fork policy:**

- Preserve `LICENSE` GPL-3.0, upstream NOTICE/attribution.
- Prefer minimal surgery in phase 0 (no UI rewrite, no bulk tool purge).
- Agent may hide or de-emphasize non-first-five tools in MVP navigation, but must not mass-delete upstream tools unless tests/docs prove safety.
- Future closed-source requires explicit relicense decision + rewrite of derived code (out of this run’s silent authority).

---

## 4. Locked Scope & Non-goals

### In scope (this Autopilot / ultragoal run)

Progress **as far as possible through phases 0→6**, quality-first:

| Phase | Name | Mandatory? |
| --- | --- | --- |
| 0 | Codebase base + architecture baseline | **Yes** |
| 1 | macOS menubar + hotkey shell | **Yes** |
| 2 | Tool registry + 5 tools + search/favorites/recent | **Yes** (first usable checkpoint) |
| 3 | Worker plugin SDK path | Stretch until hard blocker |
| 4 | On-demand browser mode (random loopback port) | Stretch |
| 5 | Iframe sandbox + permissions | Stretch |
| 6 | CI/release/updater skeleton; signing if secrets exist | Stretch; soft-fail signing |

### Non-goals (do not implement; do not block first usable)

Accounts, cloud sync, online marketplace, remote execution, multi-device, team share, plugin payments, arbitrary shell automation, LAN public access (`0.0.0.0`), browser extension, full IDE, AI chat, native binary plugin dynamic loading.

### Runtime defaults

- **Default:** menubar + desktop window (Tauri custom protocol).
- **Optional:** browser mode on user action → `127.0.0.1` + OS-assigned port.
- **Hotkey default:** `Cmd+Shift+T` (user-customizable; conflict → explicit error).
- **Product name:** ToolDock; **repo:** oh-my-tools; prefer identifier `tooldock` for package/bundle ids (agent-finalizable).

### Must-ask / hard stops

- License strategy change away from GPL-3.0 fork path.
- Production signing/notarization when secrets missing → deliver unsigned pipeline + docs; do not invent credentials.
- Features that violate local-first or non-goals.
- Irreversible external/production actions.

---

## 5. Architecture Boundaries

```text
User
  ├─ Tray / Global Hotkey ──► Tauri Shell (Rust)
  │                              ├─ Window / Quick Panel lifecycle
  │                              ├─ Single instance, autostart
  │                              ├─ Store (settings, favorites, recent)
  │                              ├─ Local HTTP (phase 4, opt-in)
  │                              └─ Plugin installer/validator (3+)
  └─ Optional Browser ─────────► 127.0.0.1:random ── static only

Vue Host (IT-Tools-derived)
  ├─ Command palette / search
  ├─ ToolRegistry ──► Builtin pure tool modules (phase 2)
  ├─ PluginHost ────► Worker runtime (3) / Iframe runtime (5)
  └─ Pinia stores (favorites, recent, settings)

Runtime trust ladder
  1. Builtin pure functions (same process, no net)
  2. Worker plugins (no DOM/Tauri/FS/net by default)
  3. Iframe sandbox + postMessage + explicit permissions
  4. Native trusted only if compiled-in (not dynamic third-party)
```

### Boundary rules (non-negotiable)

| Boundary | Rule |
| --- | --- |
| Desktop load | Tauri custom protocol; not default localhost plugin |
| Browser mode | Static assets + validated plugin assets only; no raw Tauri command proxy |
| Tool algorithms | Pure TS modules; Vue is presentation; no network in tool logic |
| Persistence | Settings/favorites/recent only; **do not** persist tool input text by default; never log sensitive payloads |
| Capabilities | Minimal Tauri ACL; clipboard only where needed; no shell |
| Plugins | Manifest schema + integrity + path-traversal guards; undeclared permission = deny |
| License | GPL-3.0 retained for fork-derived tree |

### Target monorepo layout (agent may adjust names; ownership clear)

```text
oh-my-tools/
├── apps/desktop/                 # Tauri 2 + Vue host integration
│   └── src-tauri/                # tray, hotkey, store, local_server, plugins
├── packages/                     # shared libs over time
│   ├── tool-core/                # pure tool algorithms (extract from IT-Tools as needed)
│   ├── tool-registry/
│   ├── plugin-sdk/               # phase 3
│   ├── plugin-runtime/           # phase 3–5
│   └── shared-types/
├── plugins/builtin|examples/     # phase 3+
├── docs/{00-product,01-architecture,02-plugin-spec,03-security,04-development,05-release,adr}/
├── tests/                        # cross-cutting e2e as needed
├── scripts/
├── pnpm-workspace.yaml
├── LICENSE                       # GPL-3.0
└── README.md
```

Phase 0 may start with IT-Tools root layout and **incrementally** introduce workspace packages; avoid pointless mass moves in one PR.

**Strangler rule (architect):** Prefer `apps/web` = IT-Tools baseline + thin `apps/desktop` Tauri package. Extract `packages/*` only when a second consumer appears (e.g. Worker host needs shared `ToolDefinition`). Empty package shells are forbidden. Registry may live under the web app until phase 3 forces share.

---

## 6. Phased Steps 0 → 6

### Phase 0 — Codebase base & architecture baseline

| Item | Detail |
| --- | --- |
| **Goal** | Runnable monorepo: IT-Tools-based web + Tauri 2 loads same frontend; architecture docs/ADRs present |
| **Files / areas** | Root workspace (`pnpm-workspace.yaml`, package scripts); `apps/desktop` + `src-tauri`; LICENSE/NOTICE; `docs/01-architecture/*`, `docs/adr/*`; README macOS setup |
| **Work** | Fork/vendor IT-Tools baseline; analyze upstream structure; init Tauri 2; wire `pnpm dev`, `web:build`, `desktop:dev`, `desktop:build`, `test`, `typecheck`; no UI rewrite; no plugin runtime |
| **Acceptance** | `pnpm install` / `pnpm dev` / `pnpm tauri dev` (or `desktop:dev`) / `pnpm test` green; Tauri window shows existing tools; README macOS env; Mermaid architecture + at least one stack ADR; GPL attribution intact |
| **Tests** | Upstream Vitest suite still passes; smoke typecheck; manual: open UUID tool in Tauri window |
| **Risks** | IT-Tools version drift vs Tauri/Vite; workspace reshape breaks scripts; license file incompleteness |

### Phase 1 — macOS menubar application

| Item | Detail |
| --- | --- |
| **Goal** | App lives in menubar; global hotkey; hide-on-close; single instance; optional launch-at-login |
| **Files / areas** | `src-tauri` tray/window/hotkey/autostart/single-instance modules; quick-panel UI; settings store; docs `macos-shell.md`, ADR lifecycle |
| **Work** | Tray menu (Open, Quick panel, recent stub, browser grayed, settings, update grayed, Quit); close → hide; `Cmd+Shift+T` → focus search; Escape hide; single instance; autostart toggle |
| **Acceptance** | Tray open/hide works; hotkey works from other apps; Escape hides; close keeps tray; second launch focuses existing instance |
| **Tests** | Rust unit tests for command mapping; TS tests for quick-panel keyboard nav; manual checklist on macOS |
| **Risks** | Hotkey conflicts; accessibility/input monitoring permissions; multi-window focus races; tray icon assets |

### Phase 2 — Tool registry + first five tools (FIRST USABLE CHECKPOINT)

| Item | Detail |
| --- | --- |
| **Goal** | Daily-driver local toolbox: registry-driven tools + UUID, Base64, JSON, URL codec, timestamp + search/favorites/recent + clipboard UX |
| **Files / areas** | `tool-registry`, pure tool modules, tool pages, Pinia favorites/recent, clipboard helpers, docs `tool-registry.md`, create-a-tool guide, ADR registry |
| **Work** | `ToolDefinition`/`ToolRegistry` drives routes, sidebar, home cards, search, command palette, tray candidates; implement/normalize five tools; auto-read clipboard, copy, clear, error states, dark mode, keyboard; pure algorithms unit-tested offline |
| **Acceptance** | New tool needs registry entry, not multi-file menu hacks; five tools local-only; favorites/recent persist; search finds tools by en/zh keywords; unit tests for tool logic; no page crash on bad input |
| **Tests** | Vitest edge cases (empty, Unicode, zh, emoji, invalid Base64/JSON, URL specials, extreme timestamps, bulk UUID); registry derivation unit tests |
| **Risks** | Dual registration with leftover IT-Tools routing; large JSON blocking UI (use async/Worker if needed); clipboard permission UX |

**Checkpoint gate:** Do not start phase 3 until phase 0–2 acceptance + verification evidence are green.

### Phase 3 — Worker plugin SDK

| Item | Detail |
| --- | --- |
| **Goal** | Create/install Worker tools without editing host core |
| **Files / areas** | `packages/plugin-sdk`, `plugin-runtime`, manifest JSON Schema, installer (Rust), `plugins/examples`, scripts `plugin:create|pack|verify`, security docs |
| **Work** | Manifest v1, Worker loader, install/enable/disable/uninstall, timeout/cancel, isolation, migrate one builtin (Base64 or UUID) to Worker plugin as proof |
| **Acceptance** | Scaffold → pack `.toolpack` → install locally → run; plugin crash does not kill host; no direct Tauri/FS/net from Worker |
| **Tests** | Manifest validation, zip path traversal, size limits, timeout/cancel, permission deny; example plugin e2e (Playwright or desktop smoke) |
| **Risks** | Worker CSP/Tauri asset loading; version compatibility matrix; install path under Application Support |

### Phase 4 — Local browser mode

| Item | Detail |
| --- | --- |
| **Goal** | Optional browser access without memorizing ports |
| **Files / areas** | `local_server` (Axum or equivalent), tray actions, security headers, ADR desktop vs browser separation |
| **Work** | On demand bind `127.0.0.1:0`; open system browser; copy URL; show port/status; stop server; share frontend build; no privileged HTTP API surface |
| **Acceptance** | Loopback-only; auto port; no system capability leak; restart recovers; app exit releases socket |
| **Tests** | Cargo tests: bind loopback, double start/stop, path traversal deny, non-loopback reject; optional Playwright against local server |
| **Risks** | Accidental `0.0.0.0`; directory traversal; CORS/Origin mistakes; resource leaks |

### Phase 5 — Iframe sandbox & permissions

| Item | Detail |
| --- | --- |
| **Goal** | Complex HTML plugins under controlled postMessage + permissions |
| **Files / areas** | Iframe host, message protocol, permission UI, integrity checks, example Markdown preview plugin, security docs |
| **Work** | Sandbox attributes; protocolVersion/pluginId/sessionId/requestId; whitelist message types; grant/revoke; logs; crash recovery |
| **Acceptance** | No direct Tauri from iframe; unauthorized clipboard/file denied; bad manifest rejected; path-traversal install tests pass |
| **Tests** | Protocol fuzz/unit tests; permission matrix; Playwright sandbox denial cases |
| **Risks** | postMessage spoofing; sandbox flag regressions; UX complexity delaying delivery |

### Phase 6 — Packaging, CI, updater (signing soft-fail)

| Item | Detail |
| --- | --- |
| **Goal** | Reproducible macOS build + GitHub Actions release path; updater skeleton; signing/notarization **if secrets present** |
| **Files / areas** | `.github/workflows/*`, `tauri.conf` bundle/updater, `docs/05-release/*`, checksum scripts |
| **Work** | Tag-triggered pipeline: typecheck → lint → vitest → cargo test → web build → tauri build → (optional sign/notarize) → checksums → GitHub Release; manual check-for-updates UI; update failure must not brick app |
| **Acceptance** | Tests gate release; DMG (or app bundle) artifact produced on CI for at least Apple Silicon (Universal preferred if practical); release docs list required secrets; **if secrets missing:** unsigned/local pipeline + docs is success, not a phase 0–5 blocker |
| **Tests** | CI dry-run on PR (no secrets); cargo/vitest/typecheck gates; updater failure path unit/integration where feasible |
| **Risks** | **Apple Developer ID / notarization secrets absent** (expected hard-blocker soft policy); GitHub Actions macOS minutes; fork-PR secret isolation |

---

## 7. Test Strategy (summary)

Full matrix: `.omx/plans/tooldock-test-spec-v1.md`.

| Layer | Tool | Owns |
| --- | --- | --- |
| Unit (TS) | Vitest | Tool pure functions, registry, search ranking, stores |
| Unit (Rust) | `cargo test` | Tray command map, local server bind rules, plugin zip validation |
| Component / web e2e | Playwright | Critical web flows, browser-mode static serving |
| Desktop smoke | Manual + scripted checklist | Menubar, hotkey, hide-on-close, single instance (automation optional later) |
| CI gates | GitHub Actions | typecheck, lint, vitest, cargo test; build on release |

### Verification commands (canonical)

```bash
pnpm install
pnpm typecheck
pnpm lint            # if configured; else eslint package scripts from upstream
pnpm test            # Vitest (+ Playwright project as introduced)
pnpm --filter desktop test  # if split
cargo test --manifest-path apps/desktop/src-tauri/Cargo.toml
pnpm dev             # web
pnpm desktop:dev     # tauri
pnpm web:build
pnpm desktop:build   # local unsigned OK without secrets
```

Exact script names may match upstream during phase 0 reshape; plan requires **stable aliases** in root `package.json` by end of phase 0.

---

## 8. Hard-blocker Policy (Apple signing & others)

| Blocker | Policy |
| --- | --- |
| Missing Apple Developer ID / notarization / API key secrets | **Do not stop** phases 0–5. Phase 6 delivers: CI build of unsigned (or ad-hoc) artifact where legally/technically possible, workflow stubs with `if: secrets`, and complete `docs/05-release/code-signing.md` + `notarization.md` listing required secrets. Document residual explicitly. |
| License relicense request / closed-source pivot | **Stop and ask.** Do not strip GPL or continue fork silently. |
| Platform impossibility (non-macOS agent cannot exercise tray) | Implement code + automated unit tests; ship **manual macOS verification checklist**; residual if no macOS runner for true tray e2e. |
| Upstream IT-Tools break / unmaintained pin | Pin commit SHA; vendor if needed; ADR the pin; prefer minimal patches over rewrite. |
| Hotkey system permission denied by OS | Surface clear UX; degrade to tray-only; not a project cancel. |

**Hard stop only for:** true secrets for claimed “signed notarized public release”, legal/license conflicts, or user cancel.

---

## 9. Ultragoal Stories (ordered)

Use these as team/ultragoal story IDs. **Order is dependency order.** Team notes assume single leader + sequential phases unless noted parallelizable.

| Order | Story ID | Title | Phase | Depends | Team notes |
| --- | --- | --- | --- | --- | --- |
| 1 | `TD-0-FORK` | Vendor/fork IT-Tools baseline + GPL hygiene | 0 | — | Solo executor; pin commit; no UI rewrite |
| 2 | `TD-0-WS` | pnpm workspace + root scripts aliases | 0 | TD-0-FORK | Avoid mass moves; keep web green |
| 3 | `TD-0-TAURI` | Tauri 2 scaffold loads Vue frontend | 0 | TD-0-WS | Minimal capabilities |
| 4 | `TD-0-DOCS` | Architecture Mermaid + stack ADR + macOS README | 0 | TD-0-TAURI | Can partially parallel with TAURI after WS |
| 5 | `TD-0-VERIFY` | Phase 0 acceptance evidence bundle | 0 | TD-0-DOCS | Gate |
| 6 | `TD-1-TRAY` | Menubar icon, menu, hide-on-close, quit policy | 1 | TD-0-VERIFY | Rust module ownership |
| 7 | `TD-1-HOTKEY` | Global hotkey + conflict UX + settings | 1 | TD-1-TRAY | Default Cmd+Shift+T |
| 8 | `TD-1-INSTANCE` | Single instance + optional autostart | 1 | TD-1-TRAY | Parallelizable with HOTKEY after tray base |
| 9 | `TD-1-QUICK` | Quick panel search focus + keyboard nav | 1 | TD-1-HOTKEY | Frontend-heavy |
| 10 | `TD-1-VERIFY` | Phase 1 checklist + unit tests | 1 | TD-1-QUICK, TD-1-INSTANCE | Gate |
| 11 | `TD-2-REG` | ToolRegistry drives nav/search/routes | 2 | TD-1-VERIFY | Core architecture |
| 12 | `TD-2-TOOLS` | UUID, Base64, JSON, URL, timestamp pure+UI | 2 | TD-2-REG | Can split per-tool after registry contract |
| 13 | `TD-2-UX` | Favorites, recent, clipboard, errors, dark | 2 | TD-2-TOOLS | Pinia + store persistence |
| 14 | `TD-2-TEST` | Tool edge-case Vitest suite | 2 | TD-2-TOOLS | Parallel with UX once pure APIs stable |
| 15 | `TD-2-VERIFY` | **First usable** acceptance + evidence | 2 | TD-2-UX, TD-2-TEST | **Mandatory checkpoint** |
| 16 | `TD-3-SDK` | plugin-sdk + manifest schema + types | 3 | TD-2-VERIFY | |
| 17 | `TD-3-RT` | Worker runtime timeout/cancel/isolation | 3 | TD-3-SDK | |
| 18 | `TD-3-INSTALL` | .toolpack pack/verify/install/enable/disable | 3 | TD-3-RT | Rust validation critical |
| 19 | `TD-3-MIGRATE` | Migrate one builtin → Worker plugin | 3 | TD-3-INSTALL | Proof story |
| 20 | `TD-3-VERIFY` | Phase 3 acceptance | 3 | TD-3-MIGRATE | Soft residual OK if incomplete |
| 21 | `TD-4-SERVER` | Loopback random-port static server | 4 | TD-2-VERIFY | Prefer after 3; may start after 2 if staffing |
| 22 | `TD-4-TRAY` | Open browser / copy URL / status / stop | 4 | TD-4-SERVER | |
| 23 | `TD-4-SEC` | Headers, path deny, no privileged API | 4 | TD-4-SERVER | |
| 24 | `TD-4-VERIFY` | Phase 4 acceptance | 4 | TD-4-TRAY, TD-4-SEC | |
| 25 | `TD-5-IFRAME` | Sandbox iframe host + protocol | 5 | TD-3-VERIFY | |
| 26 | `TD-5-PERM` | Permission grant/revoke UI + matrix | 5 | TD-5-IFRAME | |
| 27 | `TD-5-EXAMPLE` | Example complex UI plugin | 5 | TD-5-PERM | |
| 28 | `TD-5-VERIFY` | Phase 5 acceptance | 5 | TD-5-EXAMPLE | |
| 29 | `TD-6-CI` | PR gates + release workflow skeleton | 6 | TD-2-VERIFY | Can start scaffolding earlier |
| 30 | `TD-6-BUNDLE` | DMG/app bundle + checksums | 6 | TD-6-CI | |
| 31 | `TD-6-UPDATE` | Tauri updater + failure non-brick | 6 | TD-6-BUNDLE | |
| 32 | `TD-6-SIGN` | Signing/notarization **if secrets** else docs residual | 6 | TD-6-BUNDLE | Hard-blocker soft policy |
| 33 | `TD-6-VERIFY` | Phase 6 acceptance / residual report | 6 | TD-6-UPDATE, TD-6-SIGN | Run stop candidate |

### Parallelization notes

- After `TD-2-VERIFY`, CI skeleton (`TD-6-CI`) can proceed in parallel with phases 3–5.
- Phase 4 may start after phase 2 if Worker SDK is blocked; do not let browser mode regress local-first defaults.
- Never parallelize destructive monorepo moves with tray work on the same files without a single owner.

---

## 10. Execution Contract

| Field | Value |
| --- | --- |
| execution_stride | Milestone (phase) |
| completion_unit | Progressive phases 0→6 |
| first_usable | End of phase 2 (`TD-2-VERIFY`) |
| allow_task_shrink | **false** for phases 0–2; **true** for 3–6 with explicit residual |
| quality_policy | Correctness, tests, architecture docs over speed |
| stop_condition | Roadmap exhausted **or** hard blocker with residual documented |
| coding_policy | No silent framework swap; no deleting tests to pass CI; no `any` to hide types; no cloud for simple local tools |

---

## 11. Stop Conditions & Residuals

### Stop when

1. Phases 0–6 acceptance met (signed release optional residual allowed), **or**
2. Hard blocker (license pivot, missing authority for claimed notarized public ship), **or**
3. User cancel.

### Acceptable residuals (document, do not hide)

- Unsigned DMG / Gatekeeper warning without Developer ID secrets.
- No real notarization in CI.
- Limited desktop e2e automation (manual checklist) if Playwright cannot drive tray.
- Upstream tools beyond first five present but not fully registry-normalized.
- Phase 5 iframe incomplete while Worker path works.
- Intel vs Universal binary incomplete if Silicon-first artifact ships.

### Residual report template (phase exit)

```markdown
## Residual — Phase N
- What works:
- What is incomplete:
- Blocker type: none | secrets | platform | license | timebox
- User impact:
- Next safe action:
```

---

## 12. Architect Handoff Checklist

Architect review completed: `.omx/plans/tooldock-ralplan-architect-review-v1.md` — **verdict: approve**.

| Item | Status |
| --- | --- |
| Monorepo directory map vs IT-Tools (strangler) | Done — §15.1 + review §2.1 |
| Tauri 2 capability matrix outline | Done — §15.2 + review §2.2 |
| `ToolDefinition` + registry derivation | Done — §15.3 + review §2.3 |
| Plugin trust + manifest direction | Done — §15.4; full JSON Schema at TD-3-SDK |
| Local server threat model | Done — §15.5 + review §2.5 |
| ADR list with order | Done — §15.6 |

**Critic ready?** **Yes** — validate refinements do not expand scope; confirm test-spec covers Host-header/anti-drift; residual risks acceptable.

---

## 13. Change Control

- Plan file path: `.omx/plans/tooldock-ralplan-v1.md`
- Material scope change (non-goals, license, first-usable definition) requires new plan version (`v2`) + user confirmation.
- Non-material sequencing tweaks within a phase are agent-decidable.

---



## 14. Sources (planning trace; do not paste into product UI)

- `.omx/specs/deep-interview-tooldock-mvp.md`
- `.omx/interviews/tooldock-mvp-20260723T042047Z.md`
- `.omx/context/tooldock-mvp-20260723T041156Z.md`
- `docs/ToolDock-技术路线与-AI-Vibe-Coding-提示词.md` §§2–7, 9–11, 14–20, 23–24

---

## 15. Architecture Refinements (Architect — non-material)

> Source: `.omx/plans/tooldock-ralplan-architect-review-v1.md` — verdict **approve**.  
> Does **not** reopen non-goals, license path, or first-usable definition.

### 15.1 Monorepo strangler

| Phase | Layout intent |
| --- | --- |
| 0 | Fork IT-Tools as web baseline (`apps/web` preferred, or repo root until post-verify move); `apps/desktop/src-tauri` loads Vite `devUrl` / web `frontendDist` |
| 1–2 | Shell + registry primarily in web app + Rust shell modules; no mass package extraction |
| 3+ | Introduce `plugin-sdk` / `plugin-runtime` / optional `tool-core` when Worker path needs them |

### 15.2 Capability matrix outline (phase-gated)

| Area | Earliest phase | Notes |
| --- | --- | --- |
| Window show/hide | 0–1 | Core only |
| Tray / global shortcut / single-instance / autostart | 1 | Menubar lifecycle ADR |
| Store (settings, favorites ids, recent ids) | 1–2 | No tool input persistence |
| Clipboard | 2 | Host-only; not auto-injected into plugins |
| FS: plugin install dir | 3 | Staging/installed/cache under Application Support only |
| Loopback static HTTP | 4 | `127.0.0.1:0`; no Tauri command proxy |
| Shell open URL | 4 | Open system browser only |
| Updater HTTPS | 6 | Failure must not brick app |
| Arbitrary shell / dynamic native plugins | **never** | Non-goal |

Browser mode has **zero** `invoke` surface. Capability JSON diffs are part of story DoD.

### 15.3 ToolDefinition + derivation (freeze for TD-2-REG)

```ts
type ToolRuntime = "builtin" | "worker" | "iframe" | "native";

interface ToolDefinition {
  id: string;
  name: LocalizedText;
  description: LocalizedText;
  keywords: string[]; // en + zh
  category: string;
  icon: string;
  route: string;
  runtime: ToolRuntime;
  permissions: ToolPermission[]; // empty for pure builtins
  supportsQuickPanel: boolean;
  supportsClipboardInput: boolean;
  component?: () => Promise<unknown>; // builtin Vue page
  entry?: string; // worker/iframe entry
  featured?: boolean;
  searchBoost?: number;
}
```

**Derived only from registry:** routes, sidebar/home, search/command palette, favorites/recent resolution, tray/quick candidates, plugin list.  
**IT-Tools bridge:** adapter maps upstream meta → `ToolDefinition`; **anti-drift tests** required so legacy menus do not diverge for the five MVP tools.

### 15.4 Plugin trust ladder (reminder)

1. Builtin pure (phases 0–2)  
2. Worker default third-party (phase 3) — no DOM/Tauri/FS/net by default; permission-gated bridges  
3. Iframe (phase 5) — sandbox + postMessage + sessionId  
4. Native — compiled-in only; **no** dynamic third-party load  

Install validation (zip path/symlink/size/manifest schema) runs in **Rust** before enable.

### 15.5 Loopback threat model (phase 4)

- Static assets (+ validated plugin assets after phase 3) only.  
- Bind `127.0.0.1` only; port `0`.  
- Deny path traversal; Host allowlist `127.0.0.1` / `localhost`.  
- No privileged HTTP API; no tool-payload logging.  
- Other local processes are in-scope threat actors → no secrets on the wire.  
- Phase 4 may parallel phase 3 for **SPA static only**; plugin asset serve needs phase 3 paths.

### 15.6 ADR / contract order

| Before | Artifact |
| --- | --- |
| TD-0-DOCS | ADR stack + Mermaid; monorepo strangler ADR; capability policy stub |
| TD-1-TRAY | Menubar lifecycle ADR |
| TD-2-REG | Registry ADR + ToolDefinition types; store schema v1 with UX |
| TD-3-SDK | Trust/permission ADR + manifest schema v1 |
| TD-4-SERVER | Desktop vs browser ADR + local-http security doc |
| TD-5-IFRAME | postMessage protocol v1 |
| TD-6-SIGN | Release/signing residual ADR |

### 15.7 Sequencing preference

Single-threaded default: **0 → 1 → 2 gate → 3 → 4 → 5 → 6**.  
Allowed parallel after first usable: `TD-6-CI` with 3–5; phase 4 static server with 3 if staffing.  
Phase 5 must reuse phase 3 permission model (no second ACL).

---
