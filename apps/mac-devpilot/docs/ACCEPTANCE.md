# Mac DevPilot 阶段验收记录

以下记录按各自的源码、构建和目标环境解释。复跑入口、证据归档及安装后身份核验见[验证指南](../Tests/README.md)。

## 2026-12-15 V2.1 原生界面继续验收

本轮完成端口冲突显示、休息与桌宠布局、截图来源记录及直接文件搜索回归。Debug、Release 双架构构建，699 项 Core、18 项 PetKit、12 项 Ports 模型检查、199 条 Alfred 断言及最终 Settings 前台复测通过。55 个设计状态和 3 张补图已重拍，逐图保留视觉差异。本地 0.1.7（8）候选已安装并启动于 `/Applications/MacDevPilot.app`，摘要和严格签名核验通过，完整偏好摘要一致，托管会话前后均为 0。实体快捷键、VoiceOver 和硬件多屏继续待验。[完整验收报告](../../../.trellis/tasks/12-15-devpilot-ui-v21/acceptance.md)

## 命令工作台与工作流

- 文件搜索的 Core、隔离面板及性能验证见[文件搜索验收](../../../.trellis/tasks/12-12-alfred-file-search/verification.md)。
- Alfred 导入的 Core、原生夹具及 Base64、UUID Generator、Password Generator 安装版检查见[工作流导入验收](../../../.trellis/tasks/12-14-devpilot-alfred-workflow-import/verification.md)。这些安装版结果对应报告所记候选构建。
- 原生界面重构的对照流程、真实快捷键与 Carbon 回调的验证范围见[当前验证指南](../Tests/README.md)。有对应构建和运行证据后，依据该证据记录验收结论。

## 2026-11-12 通用服务目录与本地交付

通用服务配置、Colima / DeepSeek Harness / 普通 tmux 实例、逐服务显示与自启、通用托管启停、DMG 和独立 AI 提示词已完成。当前证据为 [ServiceCatalog verification](evidence/ServiceCatalog/verification.json)，下方 Ports 与早期记录保留其历史范围。

- 核心 **462 tests / 44 suites**；最终 Debug/Release 均含 arm64+x86_64。生产 codec 校验示例及提示词 YAML；隔离 Node/Python 生命周期、50 服务原生设置、Ports 目录冲突导航通过。
- 实际 CUA 核对搜索、切换保留草稿、字段遮罩、合成菜单内容的停止确认和取消焦点；程序化原生确认/取消/键盘检查通过。新一轮真实菜单栏 hit-test、CUA 键盘完成、Intel/macOS14 实机未验证；VoiceOver 按用户要求暂缓。详细边界见 [native observation](evidence/ServiceCatalog/native-interaction.md)。
- [交付记录](evidence/ServiceCatalog/catalog-delivery.json)：安装于 `/Applications/MacDevPilot.app`；配置、运行记录和完整偏好保持一致，自启关闭，无真实服务启停。DMG 只读挂载、包内容、签名、全 bundle hash 和 helper 拒绝路径通过。安装包与 [AI 提示词](../../../docs/mac-devpilot/MacDevPilot-Service-Configuration-AI-Prompt.md) 可独立分享，使用方法见 [INSTALL](INSTALL.md)。
- 本地 ad-hoc 签名，未 Developer ID 签名或 Apple 公证；已保留私有回退副本。原始更广的 DP 任务和已记录 POSIX/日志父目录竞态不由本次交付自动关闭。

## 2026-11-11 Ports 限定范围验收

Ports 的必需功能与原生交互门禁已通过：**PORT-G01–G08、G09a、G10–G15、G16a PASS**。2026-11-11 用户明确表示暂不需要旁白播报验收，本次本地交付将 **G16b（VoiceOver 导航与实际播报）记为 DEFERRED-user，未验证**。G09b（强制结束成功路径）为 **N/A-unsupported**，产品不提供该能力。这一决定不代表 VoiceOver 已通过，也不补签完整通用 Runner/IPC/YAML 产品门禁。

