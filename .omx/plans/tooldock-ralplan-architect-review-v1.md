# ToolDock Ralplan — Architect Review v1

| Field | Value |
| --- | --- |
| Review ID | `tooldock-ralplan-architect-review-v1` |
| Plan under review | `.omx/plans/tooldock-ralplan-v1.md` |
| Test plan | `.omx/plans/tooldock-test-spec-v1.md` |
| Spec | `.omx/specs/deep-interview-tooldock-mvp.md` |
| Source roadmap | `docs/ToolDock-技术路线与-AI-Vibe-Coding-提示词.md` |
| Reviewer role | architect |
| Date (UTC) | 2026-07-23 |
| **Verdict** | **approve** |

---

## 1. Verdict

**approve** — with architecture refinements captured below and merged into the plan as non-material sequencing/interface detail (no reopen of non-goals, license path, or first-usable definition).

Direction is sound: full IT-Tools fork + Tauri 2 shell, registry-driven tools, Worker-first plugins, custom-protocol desktop default, opt-in loopback browser mode, phase 2 hard gate. Gaps were missing *locked interface sketches* and *capability/threat boundaries* for implementers — not architectural contradictions.

Critic should focus on residual risk language and testability of the refined contracts, not on re-choosing Option A vs B/C.

---

## 2. Review by focus area

### 2.1 Monorepo directory map vs IT-Tools fork realism

| Assessment | Detail |
| --- | --- |
| Plan strength | Incremental reshape allowed; “no mass moves in one PR”; avoid pointless package extraction before registry need. |
| Gap | Target tree (`apps/desktop` + many `packages/*`) is aspirational relative to a typical IT-Tools single-app layout (`src/tools/*`, Vite root, existing router/meta). |
| Risk | Day-0 mass migration breaks Vitest/Playwright paths, relative imports, and create-tool scripts → phase 0 thrash. |

**Architecture refinement (locked for implementers):**

Use a **strangler monorepo** in phase 0–2:

```text
oh-my-tools/                          # after TD-0-FORK
├── apps/
│   ├── web/                          # IT-Tools baseline (or root initially; rename when safe)
│   │   ├── src/                      # existing IT-Tools app (tools, pages, router)
│   │   ├── package.json
│   │   └── vite.config.*
│   └── desktop/
│       ├── package.json              # thin Tauri app package; depends on web dist / dev URL
│       └── src-tauri/                # tray, hotkey, store, (later) local_server, plugins
├── packages/                         # empty or stub until extraction earns its keep
│   ├── tool-registry/                # extract at TD-2-REG (or keep under apps/web/src/registry until then)
│   ├── tool-core/                    # extract pure algos only when shared with Worker path
│   ├── plugin-sdk/                   # phase 3
│   ├── plugin-runtime/               # phase 3–5
│   └── shared-types/                 # phase 2+ shared ToolDefinition types
├── plugins/{builtin,examples}/       # phase 3+ only
├── docs/{00-product,01-architecture,02-plugin-spec,03-security,04-development,05-release,adr}/
├── tests/                            # e2e may stay under apps/web until CI stabilizes
├── scripts/
├── pnpm-workspace.yaml
├── LICENSE                           # GPL-3.0
└── README.md
```

**Rules:**

1. **Phase 0:** Prefer `apps/web` = forked IT-Tools with *minimal* path surgery; Tauri `devUrl` → Vite; `frontendDist` → web build. If renaming root → `apps/web` is high-friction, keep web at repo root until after TD-0-VERIFY, then move under workspace in a dedicated PR (`TD-0-WS` residual allowed).
2. **Do not** create empty package shells that nothing imports.
3. **TD-2-REG** may live in `apps/web/src/registry/` first; extract to `packages/tool-registry` only when Worker host needs the same types.
4. **Builtin five tools:** Prefer adapt/wrap upstream IT-Tools modules behind `ToolDefinition` rather than rewrite; pure-function extraction is for testability, not packaging purity.

