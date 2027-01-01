# Journal - lvyong (Part 1)

> AI development session journal
> Started: 2026-11-09

---



## Session 1: Mac DevPilot review, baseline and native scaffold
<!-- trellis-session: v=2 fp=96fc30359ec1401d -->

**Date**: 2026-11-09
**Task**: Mac DevPilot review, baseline and native scaffold
**Package**: mac-devpilot
**Branch**: `feat/mac-devpilot`

### Summary

Reviewed the plan, completed read-only DP-00, implemented and verified DP-01 scaffold; interactive UI acceptance remains pending.

### Main Changes

- Native Swift App/Core/Runner plus local build, diagnostic and verification scripts.

### Git Commits

(No commits - planning session)

### Testing

- [OK] Core 2 tests; Debug/Release x arm64/x86_64; helper, owned-App startup and ad-hoc universal package verified.

### Status

[OK] **Completed**

### Next Steps

- Finish DP-01 interactive UI verification before DP-02; no real service mutations are authorized.


## Session 2: Mac DevPilot DP-02 contracts and native UI verification
<!-- trellis-session: v=2 fp=53510c9068ffd079 -->

**Date**: 2026-11-09
**Task**: Mac DevPilot DP-02 contracts and native UI verification
**Package**: mac-devpilot
**Branch**: `feat/mac-devpilot`

### Summary

DP-02 implemented, independently reviewed, verified and archived without committing. DP-01 menu interaction remains unverified after native XCUITest found a zero-size non-hittable menu item.

### Main Changes

- Typed domain/protocols, state reducer, actor single-flight and read-only reconciliation; config YAML/schema/token/loopback/digest contract with pinned Yams and bounded CYaml preflight.
- Native UI target and labels, dependency license resources, shared package cache and SDK stat-cache workaround; local universal ad-hoc artifact rebuilt.

### Git Commits

(No commits - planning session)

### Testing

- [OK] 29 Swift Testing tests in 3 suites; Swift 6 warnings-as-errors; Debug/Release x arm64/x86_64; App/helper smoke; universal executable architectures, ad-hoc signature and license copies verified.
- [OK] Swift-format, ShellCheck, Ruff, git diff --check and Trellis context validation passed. Native UI exit 65: menu item matched but frame 0x0/not hittable; Settings unverified.

### Status

[OK] **Completed**

### Next Steps

- Start DP-03 from the completed Core baseline under ADR-005; keep DP-01 UI acceptance open and do not touch real Colima/dsh/3080 services.


## Session 3: DP-03 executor verified and icon-only App packaged
<!-- trellis-session: v=2 fp=e224585ebfde17d1 -->

**Date**: 2026-11-09
**Task**: DP-03 executor verified and icon-only App packaged
**Package**: mac-devpilot
**Branch**: `feat/mac-devpilot`

### Summary

DP-03 complete: 60 tests, four architecture/configuration builds, independent review; live icon-only App preserved.

### Main Changes

- Added identity-bound command policy, bounded process execution, redaction and private rolling journal.
- Kept menu bar label icon-only; packaged final universal Release separately without restarting live App.

### Git Commits

(No commits - planning session)

### Testing

- [OK] 60 tests / 6 suites with warnings-as-errors; Debug/Release x arm64/x86_64; signed package/helper/licenses and static checks pass.

### Status

[OK] **Completed**

### Next Steps

- DP-04 Colima adapter with fake lifecycle actions; DP-01 native menu/Settings interaction remains separate.


## Session 4: DP-04 Colima adapter verified
<!-- trellis-session: v=2 fp=80f50f110291b0f6 -->

**Date**: 2026-11-09
**Task**: DP-04 Colima adapter verified
**Package**: mac-devpilot
**Branch**: `feat/mac-devpilot`

### Summary

DP-04 complete: 12 focused Colima tests, 72 full Core tests, four architecture/configuration builds; no real Colima lifecycle mutation.

### Main Changes

- Added canonical profile parsing, status corroboration, per-profile locks, post-operation reprobe and typed failure handling.

### Git Commits

(No commits - planning session)

### Testing

- [OK] Colima 12/12 and Core 72/7 pass with Swift 6 warnings-as-errors; strict format, diff check and Debug/Release arm64/x86_64 builds pass.

### Status

[OK] **Completed**

### Next Steps

- DP-05 Runner/tmux ownership and dsh lifecycle; DP-01 native UI click acceptance remains separate.


## Session 5: DP-05 authorization/read-only slice and verification regressions
<!-- trellis-session: v=2 fp=464680ad787670d0 -->

**Date**: 2026-11-10
**Task**: DP-05 authorization/read-only slice and verification regressions
**Package**: mac-devpilot
**Branch**: `feat/mac-devpilot`

### Summary

DP-05 stays in_progress. Live icon-only App PID 18603 preserved. No real dsh/Colima/default tmux/3080 mutations, no commit or publication.

### Main Changes

- Mandatory-peer authorization broker and strict read-only tmux discovery; lifecycle remains disabled pending DP-06/08 and authenticated Runner transport.
- Verified tmux argv on private sockets; standalone semicolon is command grammar, TAB format sanitizes to underscore.
- Fixed descriptor cleanup completion race and percent-encoded NUL path validation; regression child archived without commit.

### Git Commits

(No commits - planning session)

### Testing

- [OK] 100 Swift Testing tests / 9 suites, warnings-as-errors; four Debug/Release arm64/x86_64 builds; bundle-only smoke; strict Swift format and Ruff pass.

### Status

[OK] **Completed**

### Next Steps

- Implement DP-06 and DP-08 prerequisites, then finish DP-05 Runner IPC, private ownership, health and lifecycle.


## Session 6: Colima/dsh maintenance and compact native UI delivered
<!-- trellis-session: v=2 fp=c5b314fe975fe591 -->

**Date**: 2026-11-10
**Task**: Colima/dsh maintenance and compact native UI delivered
**Package**: mac-devpilot
**Branch**: `feat/mac-devpilot`

### Summary

Delivered two usable menu features and CC Switch-inspired visual polish; universal app locally upgraded to PID4754, old bundle retained.

### Main Changes

- Colima default status/start; independent external dsh session/TCP/HEAD checks; safe saved startup recipe.
- 350pt native material menu, disclosure details, adaptive light/dark UI and matching Settings.

### Git Commits

(No commits - planning session)

### Testing

- [OK] 144 tests/14 suites; focused56/6; four architecture/configuration builds; UITests compiled; strict format; ATS/runtime smoke; 4 offline previews; independent review; universal signed bundle and ZIP.

### Status

[OK] **Completed**

### Next Steps

- Full DP05/06/08 and native click/VoiceOver/Intel runtime remain pending; preserve live App PID4754 and dirty worktree.


## Session 7: DevPilot lifecycle controls, settings and installed App
<!-- trellis-session: v=2 fp=dfb82ff18c31793b -->

**Date**: 2026-11-10
**Task**: DevPilot lifecycle controls, settings and installed App
**Package**: mac-devpilot
**Branch**: `feat/mac-devpilot`

### Summary

Implemented and verified Colima/dsh Start/Stop, reliable native Settings, login/service startup and visible components; installed and launched /Applications/MacDevPilot.app without changing real services or login registration.

### Main Changes

- Fixed service template with verified single-use dsh Stop; native settings focus repair; persistent preferences and controlled NVM discovery.

### Git Commits

(No commits - planning session)

### Testing

- [OK] 196 Core tests/20 suites; focused100/11; real isolated tmux lifecycle; native Settings/Stop/Cancel; 4 builds, UI compile, lint, universal package and installation PASS.

### Status

[OK] **Completed**

### Next Steps

- Use installed App; full generic Runner/IPC/YAML gates and native menu/VoiceOver/Intel/real-login interaction remain pending.


## Session 8: DevPilot Ports planning and source audit
<!-- trellis-session: v=2 fp=51355ef6e5722dd0 -->

**Date**: 2026-11-10
**Task**: DevPilot Ports planning and source audit
**Package**: mac-devpilot
**Branch**: `main`

### Summary

Planned native TCP listener management from supplied PRD/SDD; user chose default read-only termination. Created eight children, reused DP-06, froze compatibility/privacy/audit/storage contracts; planning awaits final implementation approval.

### Main Changes

- Added parent PRD/design/ui-design/implementation/DAG/ADR008,12-requirement16-gate matrix and official macOS/lsof research; preserved four existing dirty files.

### Git Commits

(No commits - planning session)

### Testing

- [OK] Planning only:10 task contexts valid, DAG acyclic, source snapshot matches, independent critic OKAY. No product tests/builds or real service actions.

### Status

[OK] **Completed**

### Next Steps

- After user approves the final plan, start PORT-02 models/parser; use existing safe fixture and no production service mutations.


## Session 9: Ports local release and menu icon design
<!-- trellis-session: v=2 fp=5431ea06ab9b4157 -->

**Date**: 2026-11-11
**Task**: Ports local release and menu icon design
**Package**: mac-devpilot
**Branch**: `feat/devpilot-ports`

### Summary

Completed Ports local release, native acceptance, packaging/install with rollback, and 11 task archives; created requested D-shaped menu icon design only.

### Main Changes

- Installed Release universal MacDevPilot 0.1.0 at /Applications/MacDevPilot.app; preserved complete preferences and private rollback.
- Archived 11 Ports task records with --no-commit; original broader product tasks remain active.
- User deferred actual VoiceOver announcement acceptance; G16b stays DEFERRED-user.
- Designed D-shaped console menu icon: 18/16pt SVG, black/white 1x/2x PNG, and contextual mockup; no product replacement.

