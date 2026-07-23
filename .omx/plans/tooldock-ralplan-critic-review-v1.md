# ToolDock Ralplan — Critic Review v1

| Field | Value |
| --- | --- |
| Review ID | `tooldock-ralplan-critic-review-v1` |
| Plan under review | `.omx/plans/tooldock-ralplan-v1.md` |
| Architect review | `.omx/plans/tooldock-ralplan-architect-review-v1.md` (**approve**) |
| Test plan | `.omx/plans/tooldock-test-spec-v1.md` (non-material hardenings applied in this gate) |
| Spec | `.omx/specs/deep-interview-tooldock-mvp.md` |
| Reviewer role | critic |
| Date (UTC) | 2026-07-23 |
| Sequential gate | 2 of 2 (after Architect) |
| **Verdict** | **approve** |

---

## 1. Verdict

**approve** — plan + architect refinements are implementation-ready for Ultragoal. No scope reopening, no non-goal reintroduction, no architecture contradiction that warrants **revise** or **block**.

Non-material test-spec gaps (Host-header deny case; registry anti-drift as an explicit hard gate; first-usable composite evidence) were tightened in `tooldock-test-spec-v1.md` during this review. Those changes do **not** alter non-goals, license path, phase ordering locks, or first-usable definition.

Architect work is **not** reopened. Residual risks remain acceptable when honesty rules below are enforced at story DoD / phase verify.

---

## 2. Review by focus area

### 2.1 Risk language honesty (signing residual, tray e2e limits)

| Claim | Assessment |
| --- | --- |
| Phase 6 soft-fail signing when secrets missing | **Honest.** Locked in deep-interview, ralplan §4/§11, P6-T8, architect R6. Must never invent credentials or claim notarized ship without secrets. |
| Unsigned DMG / Gatekeeper residual | **Honest and acceptable** for open-source personal/dev use; public “notarized” marketing claims are a hard stop without secrets. |
| Tray / hotkey / single-instance mostly manual | **Honest.** Test pyramid + §10 risks correctly refuse to fake green CI for OS tray. Residual “limited desktop e2e” is appropriate. |
| False-confidence trap | **Mitigated only if** `TD-2-VERIFY` requires **manual checklist evidence IDs**, not only `pnpm test` green. Critic hardening: first-usable composite gate in test-spec. |

**Critic rule for implementers:** Do not report phase 1 or first-usable as “fully automated green.” Report automated suite status + manual residual IDs executed (or blocked).

### 2.2 Testability of refined contracts

| Contract (Architect §15 / review) | Testable? | Status |
| --- | --- | --- |
| Host allowlist `127.0.0.1` / `localhost` | Yes via cargo HTTP tests | Was **missing explicit case** → added **P4-T11** |
| Non-loopback bind deny | Yes | Covered by **P4-T1** |
| Registry derivation single source | Yes | **P2-T1** |
| Anti-drift vs legacy IT-Tools menus/routes for five MVP tools | Yes; **must be hard fail** | Architect R3 residual **not** OK until pass → strengthened as **P2-T1** + **P2-T15** hard gate |
| Capability JSON least-privilege growth | Review DoD | Already in test-spec §8; keep |
| Browser zero `invoke` | Stretch; static/build guard | Soft residual phase 4+; optional matrix check noted |
| Worker install zip/path/schema | Yes | P3 matrix solid |
| Parallel phase 4 static-only vs plugin assets after 3 | Process + test | Plan §15.5 clear; no contradiction |

### 2.3 False confidence / missing acceptance tests

| Risk | Severity | Disposition |
| --- | --- | --- |
| Calling first usable complete when only P2 unit tests pass and tray never manually verified | High | **Fixed in test-spec:** composite first-usable gate requires P0+P1+P2 evidence |
| P2-T1 “derived from registry” without asserting legacy menu/route divergence | High | **Fixed:** anti-drift hard gate language |
| Host-header spoof accepted while path traversal tested | Medium (phase 4 stretch) | **Fixed:** P4-T11 |
| P2-T10 offline only “static/review” | Low | Acceptable; optional `fetch` grep remains non-blocking |
| Upstream residual “tools beyond first five not fully registry-normalized” misread as applying to MVP five | Medium process | Critic clarifies: residual is **non-MVP only**; five MVP tools must pass anti-drift |
| Phase 5 iframe e2e sparse | Soft residual | Accept for stretch; do not claim iframe complete without P5 suite |

No missing **mandatory** acceptance for phases 0–2 after hardenings.

### 2.4 Sequencing hazards after Architect refinements

