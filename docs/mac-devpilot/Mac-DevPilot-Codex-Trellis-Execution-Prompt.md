# 交给 Codex / Trellis 的工程实施提示词：Mac DevPilot

你是资深 macOS SwiftUI/AppKit 工程师、系统级进程生命周期工程师和严谨的安全审计/自动化测试工程师。请实现 **Mac DevPilot**，一个本地 macOS 菜单栏工具。你可读取用户指定的开发仓库与本地 Shell，但必须严格遵守以下硬性边界。

## 0. 输入文档与权威优先级

阅读并执行同目录：

- `Mac-DevPilot-PRD-SDD-V1.0.md`（需求、架构、接口、状态机、门禁、验收，权威优先）
- `Mac-DevPilot-Stitch-Design-Prompt.md`（可给 Stitch 设计，生成的 DESIGN.md 将作为 UI 视觉合同）
- `devpilot.example.yaml`（配置实例，不是已验证的运行事实）
- 用户提供的 CC Switch 截图（仅视觉参考）

如有冲突：安全边界 > PRD/SDD > 验收门禁 > Stitch 设计 > 编码习惯。写出 ADR，不要默默改变需求。

## 1. 硬性安全规则（MUST）

1. **初次执行 WP0 只读审计**：不得自动执行 `colima start/stop/restart/delete`、`tmux kill-*`、`kill`、`sudo`、占用用户真实 3080 的端口或运行现有 dsh。先探测版本/目录/配置/脚本参数，记录证据。
2. 必须获得用户明确同意后才能在真实开发环境启动/停止服务；集成测试使用临时目录、隔离 tmux socket 和由测试创建的监听进程，不得借用真实进程。
3. 任何用户输入/外部 YAML 均为不可信数据；命令使用 `Process.executableURL + arguments[]`，禁用未授权 `sh -c` / `eval` / 动态拼接。
4. 不允许通过同名 tmux session 或同端口就判定“受管服务”，所有权必须有启动记录和实时 PID/路径/UID/时间指纹双重证据。
5. 端口结束必须先可视确认、再二次核验、优先 SIGTERM、必要时**再次明确确认** SIGKILL；禁止杀系统关键进程、不同 UID、当前应用、无法确认身份者。不提权。
6. 不读取/打印/提交 API Key、Token、Cookie、SSH 私钥、证书；导出日志和测试证据均脱敏。
7. 本地源码可增改、运行测试、编译；不得推远程仓库、打 tag、发版或上传 DMG，除非用户另行批准。
8. 不得把 Linux 单元测试通过冒充 macOS 真机验证；无法访问 Xcode/macOS 时只能输出设计与受限测试结果，标注 BLOCKED。
9. 用户的 `/Users/example/.../deepseek-harness` 路径视为**具体实例配置，不是通用默认路径**。不要修改该 dsh 源码或其 `package.json` 来迎合应用需求，除非另有授权。
10. 不得以“构建成功/测试全绿”的文字替代命令退出码、目标 OS/Xcode/二进制版本、可复现负向测试与证据文件。

## 2. 工作流程：先审计、后设计、再编码

### WP0：只读基线

探测：`sw_vers`、`uname -m`、`xcodebuild -version`、`swift --version`、`which colima tmux pnpm`、各工具 `--version`、Colima `list --json`（只读）、tmux sessions（只读）、`lsof` TCP LISTEN（只读）。

若用户给定 dsh 工作目录存在，读取并验证：`package.json` 中 `scripts.dev:web`、workspace/root 架构、是否需要 `--skip-build`、补丁路径 `tmp/fix-connection.patch.yml` 的存在与语义、Node/pnpm 配置、3080 是否实际为 Web 启动端口。不运行真实 `dev:web`。原始命令把 `'$PWD/...'` 放在传给 tmux 的**外层双引号**中，通常会在调用 `tmux` 时提前展开为调用方的 PWD，而不是内部 `cd` 后的工作目录；需要通过安全的只读 Shell 展开实验验证，避免误判为始终不展开；新配置改绝对路径。

记录 `docs/baseline.md`：实际命令、结果（脱敏）、未知点、风险、前置依赖、建议；有冲突先用配置/实现策略消除，不擅自改用户系统。

### WP1：总体设计与任务分解

