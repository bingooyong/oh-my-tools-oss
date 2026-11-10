# ToolDock Handoff

## 2026-11-10 - Colima/dsh controls, settings and stable App installation delivered

- User approved creating/planning/implementing the task and continuing installation. Added Colima Start/Stop and the fixed dsh template Start/confirmed Stop; reliable retained settings window; actual SMAppService login state; persisted component visibility, per-service startup, dsh directory and skip-build options. Menu-bar label stays icon-only.
- **Live installed App PID 88072**: `/Applications/MacDevPilot.app`. Signature and executable hashes match the verified universal package. Previous PID4754 quit normally; rollback bundle `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools/apps/mac-devpilot/build/Maintenance-20261110-142126/MacDevPilot.app` remains. Future automated checks must use fake harnesses and must not drive/replace this user App.
- Delivery: `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools/apps/mac-devpilot/build/Controls-20261110-162544/MacDevPilot-0.1.0-macos-universal.zip`. Local ad-hoc only; no commit/push/publication. Installation enabled neither login registration nor service auto-start.
- Fresh verification: **196 Core tests / 20 suites**, focused100/11, Swift6 warnings-as-errors, Debug/Release×arm64/x86_64, UITest compile, strict format/Ruff/ShellCheck/plist/diff, bundle/helper/universal signatures/licenses all PASS. Machine record: `apps/mac-devpilot/docs/evidence/Lifecycle/verification.json`; independent review and8 previews beside it.
- Actual isolated accessory-App harness verifies the production settings presenter visible/key/active, close/reopen/reuse, preferences retained and actual native Stop/Cancel buttons. Cooperative `NSApp.activate()` left the window inactive; show/front then documented `activate(ignoringOtherApps:true)` fixed it. SDK deprecation is future-only; warnings stay errors. No harness-only activation fallback remains.
- dsh integration uses its own socket/directory/port and preserves a sibling session. Real host read-only probe: Colima running; dsh session/3080 present, HTTP401; **prepareStop ready**, never submitted. No real lifecycle mutation, business-log/token/patch-content reads or profile/source changes.
- Read `.trellis/spec/mac-devpilot/native/lifecycle-settings.md` and ADR-007. Launch is a finite validated tmux/env/pnpm/Node template; clears PNPM_HOME and disables dependency precheck/Corepack network. Stop is an expiring one-use exact detached-pane/UID/cwd/foreground/listener proof followed by one C-c and re-probe; no force or ownership claim. Stop-only existing standalone pnpm compatibility uses strict store layout + metadata/file stamps.
- Tool discovery includes bounded stable NVM versions and known user bins. Shared refresh publishes before completing so startup joining menu queries cannot miss state. Unknown/corrupt execution settings remain inactive; hiding components never changes service state.
- `smoke.py` now always bundle/helper-only because App launch can honor saved startup. Production menu-bar UITest is explicitly BLOCKED before launch; actual menu click/Command-comma/VoiceOver, real login registration and Intel runtime remain unverified. Failed dsh start without a provable listener is preserved and not automatically stoppable.
- Task archived with `--no-commit`. Complete generic Runner/IPC/ownership/YAML and DP-05/06/08/product gates remain pending. Preserve all unrelated dirty work.

---

## 2026-11-10 - Colima/dsh maintenance and compact native UI delivered

- User requested two usable tasks, then a CC Switch-inspired compact interface. Both scoped tasks completed: Colima default status/explicit start; external dsh session/TCP/HTTP status with safe copyable startup recipe. No dsh lifecycle takeover.
- Icon-only hammer remains. Menu uses 350pt adaptive material, icon rows, separate dsh evidence columns, collapsed details and matching Settings. Four exact SwiftUI offline previews are in `apps/mac-devpilot/docs/evidence/Maintenance/UI/`.
- Fresh evidence: **144 tests / 14 suites**, targeted 56/6, warnings-as-errors, Debug/Release × arm64/x86_64, UITests compilation, strict format, bundle/helper, universal ad-hoc signatures/licenses and independent review pass. Machine record: `apps/mac-devpilot/docs/evidence/Maintenance/verification.json`.
- Real read-only runtime result: Colima Running; dshweb and TCP3080 present; HTTP401 (needs authentication). HEAD is required: isolated GET without body progress stalled in URLSession. No real Colima/dsh lifecycle, log/token/profile reads or source modifications.
- New live App PID **4754**: `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools/apps/mac-devpilot/build/Maintenance-20261110-142126/MacDevPilot.app`. After verification, local delivery normally quit prior owned scaffold PID18603 and launched the new bundle, following the standing request to see the App in the menu bar. Old `build/MacDevPilot.app` remains intact for rollback. **Future automated checks must not replace/drive this new user App.**
- Universal ZIP: `/Users/example/Code/01Code/github.com/bingooyong/oh-my-tools/apps/mac-devpilot/build/Maintenance-20261110-142126/MacDevPilot-0.1.0-macos-universal.zip`. Local ad-hoc only, no publication.
- Read `.trellis/spec/mac-devpilot/native/maintenance.md` and `colima.md`. Dashboard uses Combine because existing Observation<Value> conflicts with @Observable macro; immediate menu reopen retries cancelled queries. Runtime grants fixed lsof path independently; HTTP has no proxies/cookies/cache/redirects/body collection and uses narrow 127.0.0.1 ATS exception.
- Native menu click/VoiceOver and Intel runtime are still unverified; offline previews and launch are not those proofs. Full DP-05/06/08 and product gates remain open. No commit/push; preserve dirty worktree.