### 2.2 Tauri 2 capability / process boundaries

| Assessment | Detail |
| --- | --- |
| Plan strength | Custom protocol default; minimal ACL; no shell; no dynamic native plugins. |
| Gap | No phase-gated capability matrix; process roles for tray/hotkey/store/server underspecified. |

**Process model (single binary, multi-subsystem):**

| Subsystem | Process/thread | Owns | Does not own |
| --- | --- | --- | --- |
| Tauri core + WebView | Main process | Window, tray, global shortcut, invoke ACL | Tool algorithms |
| Vue host | WebView | Registry, UI, Pinia, plugin host (JS) | Direct FS/shell |
| Local HTTP (phase 4) | Async task in Rust process | Static serve on `127.0.0.1:0` | Tauri command proxy, FS write |
| Worker plugin (phase 3) | Browser Worker in WebView | Pure compute | DOM, Tauri, network (default) |
| Iframe plugin (phase 5) | Sandboxed iframe | Own UI | Unmediated host APIs |

**Store boundary:**

- Persist: settings, hotkey, autostart, favorites IDs, recent IDs, theme, plugin enable flags, browser-server last status (not secrets).
- Never persist by default: tool input/output payloads, clipboard contents, plugin raw logs with user data.
- Prefer Tauri Store (or `tauri-plugin-store`) with **schema version** key for migrations; SQLite deferred until plugin index needs it.

**Capability matrix outline (implement in `apps/desktop/src-tauri/capabilities/` + ADR):**

| Capability / permission | Phase 0 | Phase 1 | Phase 2 | Phase 3 | Phase 4 | Phase 5 | Phase 6 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `core:default` / window show-hide | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Tray | — | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Global shortcut | — | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Single instance | — | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Autostart | — | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Store (settings) | optional | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Clipboard read/write | — | — | ✓ (desktop only) | gated | **desktop only** | gated | ✓ |
| Shell open URL (browser) | — | — | — | — | ✓ limited | — | — |
| FS scope: app data plugins dir | — | — | — | ✓ install path only | read static plugin assets | ✓ | ✓ |
| FS scope: arbitrary user files | **deny** | **deny** | **deny** | dialog-only if ever | **deny** | grant-gated | **deny** default |
| HTTP / network from app core | **deny** | **deny** | **deny** | **deny** | listen loopback only | **deny** | updater HTTPS only |
| Updater | — | — | — | — | — | — | ✓ if configured |
| Shell execute / sidecar arbitrary | **deny always** for third-party | | | | | | |

**Invariants:**

1. Capability files grow **only** when a story requires them; PR review checks diff of `capabilities/*.json`.
2. Browser mode WebView path is **not** used for the main window; browser has **zero** `invoke` surface.
3. Clipboard capability is available to the **host**, not injected into Workers without `clipboard.*` permission.

### 2.3 Tool registry interface & derivation

**ToolDefinition sketch (freeze for phase 2; types in `shared-types` or web registry):**

```ts
/** Locale-keyed or simple string; implementer picks one LocalizedText helper. */
type LocalizedText = string | { en: string; zh: string };

type ToolRuntime = "builtin" | "worker" | "iframe" | "native";

type ToolPermission =
  | "clipboard.read"
  | "clipboard.write"
  | "file.open"
  | "file.save"
  | "file.read"
  | "network.request"
  | "notification.show"
  | "storage.read"
  | "storage.write"
  | "sidecar.execute";

interface ToolDefinition {
  id: string; // stable, reverse-DNS preferred for plugins: com.example.base64
  name: LocalizedText;
  description: LocalizedText;
  keywords: string[]; // en + zh tokens for search
  category: string; // start as string union later
  icon: string;
  route: string; // single route path; registry owns route table
  runtime: ToolRuntime;
  permissions: ToolPermission[]; // empty for pure builtins
  supportsQuickPanel: boolean;
  supportsClipboardInput: boolean;
  /** Builtin Vue page loader; omitted for worker/iframe (host supplies shell). */
  component?: () => Promise<unknown>;
  /** Worker/iframe entry relative to plugin package; ignored for builtin. */
  entry?: string;
  /** MVP navigation: false hides from default nav but keeps route if deep-linked. */
  featured?: boolean;
  searchBoost?: number;
}

interface ToolRegistry {
  list(): ToolDefinition[];
  get(id: string): ToolDefinition | undefined;
  search(query: string, locale?: string): ToolDefinition[];
  /** Derived views — never hand-maintained parallel lists */
  routes(): Array<{ path: string; component: () => Promise<unknown> }>;
  sidebarItems(): ToolDefinition[];
  quickPanelCandidates(): ToolDefinition[];
  trayRecentCandidates(recentIds: string[]): ToolDefinition[];
}
```