### Git Commits

(No commits - planning session)

### Testing

- [OK] 393 Core tests / 38 suites, four build combinations, real owned TERM/private-tmux integration, and current mandatory native gates PASS; source hashes unchanged.
- [OK] Universal package/install signature, architectures, licenses, helper refusal, ZIP/hash and preference preservation PASS; 94 document links and 11 archived contexts PASS.

### Status

[OK] **Completed**

### Next Steps

- Optional later icon implementation after user reviews design; VoiceOver, Intel/macOS14 runtime and actual login registration remain separately unverified.


## Session 10: Generic service catalog and shareable DMG delivered
<!-- trellis-session: v=2 fp=2074d4b2a03e928a -->

**Date**: 2026-11-12
**Task**: Generic service catalog and shareable DMG delivered
**Package**: mac-devpilot
**Branch**: `feat/devpilot-ports`

### Summary

Completed service catalog task and archived without commit; preserved mixed worktree. Installed universal DevPilot at /Applications/MacDevPilot.app with unchanged configuration/runtime files and complete preferences; auto-start false. Delivered verified DMG, standalone AI configuration prompt, INSTALL and example YAML in Downloads. 462 tests/44 suites, Debug/Release arm64+x86_64, real isolated managed lifecycle, synthetic native settings/Ports, codec/static/bundle/helper/DMG checks pass. Exact CUA/Intel/VoiceOver and POSIX/log ancestor limitations recorded; no real service actions or publication.

### Git Commits

(No commits - planning session)

### Status

[OK] **Completed**


## Session 11: Merged main and published Mac DevPilot 0.1.0
<!-- trellis-session: v=2 fp=455b767ae2dfbd2d -->

**Date**: 2026-11-12
**Task**: Merged main and published Mac DevPilot 0.1.0
**Package**: mac-devpilot
**Branch**: `main`

### Summary

Merged completed Ports/icon/service catalog to main and pushed mac-devpilot-v0.1.0 at443fd12. Published7 verified Release assets; universal DMG, AI prompt and docs downloaded and SHA256 matched. Hosted jobs rejected before steps by account billing/spending limit; exact clean-tag local Core462/44, universal Release and package checks passed. Initial one legacy Dashboard timeout retained; focused/full unchanged reruns passed. Private repo and ToolDock latest preserved. Release https://github.com/bingooyong/oh-my-tools/releases/tag/mac-devpilot-v0.1.0

### Git Commits

| Hash | Message |
|------|---------|
| `3d06e6c` | feat(mac-devpilot): add service catalog and safe port controls |
| `443fd12` | build(mac-devpilot): add verified GitHub release pipeline |
| `2ef1572` | docs(mac-devpilot): record verified 0.1.0 release |

### Status

[OK] **Completed**


## Session 12: 修复服务 HTTP 认证状态并安装合并
<!-- trellis-session: v=2 fp=324fbb4bcd6e009d -->

**Date**: 2026-11-13
**Task**: 修复服务 HTTP 认证状态并安装合并
**Branch**: `main`

### Summary

定位并修复 DeepSeek Harness 127.0.0.1:3080 无凭据健康检查误报：保留 HTTP 401/403 诊断并在通用服务卡片显示认证含义；通过全量 Core、原生合成卡片、真实受管生命周期、双架构构建和安装状态保留验证，归档任务并合并到 main。

### Main Changes

- CatalogServiceObservation 和 ManagedServiceObservation 透传 HTTP 诊断；401/403 仅改变展示文案，不改变健康、信任或启停权限。
- 安装验证过的 Release universal DMG 到 /Applications/MacDevPilot.app，原有偏好与 Application Support 字节保持不变。

### Git Commits

| Hash | Message |
|------|---------|
| `45712b5` | fix(mac-devpilot): explain service HTTP authentication responses |

### Testing

- [OK] 497 Core tests / 48 suites PASS；原生 50 服务 / 15 预览；真实私有 Node/Python 204/503 生命周期；Debug/Release arm64+x86_64；包签名与 DMG 只读挂载 PASS。
- [OK] 匿名 HEAD/GET 127.0.0.1:3080 均为 401，未读取凭据或响应正文；实际安装 App 设置窗口已打开。

### Status

[OK] **Completed**

### Next Steps

- Smart Break 的真实摄像头、镜像/多显示器、睡眠唤醒与 Intel/macOS14 硬件验收仍由原任务跟踪。


## Session 13: DeepSeek Harness lifecycle controls and real acceptance
<!-- trellis-session: v=2 fp=a68c1d361dc992bf -->

**Date**: 2026-11-13
**Task**: DeepSeek Harness lifecycle controls and real acceptance
**Branch**: `main`

### Summary

Fixed exact-service Start navigation and settings Start/Stop with owner-bound confirmation. Narrow final-snapshot readiness retries preserve original identities, deadline and strict Stop. Installed universal Release and used real App controls for Start, Cancel Stop, confirmed Stop, normal relaunch and Start; final dsh stayed running over128s with anonymousHTTP401. FullCore516/49, additional finite-child native4/1, native50-service15-preview, Debug/Release universal and independent review passed. Preferences/config unchanged; only approved dsh trust added. Earlier failed diagnostic rounds and nativeSZOMB visibility limit retained in evidence. Task archived and main fast-forwarded; remote push follows.

### Git Commits

| Hash | Message |
|------|---------|
| `a31e5ca` | fix(mac-devpilot): expose service controls and stabilize dsh startup |

### Status

[OK] **Completed**


## Session 14: MacDevPilot idle CPU fix and retained-menu acceptance
<!-- trellis-session: v=2 fp=df36fdf1e439f4d1 -->

**Date**: 2026-11-20
**Task**: MacDevPilot idle CPU fix and retained-menu acceptance
**Package**: mac-devpilot
**Branch**: `fix/macdevpilot-idle-cpu-loop`

### Summary

Fixed no-op catalog/preference publication; installed universal Release and passed two 600s idle windows. AC7 remains partial due allVisible scan malformedRecord.

### Main Changes

- Two Core sources and two regression test files; publication spec and handoff updated.

### Git Commits

| Hash | Message |
|------|---------|
| `f1c771c` | fix(mac-devpilot): silence unchanged catalog publications |

### Testing

- [OK] 525 Core tests PASS; native settings/Ports/SmartBreak PASS; unopened mean CPU 1.080%, retained/closed mean 0.873%.

### Status

[OK] **Completed**

### Next Steps

- Resolve independent managed-runtime gate: allVisible scan partial/malformedRecord before execution; task remains in_progress.


## Session 15: DevPilot 服务端口与 Chrome 快捷访问
<!-- trellis-session: v=2 fp=c768961ec6dcd009 -->

**Date**: 2026-11-28
**Task**: DevPilot 服务端口与 Chrome 快捷访问
**Package**: mac-devpilot
**Branch**: `feat/devpilot-service-browser-shortcuts`

### Summary

服务卡片展示配置端口和 HTTP origin；显式 Chrome 动作、固定错误与当前配置校验。532 Core/50 suites、50服务17预览原生隔离、Debug/Release universal 和签名/helper检查通过。实际 Chrome 页加载未验证；当前安装App未替换。

### Main Changes

- 端口与网页入口纯配置投影；不猜测额外 TCP 端口协议；无新 schema/依赖/探测/持久化
- 独立 review 修复原生按钮继承 disabled 状态；用户既有8项 dirty资料保留

### Git Commits

| Hash | Message |
|------|---------|
| `e38481d` | feat(mac-devpilot): show service ports and open pages in Chrome |

### Testing

- [OK] Core532/50 PASS；native NSButton到注入opener精确8091及失败/禁用/陈旧目标回归PASS
- [OK] Swift6严格编译、格式/Ruff、Debug/Release arm64+x86_64、bundle签名/helper拒绝PASS

### Status

[OK] **Completed**

### Next Steps

- 需要用户后续明确要求才替换 /Applications/MacDevPilot.app；真实Chrome页面加载及物理菜单交互另行验证


## Session 16: MacDevPilot 剪贴板增强实现与验证
<!-- trellis-session: v=2 fp=5674aa8444f5d8b4 -->

**Date**: 2026-12-04
**Task**: MacDevPilot 剪贴板增强实现与验证
**Package**: mac-devpilot
**Branch**: `feat/devpilot-clipboard`

### Summary

完成原生剪贴板历史模块，接入菜单、设置、搜索面板、热键、采集过滤与可选 SQLite 保留。修复板级类型不可读时的先验停止，以及显式重置失败保护原库的恢复路径。

### Main Changes

- 新增默认关闭的剪贴板采集、权限状态、来源排除、原文搜索、固定、删除、保留期和磁盘模式。
- 加入 AppKit 面板、设置入口、Carbon 全局热键和 Smart Break/服务确认优先级接入。
- 使用暂存 SQLite 重置和事务校验保护损坏库、外部写入、容量与权限边界。

### Git Commits

| Hash | Message |
|------|---------|
| `fad5a73` | feat(mac-devpilot): add clipboard history |

### Testing

- [OK] Core 全量 552 tests / 51 suites PASS，剪贴板定向 20 tests PASS。
- [OK] 隔离剪贴板 sampler 42 assertions PASS，Settings、Ports、Smart Break harness PASS。
- [OK] Debug/Release arm64+x86_64 构建、Release 通用候选、签名和 helper smoke PASS。

### Status

[OK] **Completed**

### Next Steps