| 检查 | 最新结果与证据 |
| --- | --- |
| Core 与安全回归 | **393 tests / 38 suites**，Swift 6 warnings-as-errors；[实际命令](evidence/Ports/final-core-tests.json)与[测试输出](evidence/Ports/final-core-tests.txt)。覆盖扫描、身份变化、单目标 TERM、无自动升级、端点重占、偏好保留和审计失败。 |
| 原生自动检查 | **9 组模型检查 / 9 张预览**；原生按钮、初始取消焦点、程序化确认/取消通过。最新[命令记录](evidence/Ports/native-ui.json)与[结果](evidence/Ports/native/ports-native-result.json)；自动计数不替代下述实际交互。 |
| G03 同端口多 PID 选择 | 实际菜单中 PID 42000、42001 分开显示，只选择 42001 后交互确认数增加一次。累计 `confirmedPIDs=[42000,42001]` 中首个 42000 是启动基线，不能当作交互；见[稳定观察](evidence/Ports/native-interactive-single-owner/02-keyboard-and-exact-target.json)。 |
| G04 dsh 冲突导航 | 合成 3080 冲突从服务页进入 PID 42000 的精确详情，`canStartDsh=false`，dsh 启动/准备停止/停止计数全部为零；见[稳定观察](evidence/Ports/native-interactive-single-owner/03-conflict-navigation.json)。 |
| G08 服务停止整链 | [私有 tmux 集成](evidence/Ports/service-stop-integration.json)通过：真实 Router → Dashboard → Controller，普通结束关闭时仍正确路由；完整影响范围、审计先于唯一一次 C-c、旁路会话不变、自有夹具退出。 |
| G16a 菜单、键盘和视觉 | 实际菜单点击、搜索/空态、详情返回、收藏筛选、完整影响端口、鼠标取消和背景输入/无障碍树隔离通过。初始焦点取消；Tab / Shift-Tab、空格确认和 Escape 取消通过，Return 不提交。临时开启的系统“键盘导航”已还原。浅/深色、长列表/名称预览通过；见[实际交互记录](evidence/Ports/native-interaction.md)。 |
| G16b VoiceOver | **DEFERRED-user**；系统旁白启动后退出，未取得实际导航/播报证据。`voiceOverVerified=false`，截图或无障碍树不替代播报验收。 |
| 编译与静态检查 | Debug/Release × arm64/x86_64、Swift-format、Ruff、ShellCheck、plist、C fixture 与 bundle/helper 检查通过；[汇总元数据](evidence/Ports/verification.json)保留命令、退出码、平台与源码 hash。 |
| 最终通用包 | **PASS**，0.1.0（build 1）Release，App/Runner 均含 arm64+x86_64，本地 ad-hoc 签名。ZIP 完整性通过，所核验 App/Runner/plist/许可证与安装文件一致；[构建记录](evidence/Ports/delivery-build.json)、[交付记录](evidence/Ports/delivery.json)和[产物路径/hash](RELEASE-NOTES-PORTS.md)。 |
| 安装与运行 | **PASS**，`/Applications/MacDevPilot.app`；2026-11-11T02:10:12.749991+00:00 的交付记录显示 PID **20050**、已完成启动且未退出、`activationPolicy=1`（accessory），实际可执行文件位于安装包内。安装前无正在运行的旧实例；生产 App 仅为本次用户授权交付而启动，未作为测试夹具。 |
| 回退与偏好保留 | **PASS**，旧包副本、原安装包和 0600 偏好备份保存在 `../build/Ports-20261111T020619Z/rollback/`（0700）。完整偏好启动前后比对一致，Colima/dsh 自启均 false，登录项注册未改变；精确路径见[交付记录](evidence/Ports/delivery.json)。未启停真实服务、读取业务秘密、公证、上传或远端发布。 |

实际交互使用独立合成数据 App，复用产品视图；[最终 harness 来源记录](evidence/Ports/native-interactive-panel-only/harness-run.json)与[独立复核](evidence/Ports/harness-review.md)记录对应源码。没有把真实 dsh、Colima、生产 3080 或用户 App 当作终止测试夹具；没有读取真实业务参数、环境、日志或 token。正常 TERM 实测仅作用于身份核验的自有进程；其中测试运行器祖先根为合成替身，生产祖先不可读时仍拒绝。

普通结束默认关闭，生产宽限期 5 秒，无自动 TERM→KILL。扫描只覆盖当前权限可见的 TCP LISTEN；最终身份检查与信号/服务命令提交仍非原子。Intel/macOS 14 实机运行与真实登录项注册未验证，双架构编译不能替代运行。以下章节保留各历史阶段的当时状态，涉及“尚未实现”或旧 PID/产物的描述不代表本次 Ports 状态。

## 2026-11-10 启停、设置与安装交付（ADR-007）

本轮用户要求的限定功能验收 PASS。Colima/dsh 可启动与停止；dsh 停止需要精确身份核验和限时确认。原生设置提供登录启动、组件显示、每服务随 App 启动、工作目录和跳过构建选项，自启默认关闭。