**Derivation map (single source):**

| Consumer | Source fields | Rule |
| --- | --- | --- |
| Vue routes | `route`, `component` / plugin host route | Generate router entries from registry; no parallel `routes.ts` tool list |
| Sidebar / home cards | `list()` + `featured` / category | Filter disabled plugins |
| Search / command palette | `keywords`, `name`, `description` | zh+en; rank by `searchBoost` then recency |
| Favorites / recent | store of `id[]` | Resolve via `get(id)`; drop missing |
| Tray recent / quick | `supportsQuickPanel` + recent/favorites | Cap N items |
| Plugin list | `runtime !== "builtin"` | Install metadata overlay |

**IT-Tools bridge (phase 2 critical):**

1. Inventory upstream tool meta (name, path, keywords).
2. Adapter maps upstream tools → `ToolDefinition` (`runtime: "builtin"`).
3. **Anti-drift test (P2-T1):** assert every featured/MVP tool appears exactly once in registry-derived routes; fail if both legacy hard-coded menu and registry list diverge for the five tools.
4. Non-first-five tools may remain via adapter; MVP UX may de-emphasize without mass delete.

### 2.4 Plugin trust levels (Worker / Iframe / Native) & security

| Level | When | Trust | Install surface |
| --- | --- | --- | --- |
| Builtin | phases 0–2 | Same as app; still pure-offline algorithms | Compiled in |
| Worker | phase 3 default third-party | No DOM, no Tauri, no FS, no net default; timeout/cancel; permission-gated host bridges | `.toolpack` install |
| Iframe | phase 5 | Sandbox attrs + postMessage schema + sessionId; deny-by-default permissions | `.toolpack` with HTML entry |
| Native | out of scope for dynamic third-party | Compiled-in only if ever needed | **Not** dynamic load |

**Security rules to lock:**

1. Manifest JSON Schema v1 validated in **Rust** before any file lands in `installed/`.
2. Zip: path traversal deny, symlink deny, file count/size/total limits, optional hash field.
3. Install root: `~/Library/Application Support/ToolDock/plugins/{staging,installed,cache}` only.
4. `ToolExecutionContext` APIs are **proxies**; undeclared permission → reject (not stub success).
5. Worker script load: prefer blob URL or app-controlled asset protocol from validated install path — never `eval` remote URL.
6. Iframe: `sandbox` without `allow-same-origin` unless a documented exception ADR; always verify `event.source` and `sessionId`.
7. `sidecar.execute` / shell: **builtin trusted only**; never third-party Worker/Iframe.
8. Signing of `.toolpack`: optional later; integrity hash in manifest is MVP minimum (not a substitute for OS code signing).

### 2.5 Browser mode loopback threat model

**Assets:** static SPA + (phase 3+) validated plugin static files.  
**Not assets:** Tauri invoke, shell, arbitrary FS, plugin install API over HTTP.