- 在独立 macOS GUI 会话完成通用剪贴板权限与撤销、真实全局热键、跨 App 焦点、中文输入法、VoiceOver、睡眠锁屏以及 macOS 14/Intel 实机验收。


## Session 17: MacDevPilot 应用图标设计与本地安装
<!-- trellis-session: v=2 fp=f12dc38f0f16b28c -->

**Date**: 2026-12-04
**Task**: MacDevPilot 应用图标设计与本地安装
**Package**: mac-devpilot
**Branch**: `main`

### Summary

设计并生成 MacDevPilot 原生 macOS AppIcon，配置 Xcode 与 smoke.py 包体校验，重新构建安装并沉淀 Trellis 规范。

### Main Changes

- 新增 generate-app-icon.py 与 AppIcon.appiconset 全套 10 尺寸 macOS 图标资源（保留 MenuBarIcon 与版本号不变）
- 在 project.pbxproj Debug/Release 配置 ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon，并在 smoke.py 增加图标元数据与产物校验
- 构建 Universal Release 与 DMG，安全备份并原子替换 /Applications/MacDevPilot.app，刷新 LaunchServices 图标缓存
- 更新 .trellis/spec/mac-devpilot/native/{contracts,index,release}.md 沉淀图标构建与安装契约

### Git Commits

| Hash | Message |
|------|---------|
| `af0dcd3` | feat(mac-devpilot): add native macOS AppIcon and bundle icon verification |
| `1ba317e` | docs(trellis): record macOS AppIcon build and install contracts |

### Testing

- [OK] verify.sh unit 通过（51 suites / 556 tests）
- [OK] build-app.sh --configuration Release --local 与 package-release.py + SHA256SUMS 校验通过
- [OK] 已安装 /Applications/MacDevPilot.app 通过 codesign、lipo、smoke.py、assetutil 与 NSWorkspace 图标视觉核验

### Status

[OK] **Completed**


## Session 18: MacDevPilot Alfred 风格剪贴板与本地安装
<!-- trellis-session: v=2 fp=239634a7579a8661 -->

**Date**: 2026-12-04
**Task**: MacDevPilot Alfred 风格剪贴板与本地安装
**Package**: mac-devpilot
**Branch**: `main`

### Summary

参照 Alfred 实现剪贴板分栏预览、图片采集与类型筛选，升级 SQLite schema v2，构建打包并原子安装到 /Applications，实测文本与图片入库。

### Main Changes

### Main Changes

- 将剪贴板历史面板改为 Alfred 风格分栏：左侧可搜索、可按全部／文本／图片筛选的列表，右侧显示选中项的图片或全文预览及来源、时间、尺寸元数据，并新增 ⌘1–⌘9 快速复制。
- 采集链路新增图片分支：判定 `ClipboardCaptureKind`（文本／图片），拒绝 Finder 文件图标复制、RTFD 与 PDF，PNG／TIFF／JPEG 规范化为 PNG 并施加原始读取、正文、边长与像素上限。
- Core 仓储与私有 SQLite 升级为 schema v2，文本与图片分容器量（普通文本 500 条／8 MiB，普通图片 100 条／64 MiB，固定项 50 条），v1 → v2 在单事务内迁移并保留既有行。
- 偏好新增 `captureImages`（默认开启，旧 v1 负载缺省时向后兼容），设置界面同步暴露图片开关与新的采集状态文案。
- 从 `main` 构建通用 Release，打包并摘要校验后以「校验来源 → 正常退出旧实例 → 原子换包 → 启动校验 → 保留回滚包」流程安装到 `/Applications/MacDevPilot.app`。

### Testing

- [OK] Core 全量 568 tests / 51 suites PASS，剪贴板定向 29 tests PASS。
- [OK] 剪贴板 sampler 夹具 PASS，覆盖 PNG／TIFF 采集与规范化、图片去重、`restoreMarkerType` 回写、自写不重录、Finder 文件图标与 `captureImages` 关闭时先于读字节拒绝。
- [OK] 原生设置／面板夹具 PASS，覆盖分栏面板、全部／文本／图片筛选、图片与全文预览、⌘1–⌘9 快速复制与选中项锚定。
- [OK] Debug arm64 构建成功，9 个改动 Swift 文件 `swift-format lint --strict` 通过，`git diff --check` 干净。
- [OK] 生产安装实测：合成文本 3 秒内入库（20 → 21 条），合成 PNG 入库为 image 行（8×8）；生产库由 `user_version = 1` 升级到 `2`，原有 20 条文本条目保留，目录与文件权限维持 0700／0600。
- [注意] `verify-native-ui.sh` 退出 65 属预期：UITest 目标按设计 fail closed，不允许触碰真实服务。

### Status

[OK] **Completed**

### Next Steps

- 真实全局热键 ⌘1、通用剪贴板权限提示与撤销、跨 App 焦点、中文输入法候选、VoiceOver、睡眠与锁屏，以及 macOS 14／Intel 实机仍需带辅助功能授权的人工会话验证；本次自动化会话缺少该授权，合成按键无法触发 Carbon 全局热键。
- 文本与图片同处一次复制时按图片入库，文本不单独记录；该优先级由 Core 测试与剪贴板契约固定，若要改为保留文本需同步修改两者。


### Git Commits

| Hash | Message |
|------|---------|
| `dd680d6` | feat(mac-devpilot): add Alfred-style clipboard preview and image capture |
| `5d112da` | docs(trellis): record Alfred-style clipboard preview and image contracts |
| `d13df85` | merge(mac-devpilot): add Alfred-style clipboard preview and image capture |
| `2a42e52` | docs(trellis): record Alfred-style clipboard scope and live install evidence |
| `ae6e72f` | docs(trellis): record local install provenance and runtime verification contract |
| `eff82dc` | docs(trellis): state clipboard text and image classification precedence |

### Status

[OK] **Completed**

## Session 19: MacDevPilot 剪贴板主线程解码治理与重装

**Date**: 2026-12-09
**Task**: Active task: .trellis/tasks/12-02-devpilot-clipboard（已归档，续作）
**Package**: mac-devpilot
**Branch**: main

### Summary

清理了上一轮遗留的 Orca 编排记录（两个 stopped dispatch 的任务置为 completed，六个任务全部收敛），随后定位并治理了剪贴板链路上的主线程图片解码卡顿：采集阶段把 ImageIO 解码与 PNG 重编码搬离主线程，面板阶段把行缩略图与右侧大图预览也搬离主线程，重新打包安装到 `/Applications` 并在生产安装上完成实测。

### Implementation

- `ClipboardImagePayload` 把「原始字节」与「已规范化的 PNG」区分开，采集链路只在主线程读取原始字节，`ClipboardImageNormalizer.normalize` 在 detached task 上解码与重编码，回主线程前重新校验采样代次、change count 与读权限。
- `ClipboardImageDecoder.decode` / `decodeThumbnail` 返回 `CGImage`（不可变且 `Sendable`），跨线程只传 `CGImage`，`NSImage` 包装留在主线程；`ClipboardImageCache` 通过 `revision` 计数器触发重绘，行位保留占位避免列表回流，`clearPreviews()` 用代次计数器丢弃面板关闭后才落地的解码。
- 契约同步写入 `.trellis/spec/mac-devpilot/native/clipboard.md`：新增「Off-main image normalization contract」「Off-main panel decoding contract」以及对应的 Wrong/Correct 对照。

### Testing

- [OK] Core 剪贴板定向 29 tests PASS（`swift test --filter Clipboard`，`-warnings-as-errors`）。
- [OK] 剪贴板 sampler 夹具 PASS，新增两条断言：原始 1600x1200 TIFF 入库为规范 PNG 且保留源尺寸；主线程心跳在采集期间继续被调度。把规范化改回主线程同步调用后该断言失败（`image capture normalizes off the main actor so the UI keeps scheduling`），证明回归可被捕获。
- [OK] 原生设置／面板夹具 PASS（`namedClipboardImagePanelCopyAndCloseVerified`、`kindFilterVerified`），截图确认分栏面板行缩略图与右侧大图预览仍正常渲染。
- [OK] Debug arm64 构建 `** BUILD SUCCEEDED **`，四个改动文件 `swift-format lint --strict` 通过，`git diff --check` 干净。
- [OK] 实测 5120x2880 TIFF：主线程同步解码 158.1 ms，改为 detached 后主线程最差调度间隔 2.2 ms；3200x1800 PNG 的 `NSImage(data:)` 32.2 ms、绘制再 75.7 ms，同样搬离主线程。
- [OK] 生产安装实测：`sample` 抓取 8–10 秒窗口内主线程 ImageIO 帧数为 0，解码与 PNG 编码全部落在 `com.apple.root.user-initiated-qos.cooperative` 队列；合成文本与 PNG／TIFF 均在 3 秒内入库，TIFF 归一化为 3200x1800 的规范 PNG。
- [OK] 安装流程按「校验来源 → 正常退出旧实例 → 原子换包 → 校验摘要与签名 → 启动 → 保留回滚包」执行，回滚包移出 `/Applications` 存放到 `~/Library/Application Support/MacDevPilot/Rollback/`，避免 LaunchServices 索引歧义；10 个 tmux 会话未受影响。

### Status

[OK] **Completed**

### Next Steps

- 真实全局热键 ⌘1、通用剪贴板权限提示与撤销、跨 App 焦点、中文输入法候选、VoiceOver、睡眠与锁屏，以及 macOS 14／Intel 实机仍需带辅助功能授权的人工会话验证；本次合成按键无法触发 Carbon 全局热键，但设置界面确认「全局快捷键已启用」且采集状态为「正在记录之后复制的文本与图片」。
- 超过 32 MiB 的原始图像（未压缩 5120x2880 TIFF 约 59 MB）按既有上限被拒绝，属于设计内行为。