---

## 2026-11-10 - DP-05 safe Core slice verified; lifecycle prerequisites still pending

- DP-05 remains **in_progress**, not completed or archived. Prior draft incorrectly allowed optional authorization/ownership checks; current adapter is strictly read-only and all lifecycle calls reject without executing. The bundled Runner still accepts only metadata.
- Added mandatory-peer LaunchAuthorizationBroker with live injected IdentityProviding, broker-owned digest, permanent revocation, close/expiry/reentry checks and bounded replay history. This is an in-memory Core component, **not authenticated App/Runner IPC**.
- TmuxProcessAdapter now has strict ID/name parsing, explicit socket, `-N`, `/dev/null` config, ToolLocator and External/Unknown evidence. Actual tmux 3.6a experiment proved literal TAB in `-F` becomes `_`; parser uses `|`. Standalone `;` still separates tmux commands: never forward arbitrary service argv through tmux; carry only controlled Runner request IDs.
- New repeatable experiment: `python3 apps/mac-devpilot/scripts/verify-tmux-argv.py`, 9 checks pass with unique private socket and finite helpers that exit naturally. No real services/ports/credentials or default socket touched.
- Fixed two verification regressions in child `11-10-dp05-runtime-regressions`: StreamDrainer reports completion only after DispatchIO cleanup closes FD; encoded NUL file URLs reject while literal percent filenames remain valid. Evidence includes original failures and successful final regression run.
- Fresh verification: **100 tests / 9 suites** with warnings-as-errors (`--no-parallel` isolates descriptor-count checks), four Debug/Release × arm64/x86_64 builds, bundle/helper, strict Swift format, Ruff lint/format and independent review pass. See `apps/mac-devpilot/docs/evidence/DP-05/verification.json`.
- Live icon-only user App PID **18603** still runs at `apps/mac-devpilot/build/MacDevPilot.app/Contents/MacOS/MacDevPilot`; do not replace/relaunch it during checks. Current build smoke used `appLaunched=false`.
- **Next: DP-06 and DP-08 prerequisites under ADR-003, then finish DP-05 IPC/private launch records/identity/health/log/stop/restart.** ADR-005 only separates native UI acceptance; it does not waive service ownership prerequisites. Read `.trellis/spec/mac-devpilot/native/tmux-authorization.md` and `processes.md` first.
- No commit/push/publication; preserve dirty worktree and existing unrelated web changes. DP-01 native menu/Settings/VoiceOver and Intel runtime remain pending.

---

## 2026-11-09 - DP-04 Colima adapter verified; live icon-only App preserved

- DP-04 completed and archived at `.trellis/tasks/archive/2026-11/11-09-dp-04-colima-adapter/` without commit. Colima 0.10.1 research is in its `research/colima-cli.md`; no real Colima/dsh/3080 command or lifecycle mutation was run.
- Added `ColimaAdapter.swift` and `ColimaAdapterTests.swift`: NDJSON/array fixtures, canonical raw profile IDs, complete Running status corroboration, per-profile locks, structured start/stop/restart, 120s bound, post-operation re-probe and typed failures.
- Fresh evidence: Colima focused **12/12**, Core full **72 tests / 7 suites**, Swift 6 warnings-as-errors, Swift-format strict, git diff check and Debug/Release × arm64/x86_64 builds pass. See `apps/mac-devpilot/docs/evidence/DP-04/verification.json`.
- Live icon-only App PID **18603** remains untouched at `apps/mac-devpilot/build/MacDevPilot.app/Contents/MacOS/MacDevPilot`. Do not relaunch it during future checks.
- Next implementation task is DP-05 (Runner/tmux ownership). DP-01 native menu/Settings click acceptance, DP-05/06 ownership and full product gates remain incomplete. Preserve the dirty worktree.

