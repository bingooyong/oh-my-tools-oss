# ToolDock Test Spec v1

| Field | Value |
| --- | --- |
| Plan ID | `tooldock-test-spec-v1` |
| Companion | `.omx/plans/tooldock-ralplan-v1.md` |
| Product | ToolDock / repo `oh-my-tools` |
| Status | Consensus / implementation-ready (critic hardenings applied) |
| Critic review | `.omx/plans/tooldock-ralplan-critic-review-v1.md` (**approve**) |
| Date (UTC) | 2026-07-23 |
| Policy | Quality over schedule; no deleting tests to green CI |

---

## 1. Goals

1. Protect **first usable** (phases 0–2): local offline tools, registry correctness, menubar lifecycle safety.
2. Enforce **security boundaries** for plugins and browser mode (phases 3–5).
3. Gate **release** (phase 6): automated quality gates; signing residual when secrets missing.
4. Prefer **fast pure-function tests** for tool algorithms; use e2e sparingly for critical paths.

---

## 2. Test Pyramid

```text
        /  Manual macOS checklist  \     tray, hotkey, Gatekeeper
       /  Playwright (web / loopback) \  core UX flows
      /   Cargo unit / integration     \  server, zip, tray maps
     /    Vitest unit + component       \  tools, registry, stores
```

| Layer | Framework | Default location |
| --- | --- | --- |
| TS unit | Vitest | tool modules, registry, stores, utils |
| TS component | Vitest + Vue Test Utils (if present upstream) | critical panels only |
| Web e2e | Playwright | `tests/e2e` or upstream Playwright layout |
| Rust unit | `cargo test` | `apps/desktop/src-tauri` |
| Manual | Markdown checklists | `docs/04-development/manual-qa-*.md` |
| CI | GitHub Actions | `.github/workflows` |

---

## 3. Principles

1. **Tool logic is pure and offline** — unit tests never require network; mock time/RNG where needed.
2. **Fail closed on security** — path traversal, non-loopback bind, undeclared permissions must have denial tests.
3. **No sensitive payload logging assertions inverted** — tests ensure redaction / non-persistence of tool input defaults.
4. **Every phase has an acceptance suite** runnable with documented commands.
5. **Flaky desktop OS tests are manual or quarantined** — do not block pure logic CI.

---

## 4. Verification Commands (canonical)

Stabilize these aliases by end of phase 0 (exact package filter names agent-decidable):

```bash
# Install
pnpm install

# Static quality
pnpm typecheck
pnpm lint

# Unit / integration
pnpm test                 # Vitest root or workspace aggregate
pnpm test:unit            # optional alias
cargo test --manifest-path apps/desktop/src-tauri/Cargo.toml

# E2E (when introduced)
pnpm test:e2e             # Playwright

# Runtime smoke (dev machines)
pnpm dev                  # web
pnpm desktop:dev          # tauri
pnpm web:build
pnpm desktop:build        # local unsigned OK without Apple secrets

# Plugin tooling (phase 3+)
pnpm plugin:create sample-tool
pnpm plugin:pack
pnpm plugin:verify path/to/sample.toolpack
```

### CI minimum (PR)

1. `pnpm install --frozen-lockfile` (once lockfile exists)
2. `pnpm typecheck`
3. `pnpm lint`
4. `pnpm test`
5. `cargo test` (desktop crate)

### CI release (tag)

PR gates **plus** web build + tauri build + checksum generation; signing/notarization steps only if secrets present.

---

## 5. Phase Acceptance Matrices

### Phase 0 — Base

| ID | Case | Type | Pass criteria |
| --- | --- | --- | --- |
| P0-T1 | Install workspace | cmd | `pnpm install` exit 0 |
| P0-T2 | Web dev/build | cmd | `pnpm dev` starts; `pnpm web:build` exit 0 |
| P0-T3 | Inherited unit tests | Vitest | Upstream/core suite green (no mass skips) |
| P0-T4 | Typecheck | cmd | `pnpm typecheck` exit 0 |
| P0-T5 | Tauri loads frontend | manual/smoke | `pnpm desktop:dev` shows app shell + at least one tool |
| P0-T6 | Docs present | review | Architecture Mermaid + ADR + macOS README |
| P0-T7 | License | review | GPL-3.0 LICENSE + upstream attribution present |