### Git Commits

| Hash | Message |
|------|---------|
| `34011c7` | fix(mac-devpilot): normalize clipboard images off the main thread |
| `87825dd` | fix(mac-devpilot): decode panel previews off the main thread |

## Session 20: Desktop Assistant Phase 0 实施、交叉审查与合并收尾

**Date**: 2026-12-12
**Task**: `.trellis/tasks/12-10-desktop-assistant-phase0/`
**Package**: mac-devpilot
**Branch**: `bingooyong/plan-desktop-assistant-local` → `main`

### Summary

完成 MacDevPilot 桌面助理规划（`DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md` v2.0）Phase 0 四条并行通道（L1 `DiagnosticRedactor` 线性化、L2 `ClipboardSecretScanner` + 348 样本语料、L3 `ClipboardImageSanitizer` PNG 辅助块剥离与 `otpauth` QR 拦截、L4 `--signing-profile` 签名矩阵），完成跨家族只读交叉审查并解决全部 High 缺陷后合入本地 `main`，沉淀契约与交接文档（`docs/mac-devpilot/PHASE0-HANDOFF.md` 与 `HANDOFF.md`）。

### Testing

- [OK] `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel`: 592 tests / 54 suites PASS
- [OK] `python3 -m unittest apps/mac-devpilot/scripts/test_package_release_signing.py`: 39 tests OK
- [OK] `python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py`: 53 assertions PASS
- [OK] `bash apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local`: Exit 0, `codesign --verify --deep --strict` PASS
- [NOT_RUN] `EXP-01` 真实 Keychain GUI 弹窗实测；`swift-format` 未在本地安装；`/Applications/MacDevPilot.app` 未替换

### Status

[OK] **Completed**

### Next Steps

- 排查并轮换本机测试期间曾在 `xctest` 诊断日志中暴露的 Shell 环境变量凭据（详见 `docs/mac-devpilot/PHASE0-HANDOFF.md`）。
- 决定是否顺手清理 L2 残余两条 Med（`CR-L2-006`/`CR-L2-007`），并在有 GUI 会话时实测 `EXP-01` 后启动 Phase 1a。

## Session 21: 剪贴板真实验收、预览与历史升级修复
<!-- trellis-session: v=2 fp=db659c65aad99fbb -->

**Date**: 2026-12-12
**Task**: 剪贴板真实验收、预览与历史升级修复
**Package**: mac-devpilot
**Branch**: `main`

### Summary

完成原生Codex并行验收，修复惰性预览与立即重开竞态，实际安装发现并修复扫描规则升级导致历史整库不可用。最终Release已安装并实际恢复采集，真实物理门禁保留PARTIAL。

### Main Changes

- 预览后台materialize保留16位和色彩，旧pending代次清理保证立即重开可发布。
- 历史读库使用稳定结构校验，新采集继续严格secret scanner，v1/v2兼容恢复。
- 最终安装83f68af，sha709283f123f8797f，PID75915，偏好摘要一致，435文本65图片历史可访问。

### Git Commits

| Hash | Message |
|------|---------|
| `ec9e533` | fix(mac-devpilot): materialize clipboard previews before drawing |
| `4119ffb` | test(mac-devpilot): verify clipboard registration and composition paths |
| `83f68af` | fix(mac-devpilot): preserve clipboard history across scanner upgrades |

### Testing

- [OK] Core全量595 tests/54 suites，Clipboard52/3，sampler53，Carbon29，preview23通过。
- [OK] 原生GUI合成菜单、中文筛选、Return/Escape及同App回焦通过，两个preview mutation和旧库before失败均保留。
- [OK] Swift6严格并发、warnings-as-errors、format/Ruff、双架构Release签名DMG及实际安装检查通过。

### Status

[OK] **Completed**

### Next Steps

- 任务12-12-devpilot-clipboard-acceptance保持in_progress，实际全局按键、跨App、IME/VoiceOver、睡眠锁屏和macOS14/Intel仍需对应会话。
- 实际面板仍有冷初始化与233-359ms重复打开间隔，不能声明整面板零卡顿。


## Session 22: 独立可复用的桌面像素宠物模块 DevPilotPetKit 与 Release 安装交付
<!-- trellis-session: v=2 fp=6c92d8f014a3e517 -->

**Date**: 2026-12-13
**Task**: MacDevPilot standalone pixel desktop pet module (DevPilotPetKit) & integration
**Package**: mac-devpilot
**Branch**: `feat/macdevpilot-desktop-pet` → `main`

### Summary

采用 `agent-design-patterns`（Parallel + Cross-Family Review & Critique），基于第一性原理与 JEV 决策模型自主规划并交付了独立可复用零依赖 Swift Package `DevPilotPetKit`、4 套原创像素宠物包 + 开放格式兼容导入器、多 Agent 只读 `radar.v1.json` 桥接与发射器 CLI，以及零耦合 MacDevPilot 原生集成。Codex GPT 两轮交叉审计最终 APPROVE（0 未决问题），Universal Release 已原子替换 `/Applications/MacDevPilot.app` 并启动验收（PID 52645），合并 `main` 并推送远程。

### Main Changes

- 新增独立 Swift Package `apps/mac-devpilot/Packages/DevPilotPetKit/`（`DevPilotPetCore` + `DevPilotPetUI`，Swift 6 严格并发，0 外部依赖，0 `DevPilotCore` 依赖），仅链接至 `MacDevPilot` 目标（不进入 `DevPilotRunner`）。
- 新增 4 套原创内置 `.petpack`（`pip.aloha` / `pip.hoodie` / `pip.astro` / `nyan.bit`）及 `8x9` 开放格式兼容夹具、确定性 PNG 生成器 `generate-pet-packs.py`、多 Agent 发射器 `devpilot-pet-emit.py` 与双语文档 `apps/mac-devpilot/docs/PETS.md`。
- 完成零耦合 App 集成（`PetCompanionBridge.swift`、`PetSettingsView.swift`、菜单栏快捷条、Settings → 桌宠面板、无额外 TCC/传感器/定时器）与原生验证 harness `verify-pet-companion.py`。
- 沉淀 Trellis 规范 `.trellis/spec/mac-devpilot/native/desktop-pet.md`、更新 `index.md`、`HANDOFF.md` 及完成任务 `12-13-macdevpilot-desktop-pet`。
- 打包 Universal Release（`sourceCommit: 3dadcbe`，App SHA-256 `bbc247e4e339137f...`，DMG SHA-256 `39dbb5a8de0ee5a5...`），优雅退出旧进程 PID 75915、备份回滚包至 `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-pet-20261213T031727Z.app`、原子替换 `/Applications/MacDevPilot.app` 并启动新进程 PID 52645。

### Git Commits

| Hash | Message |
|------|---------|
| `a18cec7` | docs(mac-devpilot): add desktop pet companion plan and Trellis task |
| `def6794` | feat(mac-devpilot): add standalone DevPilotPetKit Swift package |
| `3111847` | feat(mac-devpilot): add 4 built-in pixel pet packs, radar emitter CLI, and PETS.md |
| `22112c5` | feat(mac-devpilot): harden DevPilotPetKit runtime, validator, and tests |
| `46baf87` | fix(mac-devpilot): resolve PET-001..009 cross-family audit findings |
| `7b908e2` | merge(mac-devpilot): integrate Lane C DevPilotPetKit into MacDevPilot App |
| `3dadcbe` | docs(mac-devpilot): record Codex Round 2 APPROVE audit for DevPilotPetKit and Lane C |

### Testing

- [OK] `DevPilotPetKit` 11/11、`DevPilotCore` 595/595（`-warnings-as-errors --no-parallel`）、`test_devpilot_pet_emit.py` 27/27、`test_package_release_signing.py` 39/39。
- [OK] 原生 harness 全绿：`verify-pet-companion.py` 11/11（含静态 0-TCC 扫描）、`verify-clipboard-sampler.py`、`verify-settings-window.py`（22 previews）、`verify-smart-break.py`、`verify-ports-ui.py`、`verify-clipboard-preview.py`。
- [OK] Codex GPT 第 2 轮交叉审计 **APPROVE（0 findings）**。
- [OK] Universal Release（`arm64 + x86_64`）构建、`codesign --verify --deep --strict`、`smoke.py`、`package-release.py`（`SHA256SUMS.txt` 7/7 OK）及 `/Applications/MacDevPilot.app` 原子替换与启动验证（PID 52645，偏好与 tmux 零变更）。

### Status

[OK] **Completed**

### Next Steps

- 用户可在菜单栏快捷条或「设置 → 桌宠」中开启桌面像素宠物，切换 4 款皮肤或导入外部 `.petpack`，并可选用 `devpilot-pet-emit.py` 接入 Orca / Claude Code / Codex hooks 体验实时多 Agent 状态联动。

---

## Session 23: Smart Break 4 套护眼全屏视觉主题与柔和动效交付安装

**Date**: 2026-12-13
**Task**: `.trellis/tasks/11-12-smart-break/` (Smart Break fullscreen rest & foreground screensaver ambient animations)

### Summary