- Core **196 tests / 20 suites**、定向 **100 tests / 11 suites**；包括实际隔离 tmux 启停、旁路会话保持、错误目标拒绝、持久化、登录项 fake 状态和自启/刷新竞态。
- 生产 Settings presenter 在独立 accessory App 中实际通过 visible/key/active、关闭重开、窗口复用、偏好保留和原生 Stop/Cancel 按钮验证。八张浅/深色预览已复核，无裁切。
- 最终 Swift6 warnings-as-errors、Debug/Release×arm64/x86_64、UITest编译、Swift-format/Ruff/ShellCheck/plist/diff、bundle/helper和通用包签名/许可均通过。
- 已安装 `/Applications/MacDevPilot.app` 并运行，PID **88072**；原 PID4754 正常退出，旧包保留。新包二进制与已验证产物一致；未启用真实登录项或服务自启。
- 本机服务只读检查：Colima running、dsh session/3080 present、HTTP401、Stop准备 ready；未提交确认，也未启停真实服务。

[机器证据](evidence/Lifecycle/verification.json)、[独立复核](evidence/Lifecycle/review.md) 与 [使用说明](MAINTENANCE.md) 已记录。原生菜单栏点击、Command-comma、VoiceOver、实际系统登录项注册与 Intel 实机仍未验证；完整通用 Runner/DP-05/06/08 和产品门禁未补签。启动失败且未产生可关联监听的 dsh 残留会话会被保留，App 不提供强杀兜底。

`smoke`/`bundle` 均不再启动生产 App。实际设置交互使用独立 fake harness；旧生产 UITest 在启动前明确 BLOCKED，当前仅编译验证。

## DP-01 骨架

2026-11-09：原生骨架已实现，**构建、单元测试、helper 和 App 启动烟雾检查 PASS**。DP-01 保持 in_progress，尚未验证的菜单/设置实际交互留待补验；不声明全产品 P0 PASS。

[机器可读证据](evidence/DP-01/verification.json) 包含命令、cwd、UTC、OS/架构、退出码、日志尾部/hash、源码行和源码 SHA-256。完整本机日志在 build/evidence/；[DP-00](baseline.md) 提供 Xcode/Swift/CLI 版本。

| 检查 | 结果 |
| --- | --- |
| Swift 6 Core 测试 | PASS，2 个 Swift Testing 用例，包含精确 metadata 请求与非法/空/混合 argv |
| Debug arm64 / x86_64 | PASS，两个实际 xcodebuild 退出码均 0 |
| Release arm64 / x86_64 | PASS，两个实际 xcodebuild 退出码均 0 |
| Helper 打包/执行权限 | PASS，Contents/Helpers/DevPilotRunner |
| Helper 请求策略 | PASS，help/version 成功，launch/Shell 形状输入拒绝且无哨兵文件 |
| App 启动 | PASS，测试持有的 App 进程持续启动；只关闭该测试进程 |
| 本地 .app | PASS，App/Runner 均含 arm64+x86_64，版本 0.1.0，ad-hoc 签名验证通过 |
| 静态检查 | PASS，Swift format strict lint、ShellCheck、Ruff/format、脚本语法 |
| 构建失败证据 | PASS，隔离 fake xcodebuild 四次 exit 7 均记录，整体 exit 1 |
| CI | 定义已创建：Core、四组合、无 GUI bundle/helper；未在远端运行 |
| 原生菜单/设置交互 | XCUITest FAIL（exit 65）：匹配到 title=DevPilot 的 app-owned MenuBarItem，但 frame=0×0，点击报 not hittable；设置未打开。不能据此归因为权限问题 |
| Dock / VoiceOver | XCUITest 中 accessory activationPolicy 断言通过；VoiceOver 尚未验证 |
| Intel/macOS 14 实机运行 | 未验证；交叉编译不能代替运行 |

独立代码复核无剩余阻断问题。项目自有 headermap 警告已修复；Xcode 的 CoreSimulator 版本提示、无 AppIntents 依赖的 metadata 提示不影响本次 macOS 构建，但仍保留在日志中。

## G-01～G-12 的范围

G-01 取得当前骨架的 Debug/Release、Swift 6、双架构编译证据；G-03 有 Runner 白名单拒绝的局部证据；G-12 有当前阶段的证据元数据。
G-02～G-11 的完整功能与安全验收仍待 DP-02～DP-09。服务管理、端口扫描/终止、配置持久化尚未实现。`verify.sh all` 明确返回 BLOCKED，不能用 scaffold PASS 代替完整门禁。

## 复现

```sh
apps/mac-devpilot/scripts/verify.sh scaffold
apps/mac-devpilot/scripts/verify.sh bundle
apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local
```