### Phase 1 — Menubar / hotkey

| ID | Case | Type | Pass criteria |
| --- | --- | --- | --- |
| P1-T1 | Tray open | manual | Left-click / menu opens window or quick panel |
| P1-T2 | Hide on close | manual | Red close hides; tray remains |
| P1-T3 | Quit | manual | Quit menu exits process |
| P1-T4 | Global hotkey | manual | `Cmd+Shift+T` from another app focuses search |
| P1-T5 | Escape hide | manual/TS | Escape hides quick panel |
| P1-T6 | Single instance | manual | Second launch focuses first; no duplicate tray |
| P1-T7 | Hotkey conflict | manual | Clear error when registration fails |
| P1-T8 | Autostart toggle | manual | Setting persists; OS login item matches |
| P1-T9 | Command map | Rust | Tray/menu command ids map to handlers |
| P1-T10 | Keyboard nav | Vitest | Up/Down/Enter selection model unit-tested |

### Phase 2 — Registry + five tools (first usable)

| ID | Case | Type | Pass criteria |
| --- | --- | --- | --- |
| P2-T1 | Registry single source | Vitest | Routes/sidebar/search/favorites resolution/tray candidates derived from registry only; no parallel hand-maintained MVP tool lists |
| P2-T2 | Search keywords | Vitest | en + zh keywords resolve five tools |
| P2-T3 | Favorites persist | Vitest/manual | Restart keeps favorites |
| P2-T4 | Recent updates | Vitest/manual | Opening tool pushes recent ordered list |
| P2-T5 | UUID generate | Vitest | Valid v4 (or documented version); bulk N |
| P2-T6 | Base64 roundtrip | Vitest | utf8/zh/emoji roundtrip; invalid decode errors |
| P2-T7 | JSON format/minify/validate | Vitest | pretty, compact, invalid JSON error object |
| P2-T8 | URL encode/decode | Vitest | reserved chars, unicode, invalid pairs handled |
| P2-T9 | Timestamp convert | Vitest | sec/ms, extreme values, invalid input |
| P2-T10 | Offline | static/review | Tool modules have no fetch/XHR/WebSocket |
| P2-T11 | Clipboard UX | manual | Paste-from-clipboard + copy result |
| P2-T12 | Error UX | manual | Bad input shows message; no white-screen |
| P2-T13 | No input persistence default | Vitest/store | Store does not write tool payload fields by default |
| P2-T14 | Dark mode | manual | Tools readable in dark theme |
| P2-T15 | Registry anti-drift (hard gate) | Vitest | For the five MVP tools (UUID/Base64/JSON/URL/timestamp): each appears exactly once in registry-derived routes; if any legacy IT-Tools hard-coded menu/route list still exists, it must not diverge from registry for those five (fail closed). Non-MVP tools may remain adapter-backed without full normalize residual |

#### Required tool edge vectors (Vitest)

| Tool | Vectors |
| --- | --- |
| UUID | empty batch, n=1, n=max, concurrent generate stability |
| Base64 | empty, ascii, zh, emoji, binary-ish utf8, invalid alphabet, whitespace policy |
| JSON | empty, object, array, trailing comma fail, deep nest, large string (~1–5MB if perf budget set) |
| URL | spaces, CJK, emoji, already-encoded, malformed `%` |
| Timestamp | 0, now, negative, 32-bit boundary, ms vs s auto-detect policy, invalid string |

### 5.1 First Usable Composite Gate (mandatory — `TD-2-VERIFY`)

First usable is **end of phase 2**. It is **not** met by P2 unit tests alone.