针对 Smart Break 全屏休息/前台屏保画面单调的问题，加载 `agent-design-patterns` 并选用 **Pattern 03（并行设计：Gemini 视觉与护眼动效架构师 + Codex GPT 生命周期与能耗审计员）** + **Pattern 05（跨模型家族只读审查：Codex GPT，2 轮复核 APPROVE）**，完整交付了 4 套零外置素材、零额外权限的纯 SwiftUI `Canvas` 护眼视觉主题，并打包安装到 `/Applications/MacDevPilot.app` 合并推送到 `main`。

### Main Changes

- `SmartBreakSettings.swift`：在保持 `schemaVersion: 1` 不变前提下新增 `SmartBreakOverlayTheme`（`.breathingHalo` 呼吸光环[默认] / `.auroraDrift` 极光流光 / `.quietStarfield` 静谧星空 / `.zenRipples` 禅意水波）与 `ambientAnimationEnabled: Bool = true`；采用 `c.contains(...)` + `try c.decode(...)` 严格区分缺省旧配置（静默补默认值且不改写 `UserDefaults`）与显式 JSON `null`/未知枚举/错误类型（fail-closed 恢复并原样保留字节）。
- `BreakOverlayCoordinator.swift`：新增纯确定性 `SmartBreakAmbientCanvas`（无 `.blur()`、静态 LCG 星尘/流萤表、零逐帧堆分配、`.allowsHitTesting(false)`、`.accessibilityHidden(true)`），由单条 24 Hz `TimelineView` 驱动并跨多屏共享 `BreakOverlayState.sessionAnchorDate`；`dismiss()` 同步置 `isVisible = false` 后立即清空 `contentView` 并关窗；支持定时休息 4-7-8 呼吸引导（`吸气 / 屏息 / 呼气`）、前台屏保慢节奏流光与 OLED 防烧屏微移，以及关闭动效或系统 Reduce Motion 时的静态护眼回退。
- `SmartBreakViews.swift`：在「设置 → 智能休息 → 展示方式」新增 2×2 静态缩略图主题选择器（零 `TimelineView`、零计时器，适配常驻隐藏设置窗）与「启用界面柔和动效」开关。
- 同步更新 `.trellis/spec/mac-devpilot/native/smart-break.md`、`apps/mac-devpilot/docs/SMART-BREAK.md`、`HANDOFF.md` 及审计报告 `docs/mac-devpilot/desktop-assistant-audit/smart-break-anim-review-01-codex.md`。
- 从干净提交 `cbe7720` 打包 Universal Release（`arm64 + x86_64`，`MacDevPilot` SHA-256 `c4f94b8f4b7aae8d...`，`DevPilotRunner` SHA-256 `b2ce4e881aeea2cc...`，DMG SHA-256 `e0b25e1abe655b5c...`），备份旧包至 `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-smartbreak-anim-20261213T065807Z.app`，优雅退出 PID 26047，原子替换 `/Applications/MacDevPilot.app` 并启动新进程 **PID 41308**（用户偏好零变更）。

### Git Commits

| Hash | Message |
|------|---------|
| `ca41ead` | feat(mac-devpilot): add 4 eye-care ambient visual themes for Smart Break overlay and screensaver |
| `baab4cf` | fix(mac-devpilot): fail closed on explicit JSON null for Smart Break theme and animation fields (SB-ANIM-001) |
| `cbe7720` | docs(mac-devpilot): document Smart Break ambient themes, fail-closed spec, and Codex Round 2 approval |

### Testing

- [OK] `DevPilotCore` 全量 607/607 测试（55 suites，`-warnings-as-errors --no-parallel`）。
- [OK] `verify-smart-break.py` 69/69 断言全绿，且人工逐张核验 4 套主题定时休息、前台屏保、静态回退与设置页缩略图 PNG 截图。
- [OK] 回归套件全绿：`verify-settings-window.py`（22 previews）、`verify-pet-companion.py`（11/11）、`verify-ports-ui.py`。
- [OK] Codex GPT 跨模型只读审计第 1 轮检出 `SB-ANIM-001`（显式 JSON `null` 解码），修复并补回归测试后第 2 轮 **APPROVE（0 findings）**。
- [OK] Universal Release 构建、`codesign --verify --deep --strict`、`smoke.py --bundle-only`、`package-release.py`（`SHA256SUMS.txt` 7/7 OK）及 `/Applications/MacDevPilot.app` 原子替换与启动验证（PID 41308）。

### Status

[OK] **Completed**

### Next Steps

- 用户可直接按 `⌘⇧P` 唤起前台屏保或在「DevPilot 设置 → 智能休息 → 展示方式」中切换体验 4 套护眼主题与柔和动效开关。


---

## Session 24: Alfred 风格快捷工作台（⌥Space）、文件搜索、微工具、三级翻译与 OpenAI 网关交付安装

**Date**: 2026-12-13
**Task**: `.trellis/tasks/12-12-alfred-file-search/`, `.trellis/tasks/12-12-alfred-workflows-openai-gateway/`

### Summary

采用 `agent-design-patterns` **Pattern 11（跨模型专家对抗设计：Codex GPT 红方安全审计 + Gemini 蓝方交互架构 → 协调器仲裁）** 与 **Pattern 05（Codex GPT 跨模型只读审查，2 轮复核 APPROVE）**，审计并接管了 `alfred-phase1` 核心模块，补齐 Spotlight / Alfred 风格 **`⌥Space` 全局工作台唤起热键**、授权目录文件搜索、开箱零出网微工具（Base64/URL/CSPRNG 密码生成/计算器/JSON/时间戳/UUID/Hash/JWT）、三级翻译（本机词典 + OpenAI 兼容网关 + 可选有道智云 v3）、确定性多步工作流及 3 个新设置页，最终完成 Universal Release 打包与 `/Applications/MacDevPilot.app` 原子安装并推送 `origin/main`。

### Main Changes

- **全局工作台热键与悬浮面板**：`QuickCommandHotKeyPreferencesStore`（默认 `⌥Space`，零 TCC，通过 `GlobalHotKeyRegistry` 与剪贴板/Smart Break 统一防冲突）、设置页快捷键录制器、`QuickCommandPanel.swift` 升级为 680pt 自适应毛玻璃悬浮工作台（实时候选列表、流式输出抽屉、`↑↓`/`↩`/`⌘↩`/`⌘C`/`⌘1`–`⌘9`/`⌃Tab`/`Esc` 键盘流与焦点归还，并禁用 `NSScrollView` 标题栏自动 inset 避免输入裁剪）。
- **Core 与安全加固**：导入并修复 `FileIdentity.swift`（仅词法前缀重写 `/var`、`/tmp` 别名，保留 `openat+O_NOFOLLOW`/`nlink==1`/硬排除）、`ClipboardSecretScanner.swift`（修复 `CR-L2-006/007` 且保持 EXP-03 召回 1.0 / 误报 0 / <35ms）；新增 `BuiltInToolsEngine`、`CommandCandidateItem`、`TranslationService`（含 `YoudaoTranslateClient` v3 SHA-256）、`CommandPreferencesStore`（fail-closed 目录授权、非密钥网关与热键存储）；修复 Codex 审查检出的 `ALF-001`（HTTPS 传输缺失 `remoteAddress` 时强制 fail-closed）与 `ALF-002`（私网网关 `authorizedAddresses` 持久化与 UI 输入）。
- **设置页与零耦合联动**：通过可选闭包 DI 注入 `.fileSearch` / `.workflow` / `.gateway` 设置页（保持隔离测试 800pt 零回归，生产态 920×680 左侧导航栏），并在 `PetCompanionBridge` 接入零内容泄露的 `reportCommandActivity` 动画联动。
- **规范与发版安装**：沉淀 `.trellis/spec/mac-devpilot/native/alfred-assistant.md`、更新 `index.md` 与 `HANDOFF.md`，从干净提交 `62dca21` 构建 Universal Release（`MacDevPilot` SHA-256 `d5da0e7cd43d7d9b...`，`DevPilotRunner` SHA-256 `83e969061bf70d5b...`，DMG SHA-256 `3a7e2ca601d08185...`），备份旧包至 `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-alfred-assistant-20261213T092159Z.app`，优雅退出 PID 41308，原子替换并启动最新 `/Applications/MacDevPilot.app`（**PID 70004**，用户偏好零变更）。

### Git Commits

| Hash | Message |
|------|---------|
| `770089e` | feat(mac-devpilot): deliver Alfred-style Quick Command HUD, File Search, built-in micro-tools, 3-tier translation, workflows, and OpenAI gateway |
| `aaf5f0e` | fix(mac-devpilot): fail closed on missing HTTPS peer metrics and persist private-gateway authorized addresses (ALF-001/002) |
| `62dca21` | feat(mac-devpilot): add ⌥Space Spotlight/Alfred Workbench global hotkey, recorder, Trellis spec, and Codex Round 2 approval |

### Testing

- [OK] `DevPilotCore` 全量 **634 / 634** 测试（58 suites，`-warnings-as-errors --no-parallel`）。
- [OK] `verify-alfred-assistant.py` **12 / 12** 原生断言全绿，且人工逐张核验 HUD 目录、`pwd`、`/find`、`/wf` 及 3 个新设置页 PNG 截图。
- [OK] 全量回归绿灯：`verify-settings-window.py`（800pt 零破坏）、`verify-smart-break.py`（69 断言）、`verify-pet-companion.py`（11 断言 + 静态 0-TCC 门禁）、`verify-ports-ui.py`。
- [OK] Codex GPT 第 2 轮交叉审计 **APPROVE（`[]`）**。
- [OK] Universal Release 构建、`codesign --verify --deep --strict`、`smoke.py --bundle-only`、`package-release.py`（`SHA256SUMS.txt` 7/7 OK）与 `/Applications/MacDevPilot.app` 原子替换启动验证（PID 70004）。