当前包：apps/mac-devpilot/build/MacDevPilot.app。没有 Developer ID、公证、上传或远端发布；代码未提交。


## DP-02 领域、状态与配置

2026-11-09：领域模型、可注入协议、状态归约、single-flight 协调、只读 Reconciling、配置 schema/摘要和严格 YAML codec 已实现。原始状态表及接口冻结见对应 Trellis 任务的 contract.md。

- Core：29 个 Swift Testing 用例、3 个 suite 通过；含 120 组状态组合、10 个并发重复请求、冲突与跨服务、失败所有权查询、只读恢复、Open Web 与旧配置拒绝。
- 配置：真实 YAML 往返、示例中的 flow arrays、未知字段/kind/schema、重复键/ID/服务身份、深度/大小/事件上限、alias/tag/多文档、NUL、非法 token、loopback IPv4/IPv6 与伪装主机、安全选项和信任摘要变化均有测试。
- 依赖：Yams 6.2.2 精确提交锁定；Core 中 internal CYaml 事件预检的模块可见性已通过 SwiftPM 和 Xcode 四组合构建。
- 集成回归：Debug/Release × arm64/x86_64、App/helper 启动 smoke 全部 PASS。本地包与静态检查见机器证据；CI 工作流未在远端执行。
- 独立复核发现的“所有权查询失败误判 Stopped”已修复并补测试，复核无剩余阻断项。

[DP-02 机器证据](evidence/DP-02/verification.json) 保存实际命令、退出码、工具版本、日志摘要/hash、源码行/hash、依赖提交与局限。日志原件仍位于 build/evidence/。

DP-02 不执行/停止服务，不读写用户配置，不实现 Runner 授权 broker 或信号发送。配置导入的原字节保留、恢复、冲突和持久信任属于 DP-08；URL 连接地址与重定向逐跳校验属于 DP-05。此阶段证据仅贡献 G-02/G-08/G-10，完整门禁仍待 DP-09。

DP-01 交互验收继续 in_progress；ADR-005 允许已验证的 Core 技术基线独立推进。全产品 `verify.sh all` 仍返回 BLOCKED。

## DP-03 受控执行、工具发现与诊断

2026-11-09：本阶段验收 PASS。Core 全量 **60 tests / 6 suites**、Swift 6 warnings-as-errors、Debug/Release × arm64/x86_64 构建及静态检查通过。独立复核无剩余阻断项；[机器证据](evidence/DP-03/verification.json) 保存实际命令、源码/hash、产物与限制。

- 工具/策略 7 项：受控目录、无效 override 不回退、Node shebang/PATH、完整路径 token、字面参数、最小环境、可执行文件替换/修改后授权失效。
- 执行器 10 项：真实有限 C helper 的 argv/cwd/env、双流持续消费与共享上限、非零退出、超时、取消、启动前取消不执行、TERM 忽略后继续监督、后代持管道有界返回、后代不被 TERM、重复运行关闭 FD。
- 诊断 14 项：合成凭据及敏感键/URL、含分隔符的密码、不完整 UTF-8/末行、写盘前脱敏、0600/0700、链接/目录替换拒绝、有限轮转和内存事件数。
- App 菜单栏按用户要求只显示锤子图标；Release 通用包已启动。后续验证只检查 bundle/helper，未替换或关闭用户正在运行的 App。新构建另存独立目录，路径和 SHA-256 见证据。

取消只向实际持有且身份匹配的正 PID 发 TERM，不调用 Foundation `terminate()`，不递归结束后代或自动 KILL。忽略 TERM 时报告 `cleanupPending`；管道不完整报告 `outputIncomplete`；调用者仍须复探服务。POSIX 核验/信号和路径核验/执行之间有残余竞态，不能声称原子保证。日志对未标记未知秘密不保证自动识别，导出需预览。

本阶段不接入真实 Colima/dsh/3080、不实现配置持久化或服务控制 UI；未完成 DP-01 的原生菜单点击、VoiceOver 或 Intel 实机验证。贡献 G-03/G-07/G-09/G-12 的局部证据，完整门禁仍由 DP-09 聚合。

## DP-04 Colima 多 profile 发现与生命周期

2026-11-09：本阶段验收 PASS。Colima 0.10.1 固定版本研究确认 `list --json` 是逐行 NDJSON，`status --json` 只用于已观测 Running 的详情复核；[研究记录](../../../.trellis/tasks/archive/2026-11/11-09-dp-04-colima-adapter/research/colima-cli.md)保留来源和版本。