| Threat | Mitigation |
| --- | --- |
| LAN exposure | Bind `127.0.0.1` only; reject `0.0.0.0` / non-loopback in config + tests |
| Port prediction | Port `0` OS assign; no fixed default port in docs as security control (still local-only) |
| Path traversal | Canonicalize under allow roots (app resource dir, plugin installed dir); deny `..` |
| Capability leak via HTTP API | **No** privileged REST/WS; static GET only |
| Browser ≠ desktop privilege | Feature-detect Tauri; clipboard/autostart/tray unavailable or degraded in browser |
| DNS rebinding / Host spoof | Allowlist `Host`: `127.0.0.1:*`, `localhost:*`; reject others |
| Local malicious process | Assume other local apps can hit loopback; design for **no secrets on wire**; no install/admin endpoints |
| CSRF to future APIs | Prefer never adding state-changing HTTP APIs; if added later, require unguessable token + SameSite discipline |
| Log leakage | No request body / tool payload logging |
| Plugin bypass | Serving plugin files ≠ granting permissions; permissions enforced in desktop host only |
| Resource leak | Single server instance; stop on quit; double-start idempotent |

**Phase coupling note:** Phase 4 static app serve is independent of plugins. Serving **plugin** assets in browser mode requires phase 3 install paths + same path guards; do not expose staging dirs.

### 2.6 Phase coupling / sequencing risks

| Risk | Severity | Mitigation |
| --- | --- | --- |
| Registry dual-write with IT-Tools menus | High for first usable | Adapter + anti-drift tests before TD-2-VERIFY |
| Early package extraction delays phase 2 | Medium | Keep registry in web app until Worker needs share |
| Phase 4 before 3 | Low | Allowed for static SPA only; tray browser actions must not claim plugin HTTP APIs |
| Phase 5 without solid Worker permissions model | Medium | Reuse permission matrix from phase 3; do not invent second ACL |
| TD-3-MIGRATE forces incomplete host | Medium | Host must support `runtime: "worker"` shell page before migrate story |
| Monorepo move + tray same PR | Medium | Story ownership: never parallelize destructive moves with tray |
| Clipboard capability added too early | Low | Phase 2 only; tests for non-persistence |
| Updater before CI gates | Low | TD-6-CI before bundle/updater |

**Sequencing refinement:** Prefer **3 → 4 → 5** when single-threaded. Parallel 4 after 2 is OK only for static server. **Do not** start 5 until permission model from 3 exists (even if Worker install is partial residual).

### 2.7 Missing ADRs / interface contracts (required before relevant phase code)

| Order | ADR / contract | Before story | Owner lane |
| --- | --- | --- | --- |
| 1 | ADR-000 Stack: Tauri 2 + Vue3 + pnpm + GPL fork | TD-0-DOCS | docs |
| 2 | ADR-001 Monorepo strangler (web vs desktop ownership) | TD-0-WS | docs |
| 3 | Capability matrix living doc + `capabilities/*.json` policy | TD-0-TAURI | desktop |
| 4 | ADR-002 Menubar lifecycle (hide vs quit, activation policy) | TD-1-TRAY | desktop |
| 5 | ADR-003 Unified Tool Registry + IT-Tools adapter | TD-2-REG | web |
| 6 | Interface: `ToolDefinition` / `ToolRegistry` (this review §2.3) | TD-2-REG | web |
| 7 | Store schema v1 (settings/favorites/recent) | TD-2-UX | web+desktop |
| 8 | ADR-004 Plugin trust ladder + permission catalog | TD-3-SDK | security |
| 9 | Interface: plugin `manifest.schema.json` v1 | TD-3-SDK | plugin-sdk |
| 10 | Interface: Worker host bridge + timeout policy | TD-3-RT | plugin-runtime |
| 11 | ADR-005 Desktop custom protocol vs browser loopback | TD-4-SERVER | desktop |
| 12 | Threat model: local HTTP (this review §2.5) → `docs/03-security/` | TD-4-SEC | security |
| 13 | Interface: iframe postMessage protocol v1 | TD-5-IFRAME | plugin-runtime |
| 14 | ADR-006 Release/signing residual policy | TD-6-SIGN | release |