| Hazard | Assessment |
| --- | --- |
| Day-0 mass monorepo move thrash | Controlled by strangler rule; residual `TD-0-WS` allowed after verify — **OK** |
| Phase 4 starting after phase 2 while phase 3 incomplete | Allowed for **SPA static only**; plugin asset serve waits for phase 3 paths — **consistent** |
| Phase 5 without phase 3 permission model | Blocked by deps (`TD-5-IFRAME` → `TD-3-VERIFY`) — **OK** |
| `TD-6-CI` parallel after `TD-2-VERIFY` | Safe; does not bypass first usable — **OK** |
| Destructive monorepo moves + tray same files | Single-owner note present — **OK** |
| Empty package shells | Forbidden by architect — **OK** |
| Capability growth before need | Phase-gated matrix + DoD capability JSON diff — **OK** |

No revise-worthy sequencing contradiction.

### 2.5 First-usable checkpoint enforceability

| Control | Present? | Critic note |
| --- | --- | --- |
| `allow_task_shrink: false` for phases 0–2 | Yes | Keep absolute for Ultragoal |
| `TD-2-VERIFY` mandatory story | Yes | Hard gate before any phase 3 story start |
| Explicit composite pass criteria | Was weak | **Added** to test-spec §5.1 First Usable Composite Gate |
| Automated anti-drift | Was soft | **Hardened** |
| Manual macOS evidence required | Was implied | **Made explicit** (checklist IDs in verify notes) |
| Shrink of five tools / menubar / registry | Forbidden | Aligns with deep-interview |

**Enforceable now** for Ultragoal: do not mark `TD-2-VERIFY` done without the composite gate.

### 2.6 Scope / non-goal integrity (Architect handoff checks)

| Check | Result |
| --- | --- |
| Refinements expand scope? | **No** |
| Dynamic native third-party plugins reintroduced? | **No** (compiled-in only; never dynamic) |
| LAN `0.0.0.0` / public share? | **Denied** |
| Clipboard least privilege | Host-only phase 2; not auto-injected to plugins |
| Loopback least privilege | Static-only; no Tauri proxy; no secrets on wire |
| Option A / GPL path reopened? | **No** |
| First usable redefined? | **No** (still end of phase 2) |

---

## 3. Blocking issues

**None.**

No **block** conditions met. No **revise** of ralplan v1 required for Ultragoal start.

---

## 4. Residual risks acceptable for Ultragoal

| ID | Residual | Accept? | Condition of acceptance |
| --- | --- | --- | --- |
| C-R1 | Apple signing / notarization absent | **Yes** | P6 residual docs; never fake secrets; do not claim notarized public release |
| C-R2 | Tray/hotkey/single-instance not CI-automated | **Yes** | Manual checklist IDs recorded at phase 1 and first usable |
| C-R3 | IT-Tools / Vite / Tauri version friction | **Yes** | Pin fork commit; controlled upgrade PR with evidence |
| C-R4 | Dual registry drift | **Only if P2-T15 fails** | Hard gate; first usable **cannot** complete with open C-R4 |
| C-R5 | Worker under custom protocol CSP | Soft phase 3 | Spike/ADR in TD-3-RT; residual OK if Worker path incomplete after first usable |
| C-R6 | Loopback readable by other local processes | **Yes** for static UI | No privileged HTTP API; no secrets/tool payloads on wire |
| C-R7 | Iframe sandbox flag mistakes | Soft phase 5 | Security review + P5 suite; incomplete iframe is acceptable residual |
| C-R8 | Non-MVP upstream tools not fully registry-normalized | **Yes** | **Must not** include the five MVP tools |
| C-R9 | Intel/Universal binary incomplete | **Yes** | Silicon-first artifact OK with residual note |

---

## 5. Non-material test-spec changes applied

1. **P2-T1** pass criteria tightened for derivation **and** no dual source for MVP tools.
2. **P2-T15** added: registry anti-drift hard gate (legacy menu/route vs registry for five tools).
3. **P4-T11** added: Host-header deny (`evil.com` / empty / non-allowlisted Host rejected).
4. **§5.1 First Usable Composite Gate** added: P0+P1+P2 evidence requirements; manual checklist IDs mandatory for `TD-2-VERIFY`.
5. Story mapping updated for P2-T15 / P4-T11; residual honesty note for tray e2e + signing.

---

## 6. What critic deliberately did not reopen

- Option A full IT-Tools fork + GPL-3.0
- First usable = end of phase 2
- Non-goals list
- Architect capability matrix / ToolDefinition sketches
- Quality-over-schedule policy

---

## 7. Ultragoal readiness

| Question | Answer |
| --- | --- |
| Consensus ready for Ultragoal implementation? | **Yes** |
| Plan file needs v2? | **No** (non-material only) |
| Product code in this gate? | **No** |
| Next agent action | Ultragoal / execution from phase 0 stories with first-usable hard gate |

**Verdict: approve**

---

## 8. Files written / updated

| Action | File |
| --- | --- |
| Create | `.omx/plans/tooldock-ralplan-critic-review-v1.md` (this file) |
| Update | `.omx/plans/tooldock-test-spec-v1.md` (non-material hardenings only) |