### Status

[OK] **Completed**

### Next Steps

- 用户可在任意应用中直接按 **`⌥Space`（Option + 空格）** 呼出快捷工作台，体验 `/find` 文件搜索、`b64`/`pwd`/`=`/`ts`/`uuid`/`hash`/`jwt` 微工具、`tr`/`yd` 翻译、`/wf` 工作流及 `@bot` 助手，或在「设置 → 工作流 / 文件 / 网关」自定义热键、授权目录与接口密钥。


## Session 25: 工作台会话、目录导航与网关集成复验
<!-- trellis-session: v=2 fp=d71d5d9423cdefc6 -->

**Date**: 2026-12-13
**Task**: 工作台会话、目录导航与网关集成复验
**Package**: mac-devpilot
**Branch**: `main`

### Summary

文件和工作流独立启用，目录恢复保留身份，面板关闭时终止旧操作。会话凭据驻留内存，网关发送前核对 TLS 对端。已从干净主线构建、备份、替换并启动 Universal 版本。

### Main Changes

- MiniMax-M4 补审技术规划通过，补入请求和节点限额的优先顺序，文件缓冲区与最近文档另立任务。

### Git Commits

| Hash | Message |
|------|---------|
| `c1ae554` | fix(mac-devpilot): isolate workbench sessions and verify file and gateway actions |

### Testing

- [OK] Core 独立复测 652 项通过。原生工作台 41 项通过，覆盖六行路由表。设置、护眼、桌宠、端口、双架构四组构建以及 DMG 七项校验通过。

### Status

[OK] **Completed**

### Next Steps

- 后续实测冷建、Finder、真实网关、Keychain、VoiceOver 与 macOS 14/Intel 环境，详见两任务 verification.md。
---

## Session 26 — 2026-12-13 — 开源桌宠市场（Awesome Codex Pet + Petdex + 自定义源）、Codex v1/v2 转码器与 `/pet` 快捷切换交付安装

### Goal & Patterns
- 基于第一性原理与 JEV 决策模型，采用 **Pattern 11（Codex GPT 跨家族红队架构预审）** 与 **Pattern 05（Codex GPT 跨家族只读代码审计）**，为 MacDevPilot 桌面宠物构建可扩展的开源市场与多渠道导入体系，打包安装到 `/Applications/MacDevPilot.app` 并合入推送 `origin/main`。

### Key Changes
- **零联网核心适配层 (`DevPilotPetCore`)**：
  - `PetMarketCatalog.swift`：内置 **Awesome Codex Pet**（388 个中英双语精选宠物）与 **Petdex**（5,477 个社区宠物）双开源只读市场源，支持自定义 HTTPS Tap 持久化（`devpilot.pet.registries.v1`，损坏 fail-closed）、本地磁盘缓存（`0700`/`0600`）、24 条/页分页检索与纯函数 SSRF/公网 IP 校验策略。
  - `CodexPetAdapter.swift`：使用 macOS 原生 `ImageIO` 解码前先校验图像头与像素/字节预算防解压缩炸弹，将 Codex v1 (`8×9`) / v2 (`8×11`) `192×208` WebP/PNG 精灵表 4:1 无畸变转码为 `384×468` (`48×52` 单格) + `48×52` 预览 PNG，过 `PetPackValidator.inspectPNG` 彻底剥离非渲染块并自动映射 9 行动作（含行 3 招手 → `edgePeek`）。
  - `PetPackImporter.swift`：全链路目录句柄防 TOCTOU（`openat(..., O_NOFOLLOW)`、`renameatx_np(RENAME_EXCL/RENAME_SWAP)`、拒绝内置 ID 碰撞、强制替换携带 `expectedExistingDigest`、交换前后 `st_dev/st_ino/st_uid` 复验及 `validateCommittedDescriptor` 提交后句柄直验）+ `~/.codex/pets` 只读扫描导入（严守 `Q-11`）。
- **归一化渲染与隔离市场 UI (`DevPilotPetUI` + App)**：
  - `PetPanelController.swift` / `PetSpriteLayer.swift`：经典 `≤32px` 保持整数倍 + `.nearest`，高分转码 `48×52` 归一化至 `97×104 pt @ 3×` + `.linear`，统一 `stageGeometry` 保证左右边缘 Mini 微露严格被展开态包含。
  - `PetMarketController.swift` / `PetSettingsView.swift`：App 层隔离网络客户端（启动/关闭/默认页 0 出网、代理兼容、空对端指标 fail-closed、4 并发可取消 LRU 缩略图流水线），设置页新增「我的宠物 / 宠物市场 / 来源与导入」三标签与拖放导入。
  - `BuiltInToolsEngine.swift` / `AlfredCommandCoordinator.swift` / `MacDevPilotApp.swift`：`⌥Space` 工作台新增 `/pet` 快捷切换已装宠物与直达市场入口。

### Verification & Release
- **跨家族审计**：[pet-market-review-01-codex.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/desktop-assistant-audit/pet-market-review-01-codex.md) Round 1 发现的 2 项 High（空对端指标 fail-open、替换摘要/inode TOCTOU）已在 `06c8c56` 修复并通过 Codex Round 2 复核；Round 2 遗留的 1 项 Med（提交后路径重开校验）已在 `a58e6fd` 通过 `validateCommittedDescriptor` 闭环。
- **实测与回归**：`DevPilotPetKit` 17/17、`verify-pet-companion.py` 12/12（含 0-TCC 静态门禁）、`verify-pet-market.py` 7/7（含 3 张设置页截图视觉核对）、实网端到端拉取 388 条 Awesome Codex Pet + 5,477 条 Petdex 目录并成功将 `firefly--lingxiaotian` `2.21 MB WebP` 转码为 `261 KB` 纯 PNG、`verify-settings-window.py`（800pt 完整）、`verify-alfred-assistant.py` 12/12 全绿。
- **Universal Release 与安装（合并后统一 `main`）**：基于 clean commit `d2cfaeb` 构建通用发布包（`MacDevPilot` SHA-256 `88f119471746ca80e28662fb752769b23b67f19875124577be5cbde524fa9c09`，`DevPilotRunner` SHA-256 `5df3ac915056840e4c0e3b90fe0f68f348248388308c36cc2dc660b2189706f8`，DMG `dd504a3733d00026430b62e052b8ea2ec725909b246a6bddb37f25d75c089d8c`），回滚备份至 `~/Library/Application Support/MacDevPilot/Rollback/MacDevPilot-pre-pet-market-main-20261213T105858Z.app`，原子替换 `/Applications/MacDevPilot.app` 并启动（PID `37507`，现有偏好零改动）。


## Session 27: Alfred file search scope, Full Disk Access handoff, and main installation
<!-- trellis-session: v=2 fp=0390ebafba19d6a5 -->

**Date**: 2026-12-13
**Task**: Alfred file search scope, Full Disk Access handoff, and main installation
**Branch**: `main`

### Summary

Clarified the Alfred file-search boundary as an application allowlist with in-memory metadata indexes and mandatory identity checks. Added a user-operated Full Disk Access System Settings handoff without widening search scope, corrected research and verification records, merged and pushed the changes to main, rebuilt and installed the ad-hoc Release app, and recorded matching source and installed hashes. Core 652 tests, 41 Alfred synthetic assertions, strict formatting, diff checks, and arm64 build passed. Physical GUI, TCC grant, Spotlight, VoiceOver, Intel, and external gateway acceptance remain NOT_RUN.

### Git Commits

| Hash | Message |
|------|---------|
| `d411db9` | fix(macdevpilot): clarify file search scope and FDA handoff |
| `62e1927` | Merge commit 'd411db9' |
| `fc45106` | docs(macdevpilot): record FDA handoff installation |
| `0aed950` | docs(macdevpilot): bind install evidence to main HEAD |
| `0521e59` | docs(macdevpilot): record main installation verification |
| `c292cdb` | docs(macdevpilot): align installed build with main HEAD |

### Status

[OK] **Completed**


---

## Session 28: MacDevPilot 静默态 CPU / 唤醒 / 内存热点排查、五项性能优化与实机对比交付

**Date**: 2026-12-13
**Task**: 审查 MacDevPilot 全量代码与宿主机运行态 CPU 占用，修复 5 项后台轮询/动画泄漏/重复 IO 热点并交付实机对比验证

### Summary

1. **实机性能基线采样（旧版 PID `37507`，运行 `59m34s`）**：
   - `ps`/`top`：`~0.85%` 稳态平均 CPU（瞬时 `0.3%–0.9%` 持续跳动），`115–135 CSW/s`，`105M` footprint / `7` 线程；
   - `sample 37507 3` 定位到全部 11/1923 活跃主线程样本来自 5 处：`ClipboardController.pollNow()` 每 500ms 调 LaunchServices（4/11）、`ServiceCatalogModel.watchConfiguration()` 每 2s 重读配置与 Plist/SHA256（2/11）、`SmartBreakController`/`SystemSmartBreakMonitor` 每 5s 扫全量进程并重建 `AVCaptureDevice.DiscoverySession`（2/11）、`PetStageCoordinator` 静默与边栏隐藏期无限重绘（2/11）、以及隐藏态 `SettingsWindowController` 内 `PetPreviewNSView` 动画循环泄漏（1/11）。