| Requirement | Evidence |
| --- | --- |
| Phase 0 suite | P0-T1…P0-T7 pass (commands + docs/license review) |
| Phase 1 suite | P1-T1…P1-T10: automated where listed; **manual** tray/hotkey/single-instance/autostart cases executed with checklist IDs in verify notes |
| Phase 2 suite | P2-T1…P2-T15 + required tool edge vectors green |
| Offline / local-only | P2-T10 + no network dependency for ordinary tools |
| Anti-drift hard gate | **P2-T15 must pass** — dual registry/menu drift is **not** an acceptable first-usable residual |
| Tray e2e residual honesty | If Playwright cannot drive tray, document residual; **do not** claim full desktop e2e automation |
| Shrink policy | `allow_task_shrink: false` — cannot drop menubar, five tools, registry, or search/favorites/recent to “finish” |

**Gate:** Do not start phase 3 stories until this composite gate is green with captured evidence.

### Phase 3 — Worker plugins


| ID | Case | Type | Pass criteria |
| --- | --- | --- | --- |
| P3-T1 | Manifest schema valid | Vitest/Rust | Good manifest accepts |
| P3-T2 | Manifest schema invalid | Vitest/Rust | Missing id/version/runtime rejects |
| P3-T3 | Zip path traversal | Rust | `../` entries rejected |
| P3-T4 | Size limits | Rust | Over file/count/total size rejects |
| P3-T5 | Integrity hash | Rust | Mismatch rejects |
| P3-T6 | Install/enable/disable/uninstall | integration | State in registry.json correct |
| P3-T7 | Worker timeout | Vitest/runtime | Long task aborts with structured error |
| P3-T8 | Worker cancel | Vitest/runtime | AbortSignal stops work |
| P3-T9 | Isolation crash | e2e/manual | `throw` in worker does not kill host window |
| P3-T10 | No Tauri/FS/net | review + runtime | Default worker cannot call privileged APIs |
| P3-T11 | Scaffold pack | cmd | create → pack → verify → install → execute |
| P3-T12 | Migrated builtin | e2e/manual | Base64 or UUID runs as Worker plugin |

### Phase 4 — Browser mode

| ID | Case | Type | Pass criteria |
| --- | --- | --- | --- |
| P4-T1 | Bind loopback only | Rust | Assert `127.0.0.1`; reject `0.0.0.0` config |
| P4-T2 | Port 0 assign | Rust | Server reports non-zero port |
| P4-T3 | Double start | Rust | Idempotent or clean error; no two listeners leak |
| P4-T4 | Double stop | Rust | Safe |
| P4-T5 | Path traversal HTTP | Rust/Playwright | `GET /../` denied |
| P4-T6 | Static only | review | No shell/FS/Tauri proxy routes |
| P4-T7 | Tray copy URL | manual | Clipboard has `http://127.0.0.1:<port>/` |
| P4-T8 | Open browser | manual | System browser loads app |
| P4-T9 | Exit cleanup | Rust/manual | Port released on app quit |
| P4-T10 | Security headers | Rust/Playwright | CSP/base headers present per ADR |
| P4-T11 | Host-header deny | Rust | Requests with Host outside allowlist (`127.0.0.1`, `localhost` [+ optional port forms per ADR]) are denied; e.g. `Host: evil.example` / empty Host fail closed |

### Phase 5 — Iframe sandbox

| ID | Case | Type | Pass criteria |
| --- | --- | --- | --- |
| P5-T1 | Sandbox attrs | review/e2e | iframe sandbox flags match security doc |
| P5-T2 | Message schema | Vitest | Missing fields rejected |
| P5-T3 | Session binding | Vitest | Wrong sessionId rejected |
| P5-T4 | Origin/source check | Vitest/e2e | Spoofed source ignored |
| P5-T5 | Permission deny default | e2e | Clipboard/file denied without grant |
| P5-T6 | Grant + revoke | e2e/manual | After revoke, calls fail |
| P5-T7 | Timeout | Vitest | Host times out stuck plugin calls |
| P5-T8 | Crash recovery | manual | Reload plugin UI without host crash |
| P5-T9 | Example plugin | e2e/manual | Markdown (or chosen) example works |

### Phase 6 — Release