- Core 全量 **72 tests / 7 suites**、Swift 6 warnings-as-errors、Debug/Release × arm64/x86_64 构建和 Swift-format strict 通过；Colima 定向 **12/12** 通过。
- 解析器支持 NDJSON 与受控数组 fixture，拒绝空/坏 JSON、重复 profile、外部 profile 名称和不完整 status JSON；未知状态保留 Unknown。新增字段不破坏解析。
- Profile identity 保留 Colima 原始 `colima-*` ID；`default`/`colima` 仅作为用户输入别名。每个 canonical profile 独立互斥，不同 profile 可并行。
- start/stop/restart 使用结构化 argv、120s 上限和注入 executor；退出码为零后必须重新查询，timeout/cancel/非零和状态矛盾均不报成功。未提供 `--force`、delete 或自动修复路径。
- CLI 缺失映射 NotInstalled；列表/详情坏数据为 Unknown；discover 的非零命令保留 typed failure。未执行真实 Colima、dsh 或 3080 操作。

[DP-04 机器证据](evidence/DP-04/verification.json)记录命令、UTC、工具版本、源码 hash、四组合构建和独立复核。此阶段只贡献 G-02/G-09/G-10；DP-01 UI 交互、DP-05 所有权和 DP-09 全产品门禁仍未完成。


## DP-05 当前安全切片（完整任务仍 in_progress）

2026-11-10：本次切片验证通过，**不代表完整 DP-05 生命周期验收**。原计划 ADR-003 的 DP-06/DP-08 尚未完成；bundled Runner 继续仅接受 metadata 请求。

- 授权核心：13 项测试覆盖强制完整 peer、实时身份复查、并发单次消费、防重放、配置变更后永久撤销、App 关闭/配置变化/过期与异步查询竞态、容量和文件 URL 校验。实际 App/Runner IPC 尚未实现。
- 只读 tmux：14 项测试；严格 ID/name 解析与完整输出检查、明确 socket、工具发现、External/Unknown 分类。删除可选安全检查绕过及直接执行服务命令的草稿，全部生命周期入口拒绝且零命令执行。
- 隔离 argv：tmux 3.6a 的 9 项实测通过。多 argv 的 helper PID 与 pane PID 一致；重复名称拒绝、精确/前缀查询、字面特殊字符和自然退出均有证据。独立 `;` 仍是 tmux 命令分隔符，字面 Tab 格式被转换为 `_`；使用实测 `|` 格式，未来只把受控请求 ID 传入 tmux。
- 验证回归修复：正常完成通知移至 DispatchIO 关闭 FD 之后；连续 48 次执行逐次检查 pipe FD。修复文件 URL 编码 NUL 漏检并保留合法字面百分号文件名。
- 最终 Core **100 tests / 9 suites**，Swift 6 warnings-as-errors；Debug/Release × arm64/x86_64，bundle/helper、Swift-format strict、Ruff lint/format、diff check 均通过。独立复核无本次切片剩余阻断问题。

[DP-05 机器证据](evidence/DP-05/verification.json)保留实际命令、源码行/hash、修复前失败和最终验证结果。现有菜单栏 App PID 18603 保持运行，图标仍为 hammer；新构建仅进行 bundle 校验，没有替换或启动 App。

下一前置为 DP-06 身份/端口与 DP-08 配置存储。完成后仍须实现真实握手、私有启动记录、listener 归属、loopback 连接与重定向限制、健康/日志/stop/restart 和退出恢复。`verify.sh all` 继续 BLOCKED；不归档 DP-05，不把 fake provider 当作生产证据。


## 2026-11-10 两项可用功能与参考图视觉交付

本次限定范围 PASS：Colima default 状态/显式启动，现有 dsh 状态维护，以及参考 CC Switch 的紧凑原生菜单和设置。Core **144 tests / 14 suites**（定向56/6）、warnings-as-errors、四组合构建、UITests编译、严格格式、bundle/helper、通用包签名和内容检查均通过。

真实只读运行时读取 Colima Running、dsh会话/3080监听存在、HTTP401；独立bundle携带生产ATS设置时HEAD返回200。真实SwiftUI浅/深色、Stopped与设置四张离屏图片已复核。

新版已完成本地启动，PID4754；原PID18603正常退出，旧应用包保留。应用栏继续只显示锤子图标，未启动/停止Colima或dsh、未读取日志或token。

详见 [功能说明](MAINTENANCE.md)、[机器证据](evidence/Maintenance/verification.json) 和 [独立复核](evidence/Maintenance/review.md)。原生菜单点击/VoiceOver/Intel实机、完整DP05/06/08及产品G门禁仍未补签。