Phase 0 minimum: ADR-000 + Mermaid overall architecture + capability policy stub. Others land with their stories — but **contracts above must exist before code that freezes APIs**.

### 2.8 Testability of acceptance criteria

| Strength | Gap / refinement |
| --- | --- |
| Test pyramid and phase matrices align with stories | Add **registry anti-drift** explicit case (already P2-T1 — keep mandatory) |
| Security fail-closed cases for install/server solid | Add **Host-header deny** + **non-loopback bind** cargo tests (P4) |
| Manual macOS residual for tray honest | Document activation policy (accessory vs regular) in P1 checklist |
| Pure tool tests offline | Assert **no `fetch`** in tool-core modules (optional CI grep) |
| Capability growth | Review checklist item: capability JSON diff in DoD (test-spec §8) — keep |
| Browser vs desktop | Feature matrix test: browser build must not import `@tauri-apps/api` invoke paths for privileged ops without guards |

Acceptance criteria in ralplan + test-spec are **implementation-testable** for phases 0–2. Stretch phases need the contracts in §2.7 to stay testable without rewriting host APIs.

---

## 3. Architecture refinements (summary for plan merge)

1. Strangler monorepo: web baseline first; packages on demand; no empty shells.
2. Phase-gated Tauri capability matrix; browser has no invoke.
3. Freeze `ToolDefinition` / derivation map; IT-Tools adapter + anti-drift tests.
4. Trust ladder + Rust-side install validation; context APIs permission-gated.
5. Loopback threat model: static-only, Host allowlist, no privileged HTTP.
6. Prefer 3→4→5; 4∥3 only for static SPA.
7. Ordered ADR/contract list before API freeze points.
8. Tests: Host-header, capability DoD, activation policy documented.

---

## 4. Risks (architect residual)

| ID | Risk | Impact | Mitigation | Residual OK? |
| --- | --- | --- | --- | --- |
| R1 | IT-Tools Vite/plugin versions clash with Tauri 2 | Phase 0 slip | Pin fork commit; upgrade in controlled PR | Yes, with evidence |
| R2 | Global hotkey / accessibility prompts on macOS | Phase 1 UX | Conflict error UX; manual checklist | Yes |
| R3 | Dual registry drift | First usable false green | P2-T1 hard gate | No — must pass |
| R4 | Worker load under custom protocol CSP | Phase 3 blocked | Spike in TD-3-RT; blob/asset strategy ADR | Soft residual |
| R5 | Local loopback abused by other apps | Data scrape of static UI only if open | No secrets/API; optional stop-on-idle later | Accept for static |
| R6 | Apple signing secrets missing | No notarized DMG | Soft-fail phase 6 already locked | Yes |
| R7 | Over-extraction to monorepo packages | Schedule thrash | Architect rule: extract on second consumer | Process |
| R8 | Iframe `allow-same-origin` mistakes | XSS escape | Default deny; security review on flags | Soft residual phase 5 |

---

## 5. What was deliberately not reopened

- Option A full IT-Tools fork + GPL-3.0
- First usable = end of phase 2
- Non-goals (cloud, marketplace, LAN `0.0.0.0`, dynamic native plugins, etc.)
- Quality-over-schedule / as-far-as-possible through 0–6

---

## 6. Plan file actions

| Action | File |
| --- | --- |
| Create | `.omx/plans/tooldock-ralplan-architect-review-v1.md` (this file) |
| Update | `.omx/plans/tooldock-ralplan-v1.md` — append non-material §15 Architecture Refinements (Architect) |

---

## 7. Handoff to Critic

Critic should verify:

1. Refinements do not expand scope or reintroduce native dynamic plugins / LAN share.
2. Capability matrix is least-privilege enough for clipboard + loopback.
3. Test-spec still covers refined Host-header / anti-drift requirements (add cases only if missing).
4. No contradiction between parallel phase 4 and plugin asset serving rules.

**Architect ready for Critic:** **Yes**  
**Verdict: approve**