| ID | Case | Type | Pass criteria |
| --- | --- | --- | --- |
| P6-T1 | PR CI green | CI | typecheck/lint/test/cargo |
| P6-T2 | Test fail blocks release | CI | Simulated fail prevents publish job |
| P6-T3 | Artifact produced | CI | DMG or app bundle uploaded (unsigned OK) |
| P6-T4 | Checksums | CI | SHA-256 file matches artifact |
| P6-T5 | Fork PR no secrets | review | Release secrets not available to fork PRs |
| P6-T6 | Updater failure non-brick | unit/manual | Failed update leaves current app runnable |
| P6-T7 | Manual check update | manual | UI action runs without crash |
| P6-T8 | Signing residual | docs | If secrets missing, residual documented; pipeline stubs present |

---

## 6. Non-functional Checks

| Concern | How verified |
| --- | --- |
| Performance | Large JSON format does not freeze UI forever (async/worker; soft budget e.g. responsive < 200ms for small inputs) |
| Privacy | Unit/store tests: no default persistence of input; grep CI optional for `fetch(` in tool-core |
| Accessibility (MVP) | Keyboard paths for quick panel + tools; full a11y audit not blocking phase 2 |
| i18n | Registry keywords zh/en; full bilingual UI polish not blocking first usable |
| License | Manual/review gate each release |

---

## 7. Manual macOS Checklist (minimum)

Save as living doc under `docs/04-development/` during implementation.

1. Cold start → tray visible, no dock-only orphan if designed as accessory (document intended activation policy).
2. Hotkey from Safari/Terminal → panel focuses search.
3. Run UUID → copy → paste into editor.
4. Invalid JSON → error, recover with valid JSON.
5. Favorite a tool → quit → relaunch → favorite remains.
6. Close window → tray remains → reopen.
7. Second `open ToolDock.app` → single instance.
8. (Phase 4+) Open in browser → URL works → stop server → open again recovers.
9. (Phase 6+) Install DMG path (unsigned: right-click open acceptable residual).

---

## 8. Definition of Done (story-level)

A story is done only if:

1. Code + docs for the story scope landed.
2. New/adjusted automated tests for the behavior exist (or explicit manual residual with checklist ID).
3. Relevant phase verification commands executed with evidence captured in PR/notes.
4. No new unbounded Tauri capabilities.
5. No network dependency added to ordinary tools.

---

## 9. Mapping to Ultragoal Stories

| Stories | Primary test IDs |
| --- | --- |
| TD-0-* | P0-T1…P0-T7 |
| TD-1-* | P1-T1…P1-T10 |
| TD-2-* | P2-T1…P2-T15 + edge vectors; **TD-2-VERIFY** = §5.1 composite gate |
| TD-3-* | P3-T1…P3-T12 |
| TD-4-* | P4-T1…P4-T11 |
| TD-5-* | P5-T1…P5-T9 |
| TD-6-* | P6-T1…P6-T8 |

---

## 10. Risks to Test Plan

| Risk | Mitigation |
| --- | --- |
| No macOS in CI for tray | Unit-test pure logic; manual checklist; optional later `macos-latest` job |
| Playwright flaky with Vite | Prefer unit tests; e2e only smoke paths; retry sparingly |
| Upstream IT-Tools test noise | Keep suite green; quarantine with issue link, not silent delete |
| Secrets missing for signed e2e | Treat signed install as residual; never fake secrets in tests |
| Dual registry / legacy menu drift | **P2-T15 hard gate**; first usable cannot complete while open |
| Host-header bypass on loopback | **P4-T11** cargo deny tests; threat model assumes other local processes |

---

## 11. Ready for Implementation / Architect / Critic?

- Test strategy is **implementation-ready** and aligned with ralplan v1 + architect refinements + critic hardenings.
- Architect attaches concrete file paths for suites when monorepo layout is fixed in phase 0.
- Critic: Host-header (P4-T11), anti-drift hard gate (P2-T15), and first-usable composite gate (§5.1) are mandatory acceptance language.
- **Consensus ready for Ultragoal?** **Yes**.