2. **五项代码优化（commit `008ddff`）**：
   - `ClipboardController.swift`：自动监听且 `pasteboard.changeCount` 未变化时走零 LaunchServices IPC 快速路径，直接复用 workspace 激活监听维护的 `previousApp`；
   - `PetStageCoordinator.swift` + `PetMarketTests.swift`：`PetPreviewNSView` 监听窗口关闭/遮挡/最小化及视图隐藏事件立即取消预览动画 `Task`；主桌宠 `.idle` 呼吸 15s 后落稳 `0 FPS`，Mini 贴边招手 4s 后落稳静态帧 `0 FPS`，新增回归单测；
   - `SmartBreakDetectors.swift` + `SmartBreakController.swift`：缓存 `AVCaptureDevice.DiscoverySession`（按设备插拔通知失效）与运行中应用列表（按 `NSWorkspace` 通知失效），对 `latestSystemSignals`（忽略 `observedAt`/`idleSeconds`）和 `capabilityNotes` 增加语义去重门控；
   - `ServiceCatalogPreferences.swift` + `ConfigRepositoryStorage.swift` + `ConfigRepository.swift`：`reload()` 增加原始 `Data` 字节比对短路并消除 `String(format: "%02x")` 格式化开销；`ConfigRepository.load()` 与 `trustedServiceIDs` 基于 `fstatat` 元数据签名缓存实现静默 0 文件读取。
3. **验证与实机对比**：
   - 单元测试：`DevPilotCore` **652/652**、`DevPilotPetKit` **18/18** 全部 `-warnings-as-errors` 通过；
   - 原生回归：`verify-pet-companion.py` 12/12、`verify-pet-market.py` 7/7、`verify-clipboard-sampler.py` 53/53、`verify-smart-break.py` 69/69、`verify-settings-window.py`（28 预览）、`verify-alfred-assistant.py` 41/41 全部通过；
   - Release 构建与安装：Universal Release (`008ddff`, `sourceDirty: false`) 原子替换 `/Applications/MacDevPilot.app`（备份 `MacDevPilot-pre-perf-idle-20261213T124604Z.app`，新 PID `64155`，`PREFS_UNCHANGED: True`）；
   - 新版稳态实机对比：**%CPU `~0.85% → 0.1%`（-88%）**、**CSW/s `115–135 → ~37`（-70%）**、**主线程活跃样本 `11/1923 → 2/2405`（-86%，5 处热点全部归零）**、**内存 footprint `105M → 36M`（-66%）**。

### Main Changes

| File | Description |
|------|-------------|
| `apps/mac-devpilot/Apps/MacDevPilot/ClipboardController.swift` | 剪贴板无变化快速路径跳过 LaunchServices 查询 |
| `apps/mac-devpilot/Packages/DevPilotPetKit/Sources/DevPilotPetUI/PetStageCoordinator.swift` | 修复隐藏设置窗预览动画泄漏 + 静默/贴边有限时长动效落稳 0 FPS |
| `apps/mac-devpilot/Packages/DevPilotPetKit/Tests/DevPilotPetKitTests/PetMarketTests.swift` | 新增 `idleAndEdgePeekSettleToZeroFPSAfterBurstWindowToSaveHostCPU` 回归测试 |
| `apps/mac-devpilot/Apps/MacDevPilot/SmartBreakDetectors.swift` | 复用摄像头 `DiscoverySession` + 事件驱动缓存运行中应用列表 |
| `apps/mac-devpilot/Apps/MacDevPilot/SmartBreakController.swift` | 语义级去重 `latestSystemSignals` 与 `capabilityNotes` 发布 |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogPreferences.swift` | `reload()` 原始字节短路 + 查表法零开销 hex 编码 |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepositoryStorage.swift` | 新增 `FileStatSignature` (`fstatat`) 轻量元数据签名 |
| `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift` | 基于 stat 签名缓存 `load()` / `trustedServiceIDs` 并严格在写入/错误时失效 |

### Commits

- `008ddff`: `perf(mac-devpilot): eliminate idle CPU polling, preview leak, and redundant IO`

### Status

[OK] **Completed**


## Session 29: MacDevPilot 文件搜索实时更新、全局快捷键和安装验证
<!-- trellis-session: v=2 fp=d1270d14c59a30bb -->

**Date**: 2026-12-14
**Task**: MacDevPilot 文件搜索实时更新、全局快捷键和安装验证
**Package**: mac-devpilot
**Branch**: `main`

### Summary

安装版已在其他应用位于前台时验证 Option 加反引号唤起、录制改绑、自动刷新和 /find。测试结束后恢复用户配置。

### Main Changes

- 已添加目录的元数据缓存在内存中，FSEvents 驱动增量更新和必要的重建。设置支持独立启停、录制、重置和按键冲突恢复。
- 隔离剪贴板恢复测试的同步文件操作，解决 Swift 6.4.2 优化构建中的协程拆分崩溃。

### Git Commits

| Hash | Message |
|------|---------|
| `161009e` | feat(mac-devpilot): refresh file search live and add a configurable global shortcut |
| `6ece154` | test(mac-devpilot): isolate reset setup to unblock optimized Swift tests |
| `e77a980` | docs(mac-devpilot): record installed shortcut, live search and Release benchmark results |

### Testing

- [OK] Debug 与 Release 各通过 661 项测试，原生 Harness 通过 61 项断言，Universal 安装版通过真实目录和跨应用键盘自动化。
- [OK] 10 万叶条目完整包复测建索引 3.369 秒，两类查询 P95 分别为 21.37 和 21.16 毫秒。

### Status

[OK] **Completed**

### Next Steps

- 实机使用时在设置中选择搜索目录。当前机器的工作台 Option 加空格已被占用，文件快捷键独立可用。


## Session 30: MacDevPilot settings sidebar hit testing
<!-- trellis-session: v=2 fp=a62b271ddbd86ca0 -->

**Date**: 2026-12-14
**Task**: MacDevPilot settings sidebar hit testing
**Branch**: `main`

### Summary

Extended native settings buttons to the whole sidebar row. Built, installed and verified coordinate navigation for File, Workflow and Gateway.

### Git Commits

| Hash | Message |
|------|---------|
| `d0b65a8` | fix(mac-devpilot): make settings sidebar rows fully clickable |
| `d9369a9` | docs(mac-devpilot): record installed sidebar click verification |

### Status

[OK] **Completed**


## Session 31: Mac DevPilot 剪贴板资料库与故障恢复
<!-- trellis-session: v=2 fp=c69f1358ad01bb66 -->

**Date**: 2026-12-15
**Task**: Mac DevPilot 剪贴板资料库与故障恢复
**Branch**: `main`

### Summary

对照 PasteMemo 完成容量统计、永久保留及来源与分类组合检索，修复故障退出和偏好写入失败后的重启风险。隔离 Core 60 项、采集 76 项、预览 32 项、设置窗口及 arm64 Debug 构建通过。现场快捷键与 VoiceOver 待验。

### Git Commits

| Hash | Message |
|------|---------|
| `1974887` | feat(mac-devpilot): add permanent clipboard storage, usage and library filters |
| `d948fbd` | fix(mac-devpilot): protect clipboard history across failed storage transitions |

### Status

[OK] **Completed**


## Session 32: Mac DevPilot 剪贴板 P0 大库分页与空间管理
<!-- trellis-session: v=2 fp=402c0df37dddba66 -->

**Date**: 2026-12-16
**Task**: Mac DevPilot 剪贴板 P0 大库分页与空间管理
**Branch**: `main`

### Summary

完成分页、PNG 按需读取、空间预警与组合清理。Core 66 项、采样 88 项、预览 39 项及 arm64 Debug 通过。50,000 条边界已验证。锁屏时 C06 和设置窗口焦点验收待复测。

### Git Commits

| Hash | Message |
|------|---------|
| `daffa2a` | feat(mac-devpilot): page clipboard history and manage disk quotas and cleanup |
| `505e3a5` | chore(task): archive clipboard scale implementation and record pending focus checks |

### Status

[OK] **Completed**


## Session 33: Mac DevPilot 剪贴板 P2 操作、转换与工作台联动
<!-- trellis-session: v=2 fp=e49d376c01f499e5 -->

**Date**: 2026-12-16
**Task**: Mac DevPilot 剪贴板 P2 操作、转换与工作台联动
**Package**: mac-devpilot
**Branch**: `main`

### Summary

完成本地源码、用例和规范，验收与限制记录在 12-16-devpilot-clipboard-p2。

### Main Changes

- 按队首确认粘贴，支持原图、纯文本、11 项转换、授权工作流和单次 Bot 草稿。

### Git Commits

| Hash | Message |
|------|---------|
| `d442389` | feat(mac-devpilot): add reviewed paste queues, local transforms and clipboard handoff |

### Testing

- [OK] Core 167 项、采样 129 项、预览 39 项、Carbon 48 项、交接 35 项、离屏面板 36 项与 Debug 构建通过。两组完整前台验收未通过。

### Status

[OK] **Completed**

### Next Steps

- 在连续前台环境复核回焦和目标应用粘贴，在支持 Apple 智能的设备验证推理。


## Session 34: MacDevPilot 工作流脚本节点与快捷键 P0
<!-- trellis-session: v=2 fp=ec88e3ad9776c7e8 -->

**Date**: 2026-12-16
**Task**: MacDevPilot 工作流脚本节点与快捷键 P0
**Package**: mac-devpilot
**Branch**: `main`

### Summary

新增 Python、Bash、Zsh 脚本编辑和执行，接入关键词快捷键、授权、输出与 Base64 迁移。Core 串行 761 项、授权 43 项、窗口 36 项、交接 35 项、独立 Carbon 79 项通过，arm64 Debug 构建成功。扩展 GUI 回焦遇第三方应用接管，实体键盘及真实通知投递待现场核验。