---

## 2026-11-09 - DP-03 verified; live icon-only App

- Latest user requirement is menu bar **icon only** because space is limited. The hammer Image is the entire status label; keep the accessibility name without restoring visible text.
- Live user App PID **18603** remains at `apps/mac-devpilot/build/MacDevPilot.app/Contents/MacOS/MacDevPilot`. It was not terminated or replaced during DP-03 verification. The earlier running ZIP is `build/MacDevPilot-0.1.0-macos-universal-icon-only-20261109-151853.zip` under the app project.
- DP-03 completed and archived at `.trellis/tasks/archive/2026-11/11-09-dp-03-process-executor/`, without commit. Added controlled tools/paths/environment/identity-bound command grants, held-child Process execution, redaction and private rolling journal.
- Fresh evidence: **60 tests / 6 suites**, warnings-as-errors; targeted executor 10 and redaction 14 pass; Debug/Release × arm64/x86_64, universal Release package, signature/helper/licenses, Swift-format/ShellCheck/Ruff/C checks pass. Independent review has no remaining actionable finding. See `apps/mac-devpilot/docs/evidence/DP-03/verification.json`.
- Final source is packaged separately at `apps/mac-devpilot/build/DP-03-20261109-155957/MacDevPilot.app`, with `MacDevPilot-0.1.0-macos-universal.zip` beside it. This new bundle passed bundle-only smoke; it was not launched, preserving the live menu bar App.
- Read `.trellis/spec/mac-devpilot/native/processes.md` before changing execution: never Foundation Process.terminate (documented subtasks), only owned positive PID + fresh identity + SIGTERM. Ignored TERM stays supervised and reports cleanupPending; incomplete pipes have bounded drain. Residual path/identity TOCTOU is documented.
- No real Colima/dsh/3080 mutation, no config persistence/service UI wiring, no new dependency, commit, push or publication. DP-01 menu/Settings click acceptance remains unverified; next implementation task is DP-04 under ADR-005. Preserve the dirty worktree.

---

## 2026-11-09 - Live App and DP-03 in progress

- User asked to compile/build/package and see the menu bar App first, then corrected the menu label to **icon only** because menu bar space is limited. Keep only the hammer SF Symbol; retain DevPilot accessibility label. Do not restore visible text.
- Release universal app built, ad-hoc signature verified, packaged and launched. Live user App PID **18603** at `apps/mac-devpilot/build/MacDevPilot.app/Contents/MacOS/MacDevPilot`; do not kill/relaunch it as part of automated tests. The previous owned PID 3329 was intentionally replaced for the requested UI change.
- Latest icon-only ZIP: `apps/mac-devpilot/build/MacDevPilot-0.1.0-macos-universal-icon-only-20261109-151853.zip`; build/package/launch evidence: `apps/mac-devpilot/docs/evidence/DP-03/icon-only-app-launch.json`. App remains a UI scaffold; service controls not wired.
- DP-03 is active and in_progress, with ToolLocator/PathResolver/CommandPolicy, ProcessExecutor and diagnostic journal source added but full tests/review still underway. Do not mark this task complete or confuse early App build with executor acceptance.
- Apple NSTask.h documents Process.terminate as including subtasks: prohibited for DP-03. Owned positive PID + fresh fingerprint + direct SIGTERM only. No real Colima/dsh/3080 mutation.

---

## 2026-11-09 - Mac DevPilot DP-02 verified