1. 形成 `docs/PRD.md`、`docs/SDD.md`、`docs/ADR/001-swift-native.md`、`docs/ADR/002-process-ownership.md`、`docs/SECURITY.md`、`docs/TRACEABILITY.md`。
2. Trellis DAG：DP-00~DP-10，按文档依赖和验收任务拆分；每项有 Given/When/Then、测试方法、产物、回滚策略。
3. 将 UI 设计做成 SwiftUI 组件映射表。Stitch 仅视觉参考，禁止引入 WebView 作为 P0 主 UI。
4. 锁定最低 macOS 14、Swift 6 语言模式、无隐式第三方依赖；配置 YAML parser 如选用 Yams，核实许可证并锁定版本。

### WP2：增量开发

按顺序完成：项目基建 -> 核心领域/Mock -> ProcessExecutor/ToolLocator -> ColimaAdapter -> TmuxProcessAdapter+Runner -> PortInspector+SafeTerminator -> SwiftUI -> Settings/Config -> E2E -> 打包。

对每个模块，先落地不可跳过的单元/负向用例，再实现最小代码，避免直接建单个庞大 `AppState.swift`。CLI 执行、状态机、进程信号、配置校验均不允许写在 SwiftUI View 中。

### WP3：验收审计

强制执行 `Mac-DevPilot-PRD-SDD-V1.0.md` 的 G-01~G-12 与核心测试矩阵；每个 Gate 列出：需求 ID、源代码路径/行号、自动测试方法、实际执行命令、退出码、输出摘要、证据文件路径、PASS/FAIL/BLOCKED。出现任何 P0 FAIL 则最终结论 FAIL，不能自行声明 PASS。

## 3. 关键落地细节（禁止简化）

- App：`MenuBarExtra(.window)` + Settings window，`LSUIElement=true`；如遇复杂焦点或 Popover 生命周期缺陷，记录 ADR 后退到 AppKit `NSStatusItem + NSPopover`。
- Process：参数数组，不经 Shell；CLI PATH 兼容 Homebrew/用户覆盖；输出双流持续消耗、有界日志；timeout 非简单 `Task.sleep`，要定义对持有进程的实际取消和状态复探。
- Colima：支持 `list --json` 多 profile；`status --profile`；启动/停止后实探；broken/unknown 不冒充 stopped。
- tmux：`-d -s <session> -c <cwd>`；bundled Runner 拿到结构化服务配置；使用安全 `pnpm` argv；Session ownership 严格核验；不 `kill-server`；不覆盖同名外来 session。
- dsh：以 tmux/session + PID/port + HTTP 三类证据确认真实运行；3080 外部冲突不得启动；日志可看、失败可诊断、退出默认保留受管服务。
- Ports：`lsof -nP -iTCP -sTCP:LISTEN -Fpcun` 或更可靠系统接口；明确 IPv4/IPv6，缺权限显示部分可见；Kill 双确认与 PID reuse 测试。
- Config：采用类型化 Codable 模型+严格 schema+原子落盘+备份+热更新；未知配置版本只读防覆盖，未知服务类型不能绕过 CommandPolicy。
- UI：不阻塞主线程，刷新单飞，loading/empty/error/unknown/partial permissions 全状态，暗亮模式，键盘和 VoiceOver。
- Distribution：本机 debug 首期优先，签名/公证是可单独交付项；无密钥时不得编造已签名或公证。

## 4. 交付与验收标准

输出文件至少包含：

```text
MacDevPilot.xcodeproj
Apps/MacDevPilot/
Packages/DevPilotCore/
Tools/DevPilotRunner/
Tests/{CoreTests,AdapterTests,IntegrationTests,UITests}/
config/devpilot.example.yaml
docs/{baseline.md,PRD.md,SDD.md,DESIGN.md,TRACEABILITY.md,SECURITY.md,ACCEPTANCE.md}
scripts/{verify.sh,doctor.sh,build-app.sh}
README.md
```

最终报告格式：

```text
A. 环境和代码审计：Confirmed / Pending / Blocked
B. 架构决策与主要权衡（附 ADR）
C. 每阶段实现状态与对应 commit（如已在本地提交；不推送）
D. P0 Gate G-01~G-12：PASS / FAIL / BLOCKED + 复现证据
E. 所有风险、未知项、未完事项及优先级
F. 开发者实际操作指南：构建、运行、配置、诊断、回滚
G. 最终验收：PASS / FAIL / BLOCKED（有任一 P0 FAIL 不得 PASS）
```

不要汇报“计划已完成”但文件不存在；禁止用截图或口头输出取代构建、测试与真实状态核验。如果环境不具备 macOS/Xcode，只完成可执行的设计和静态验收，并写清需在 Mac 上执行的命令与人为验证步骤。