### Git Commits

| Hash | Message |
|------|---------|
| `0b37a7e` | feat(mac): edit and run approved Python and Shell workflow nodes with keyword shortcuts |
| `e76fe79` | chore(task): archive devpilot-workflow-script P0 acceptance |

### Status

[OK] **Completed**


## Session 35: MacDevPilot 剪贴板透明搜索与默认持久化
<!-- trellis-session: v=2 fp=9aa4fd656a307dfa -->

**Date**: 2026-12-25
**Task**: MacDevPilot 剪贴板透明搜索与默认持久化
**Branch**: `bingooyong/feat-mac-devpilot-input`

### Summary

剪贴板搜索框对齐命令面板，修复聚焦时图标与文字重叠。新配置默认开启图文采集、本机保存和 30 天保留，保留已有设置和安全恢复。隔离测试、前台设置及四主题渲染通过。CLI 使用 SDK 26.5 编译链接，完整 Xcode 未安装。

### Git Commits

| Hash | Message |
|------|---------|
| `a5e46c0` | feat(mac): unify clipboard search styling and persist new history for 30 days by default |

### Status

[OK] **Completed**


## Session 36: PasteMemo Clipboard Parity Research, Wave 1 & Wave 2 Implementation
<!-- trellis-session: v=2 fp=2780aa30b6176d51 -->

**Date**: 2027-01-01
**Task**: PasteMemo Clipboard Parity Research, Wave 1 & Wave 2 Implementation
**Package**: mac-devpilot
**Branch**: `main`

### Summary

Completed clean-room PasteMemo-app vs MacDevPilot research (4 parallel domain reports + R2 cross-critique + synthesis), Wave 1 implementation (core hardening, shared undo/picker UI, rich previews, Cmd+K palette, enhanced batch paste queue), and Wave 2 implementation (pure-Swift code preview & unified color category, hardened default-OFF read-only local MCP Bridge, determinate .dpclip backup progress, zero-mutation capture rules) with independent read-only verification and UI design-system audits.

### Main Changes

- Phase 1 research: 00-gap-synthesis.md and 01..04 domain reports under archived 01-01-pastememo-parity; PasteMemo-app remained read-only.
- Wave 1 (e42eb9f, ffc9f58, fc647da): Enpass exclusions (11->13), .privateState CGEventSource, .collapseBlankLines, URLCleaner extra tracking params, ClipboardColorParser, ClipboardTransformRecipe, ClipboardQueueSplitter, DevPilotUndoToastBanner (5s unified), DevPilotApplicationPickerSheet, 4 zero-TCC positioning modes, in-panel Cmd+K palette, and enhanced queue (skip/jump/reorder/reverse/text-split/diff preview).
- Wave 2 (57d5888, 3ea30e9, 9be4db4): Unified .color category, pure-Swift <=64 KiB linear-time ClipboardCodeHighlighter & 4-theme syntax preview (>=5.73:1), mcp-bridge.md spec & default-OFF read-only Unix-socket MCP Bridge (0o700/0o600, getpeereid/LOCAL_PEERPID, 1 MiB NDJSON cap, <=8 clients, 4 read-only tools, full-field egress secret scan, copy-only snippets), determinate .dpclip backup progress, and zero-mutation devpilot.clipboard.automation.v1 rules.

### Git Commits

| Hash | Message |
|------|---------|
| `e42eb9f` | feat(mac-devpilot): harden clipboard core and add parity primitives |
| `ffc9f58` | feat(mac-devpilot): add shared undo/picker UI, previews, Cmd+K palette, and enhanced queue |
| `fc647da` | docs(trellis): add PasteMemo parity research, tasks, and updated clipboard specs |
| `57d5888` | feat(mac-devpilot): add pure-Swift code highlighter, backup progress, capture rules, and read-only MCP core |
| `3ea30e9` | feat(mac-devpilot): integrate Wave 2 code preview, MCP settings, backup progress, and automation rules |
| `9be4db4` | docs(trellis): add mcp-bridge spec, Wave 2 child tasks, and updated clipboard specs |

### Testing

- [OK] verify.sh scaffold (incl. unit): exit 0 — 839 Core tests in 76 suites passed, Debug/Release universal arm64/x86_64 builds and smoke passed.
- [OK] DevPilotPetKit SwiftPM tests (-warnings-as-errors): exit 0 — 18 tests in 2 suites passed.
- [OK] verify-clipboard-preview.py --filters & verify-clipboard-sampler.py: exit 0 (PASS).
- [OK] Independent read-only core-verifier-w2 APPROVE and ui-auditor-w2 APPROVE (all 8 syntax tokens >=5.73:1 across 4 themes, git diff --check clean).

### Status

[OK] **Completed**

### Next Steps

- Optional Wave 3 follow-ups: floating Hero queue card, optional local scheduled encrypted backup, image grid view, dedicated visual-capture harness for new Wave 1/2 surfaces, and MCP concurrency/accept-loop minor fixes.


## Session 37: Pack B Zero-TCC Dev Essentials & SwitchHosts Wave 1 MVP
<!-- trellis-session: v=2 fp=e7451703b2da7357 -->

**Date**: 2027-01-01
**Task**: Pack B Zero-TCC Dev Essentials & SwitchHosts Wave 1 MVP
**Package**: mac-devpilot
**Branch**: `main`

### Summary

Completed macOS app-merge discovery, Pack B Zero-TCC Developer Essentials (B1 WCAG color sampler, B2 read-only network/proxy/hosts snapshot, B3 picker-based /snip dynamic snippets, B4 read-only ~/.ssh/config /ssh launcher, B6 /tool micro-tools & ToolDock deep-links), and clean-room SwitchHosts v5 research, ADR-HOSTS-01 narrow elevation exception, and SwitchHosts Wave 1 MVP (models/aggregator/CAS store, hardened osascript privileged writer & DNS flush, native Settings Hosts workspace, Menu summary, and /hosts Alfred integration) with independent read-only verifier and UI design-system audit approvals.

### Main Changes

- Pack B Core & UI (68468b1, 19b34db, b690b99): ClipboardColorParser WCAG 2.1 + NSColorSampler, NetworkProxySnapshot & ServiceMenuView collapsed click-to-refresh strip, TextSnippetEngine + /snip + ClipboardSettingsView snippetsSection, SSHConfigParser + /ssh, DevMicroToolsEngine + BundledToolboxCatalog + /tool + BundledToolbox.open(toolSlug:), plus pack-b-dev-essentials.md spec.
- SwitchHosts Research & ADR (b690b99): 4-domain clean-room synthesis of SwitchHosts v5.0.4 (read-only untouched), narrow ADR-HOSTS-01 privileged /etc/hosts write exception in docs/mac-devpilot/planning/SECURITY.md, and hosts-manager.md spec.
- SwitchHosts Wave 1 Core & UI (f3e366b, 19b34db): HostsModels, HostsAggregator (HostsBaselineReader, START/END markers, IPv4/IPv6 diagnostics, unified diff, toggleComment, syntax highlighter), HostsStore (0700/0600 CAS zero-SQLite, write-once 0400 original.hosts + .bin backup), HostsPrivilegedWriter (0600 O_EXCL|O_NOFOLLOW staging, constant stdin osascript argv, validateArguments, umask 077, bounded /bin/dd, SHA-256 TOCTOU check, atomic mv -f, allowlisted DNS flush), HostsManagerController/Views (4-theme >=4.87:1 / >=5.74:1 contrast, ConfirmationArbiterStore diff sheet without .defaultAction), Menu summary, and /hosts Alfred commands.

### Git Commits

| Hash | Message |
|------|---------|
| `68468b1` | feat(mac-devpilot): add Pack B zero-TCC core engines (WCAG, net/proxy/hosts, snippets, SSH, micro-tools, toolbox catalog) |
| `f3e366b` | feat(mac-devpilot): add SwitchHosts core models, aggregator, private store, and hardened privileged writer |
| `19b34db` | feat(mac-devpilot): integrate Pack B and native SwitchHosts workspace across App, Settings, Menu, and Alfred |
| `b690b99` | docs(trellis): add Pack B and SwitchHosts specs, ADR-HOSTS-01 exception, research, and task trees |

### Testing

- [OK] [OK] verify.sh unit: exit 0 — 873 Core tests in 79 suites passed (-warnings-as-errors).
- [OK] [OK] DevPilotPetKit SwiftPM tests (-warnings-as-errors): exit 0 — 18 tests passed.
- [OK] [OK] verify.sh build && verify.sh smoke: exit 0 — Debug/Release universal arm64/x86_64 builds and smoke passed.
- [OK] [OK] verify-clipboard-preview.py --filters (PASS), verify-pack-a.py (PASS 11/11), plutil -lint project.pbxproj, git diff --check, and independent R2 core-verifier & ui-auditor APPROVE.
- [OK] [NOTE] verify-alfred-assistant.py failed 2/2 on Settings enters fullscreen due to macOS Space unavailability in this session (fullscreen config untouched); live /etc/hosts interactive admin elevation requires manual user acceptance.

### Status

[OK] **Completed**

### Next Steps

- Manual user acceptance of live /etc/hosts apply & DNS flush with macOS admin prompt, and re-run verify-alfred-assistant.py in a fullscreen-capable macOS Space.
- Optional SwitchHosts Wave 2: HTTPS remote hosts subscriptions, folder trees, history browser, and import/export.