- User requested continued Trellis implementation. DP-02 completed and archived at `.trellis/tasks/archive/2026-11/11-09-dp-02-domain-contracts/`; DP-00 remains completed. No new commits, pushes or publication.
- Core now has typed domain/contracts, evidence-based state reduction, single-flight lifecycle coordination, read-only reconciliation, launch/ownership DTOs, and validated YAML/config snapshots with trust digests.
- Yams 6.2.2 is pinned to `a27b21e0c81c5bf42049b897a62aaf387e80f279` in Core and Xcode Package.resolved. Internal CYaml event preflight limits bytes/events/depth before recursive decoding; no `.build` import paths. Both dependency license notices ship in App Resources.
- Fresh verification: **29 Swift Testing tests / 3 suites**, Swift 6 warnings-as-errors, Debug/Release × arm64/x86_64, App/helper smoke, universal local ad-hoc package, and static checks pass. Evidence: `apps/mac-devpilot/docs/evidence/DP-02/verification.json` and `apps/mac-devpilot/docs/ACCEPTANCE.md`.
- Artifact: `apps/mac-devpilot/build/MacDevPilot.app`; app/helper contain both architectures, signature and bundled notices verified. The GUI remains a scaffold; no service controls or persistence are wired.
- DP-01 remains in_progress: native XCUITest compiled/launched App, accessory activation assertion passed. An app-owned MenuBarItem titled DevPilot was found with 0×0 frame; click reports not hittable (exit 65), so Settings opening remains unverified. Do not attribute this conclusively to permissions or claim full G-11. No TCC or desktop settings were changed.
- ADR-005 explicitly permits pure Core progression while UI acceptance remains pending. Next safe work: start `.trellis/tasks/11-09-dp-03-process-executor`, read its context plus `.trellis/spec/mac-devpilot/native/domain.md`, then implement 03.1 policy/tool discovery tests followed by the held-child executor.
- Xcode builds share `apps/mac-devpilot/build/SourcePackages` and use `-skipPackageUpdates`. SDK filesystem cache was stalling on this host; verifier scripts pass `SDK_STAT_CACHE_ENABLE=NO`, confirmed in Xcode's CoreBuildSystem.xcspec. Swift concurrency/warnings checks remain enabled.
- Existing Colima/dshweb/3080 were never started, stopped or signaled. Continue with fake executors and isolated test-owned resources; real business lifecycle actions still require explicit authority. Full `verify.sh all` remains BLOCKED until later DP tasks.

---

## 2026-11-09 - Mac DevPilot review and implementation start

- User approved `review and start`; work is on local branch `feat/mac-devpilot`, with no new commits or remote publication.
- DP-00 completed and archived under `.trellis/tasks/archive/2026-11/11-09-dp-00-baseline/`. Evidence: `docs/mac-devpilot/planning/baseline.md`.
- DP-01 is the active Trellis task. Native App/Core/Runner, scripts and CI are implemented under `apps/mac-devpilot/`; Core tests, Debug/Release × arm64/x86_64, bundle/helper checks, owned-App launch smoke, and local universal ad-hoc packaging passed.
- Build artifact: `apps/mac-devpilot/build/MacDevPilot.app`. Evidence and exact limitations: `apps/mac-devpilot/docs/ACCEPTANCE.md` and `docs/evidence/DP-01/verification.json` within that app project.
- DP-01 remains `in_progress` because actual menu/Settings interaction is unchecked; the automation process reports `AXIsProcessTrusted=false`. No permission prompt was requested. Do not claim full UI/VoiceOver/Dock interaction or G-01–G-12 completion.
- Continue by resolving/documenting the remaining DP-01 UI verification, then start DP-02. Service controls and config persistence are not implemented; Runner accepts only exact `--help`/`--version` and rejects launch requests.
- Existing Colima default, tmux `dshweb`, and node listener 3080 are external. No real service was started/stopped or signaled. Do not reuse the dsh helper script that kills port occupants.
- Host audit: macOS 26.6.2 arm64, Xcode 27.2, Swift 6.4.2, Colima 0.10.1, tmux 3.6a. Host pnpm 12.15.0 differs from dsh's declared 11.28.5; patch values and business logs were not read.
- Safe verification: `apps/mac-devpilot/scripts/verify.sh scaffold`. Full `all`/contract/integration/UI suites deliberately return BLOCKED until implemented. Preserve all other worktree changes.

---

## 2026-08-13 - tooldock-web 服务注册与 bingoo 服务管理

### Current Result

- 本仓库 dev server 已注册为本机常驻服务 `tooldock-web`，用 `bingoo services` 管理：
  - 端口 **51174**（避开其他项目常用的 5174/8000），地址 `http://localhost:51174/`
  - 启动命令：`apps/web` 下直接跑 `./node_modules/.bin/vite --port 51174 --strictPort --host localhost`
  - **不要**用 `pnpm --filter it-tools exec vite ...` 方式做常驻服务：pnpm 在无 TTY 下会触发 deps 检查并失败（`ERR_PNPM_ABORTED_REMOVE_MODULES_DIR_NO_TTY` / `approve-builds`），必须直接调用 vite 二进制
  - 健康检查 URL 用 `http://localhost:51174/`（`--host localhost` 绑定 IPv6，`127.0.0.1` 探不通）
- bingoo 是本机通用服务管理器（类 brew services），命令：`bingoo services start|stop|restart|list|info <name>`，`add <name> --cmd ... --workdir ... [--url ...]` 注册。配置在 `~/.config/bingoo/services/*.conf`，skill 文档在 `~/.config/opencode/skills/bingoo-services/SKILL.md`
- 本机性能排查（2026-08-13）：卡顿根因是 AI_API_Atlas 的 `.claude/hooks/check-java-compile.sh` hook 每次编辑 Java 文件同步触发 `mvn compile`，并发堆积 81 个残留进程（约 3.2GB）挤爆 swap。已全部清理，内存空闲恢复 61%，负载 73→3.9

### Resume

```bash
# 启动/停止/查看 dev server
bingoo services start tooldock-web
bingoo services stop tooldock-web
bingoo services list

# 常规开发验证
pnpm --dir apps/web typecheck
pnpm --dir apps/web exec vitest run --environment jsdom
```

Open:

- `http://localhost:51174/`

### Important Paths

- 服务配置：`~/.config/bingoo/services/tooldock-web.conf`
- 服务日志：`apps/web/_runtime/tooldock-web.log`
- bingoo 脚本：`~/.local/bin/bingoo`（bash，无第三方依赖）
- bingoo 文档：`~/.config/bingoo/README.md`

### Constraints And Remaining Checks

- 本次无代码改动（无 `apps/web` 源码修改），仅注册了本机服务；worktree 保持原样（含 2FA/converter 未提交改动）。
- ai-service(8083) 与 bms(28080) 两个 Spring Boot 服务在性能排查后已不在运行，需要时用 bingoo 重新注册拉起（本次未注册，属待办）。
- `check-java-compile.sh` hook 的并发堆积风险仍在，建议后续加锁/超时或改为异步，否则长期使用会再次卡机。

---

## 2026-08-07 - 2FA multi-account and account converter

### Current Result

- `/2fa` is implemented as a separate multi-account TOTP tool. `/otp-generator` remains unchanged.
- `/cpa-sub2api-converter` now accepts CPA auth JSON, prose followed by consecutive JSON objects, individual sub2api account objects, and full `accounts` bundles emitted by GPTSession2CPAandSub2API-style tools.
- Vue/TypeScript errors across `apps/web` were reduced to zero.
- No OMX execution mode is active at handoff time.

### Resume

```bash
pnpm --filter it-tools exec vite --port 5174 --strictPort --host 127.0.0.1
pnpm --dir apps/web typecheck
pnpm --dir apps/web exec vitest run --environment jsdom
```

Open:

- `http://127.0.0.1:5174/2fa`
- `http://127.0.0.1:5174/cpa-sub2api-converter`

### Important Paths

- `apps/web/src/tools/2fa/`: 2FA UI, parsers, storage, QR decoder, tests, and Playwright coverage.
- `apps/web/src/tools/cpa-sub2api-converter/`: browser-local account conversion and regression tests.
- `docs/handoffs/2026-08-05-2fa-multi-account.md`: task-specific history and completed implementation status.
- `docs/ai-knowledge/`: stable project memory, rules, troubleshooting, and reusable patterns.

### Validation Evidence

- `pnpm --dir apps/web typecheck`: passed with zero errors.
- `pnpm --dir apps/web exec vitest run --environment jsdom`: 53 files and 237 tests passed.
- Targeted ESLint for changed converter and type-fix files: passed.
- `pnpm --dir apps/web exec vite build`: passed; only existing third-party and chunk-size warnings remained.
- `git diff --check`: passed.
- Local converter route returned HTTP 200 on port 5174.

### Constraints And Remaining Checks

- The worktree is intentionally dirty and not committed. Preserve all current edits and review them as one feature set before committing.
- Real OAuth credentials were pasted into the conversation. They were not written to repository files or tests; the operator must rotate or revoke them outside this repository.
- Full repository lint was previously not green because of existing errors in command palette, dashboard, workflows, plugin, and converter-core-adjacent files. Touched-file lint is green; do not claim full lint is green without rerunning it.
- The 2FA Playwright spec exists but was not freshly rerun during final handoff. Run it before release.
- `localStorage` persistence is origin-scoped and plaintext. Clearing site data, changing origin, or uninstalling can remove accounts; exports also contain plaintext TOTP seeds after explicit confirmation.
- Build warnings about browser-externalized Node modules, third-party `eval`, large chunks, and two PWA files excluded from precache are pre-existing and non-blocking for this task.

### Next Safe Check

```bash
pnpm --dir apps/web exec playwright test src/tools/2fa/two-factor-authenticator.e2e.spec.ts
```

Then review `git diff`, rerun `git diff --check`, and create scoped Conventional Commits without reverting unrelated worktree changes.
