> 来源：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`
> SHA-256：`6dfd8fb1c843cc443e46254c49e0980d03d5d2c276233ca1735fd65b6cf24744`
> 2026-11-09 逐字分段引用，除本来源说明外未改写；源文件是权威。
> 用于避免 Trellis 32768-byte 单文件上下文截断；原文更新后须重新生成全部三段。

## 7. 验收测试矩阵及安全门禁

### 7.1 P0 阻断门禁

| Gate | 类别 | 必须通过的验证 | 失败处理 |
|---|---|---|---|
| G-01 | 编译 | Xcode build Debug/Release、Swift 6 strict concurrency，无阻断警告 | BLOCK |
| G-02 | 领域 | 状态机从 CLI/HTTP/port 独立证据决定状态；解析错误不是 Stopped | BLOCK |
| G-03 | 注入 | 工作路径空格/引号/Unicode/`; $(...)` 不会造成未授权命令执行 | BLOCK |
| G-04 | dsh | 3080 外部占用时不能启动、不能接管、不能 Kill | BLOCK |
| G-05 | tmux | 重复点击只一实例；外部同名 session 保留；绝不 `kill-server` | BLOCK |
| G-06 | 端口 | PID/UID/启动时间/路径变化时终止失败封闭；先 TERM 后强制确认 | BLOCK |
| G-07 | 权限 | 无权限进程不可结束；不提权、不使用 sudo | BLOCK |
| G-08 | 配置 | schema invalid、版本过新、配置丢失与热更新均有安全处理 | BLOCK |
| G-09 | 可靠性 | colima/tmux/pnpm 未安装；工作目录丢失；health 404/500/timeout；命令退出码非0 | BLOCK |
| G-10 | 生命周期 | Quit 默认不杀真实受管 dsh/Colima；重启不自动启动 | BLOCK |
| G-11 | UI | 主线程无同步外部进程，操作进行中状态正确、VoiceOver 标签存在 | BLOCK |
| G-12 | 证据 | 每个 Gate 含执行命令、时间、OS、版本、退出码、可复现证据 | BLOCK |

### 7.2 核心用例

| Case | 前提/动作 | 期望 |
|---|---|---|
| T-COL-01 | colima 未安装 | NotInstalled，不 crash |
| T-COL-02 | `colima list --json` 多 profiles | 各 profile 独立显示和操作 |
| T-COL-03 | 假冒返回不合法 JSON | Unknown + parse error，不显示 Stopped |
| T-COL-04 | start 返回 0，但实际 status 未运行 | 不显示 Running |
| T-DSH-01 | dsh directory / patch 不存在 | Start 被阻断并指明项目/补丁 |
| T-DSH-02 | tmux 存在，无端口 | Starting 在宽限期内；随后 Failed |
| T-DSH-03 | 3080 为陌生 PID 占用 | PortConflict，不自动释放 |
| T-DSH-04 | 会话名冲突但所有权未知 | 不覆盖，不停止 |
| T-DSH-05 | 同时点击 Start 10 次 | 最多 1 个受管 session 和 1 个 operation |
| T-DSH-06 | 端口可连，HTTP 500 | Unhealthy，不 Running |
| T-DSH-07 | Quit App | 原有 tmux 与 Colima 不受影响 |
| T-PORT-01 | IPv4 + IPv6 同端口 | 分别显示监听记录，按 PID 影响汇总 |
| T-PORT-02 | PID 被系统重复利用（模拟） | 复核身份失败 -> 不发送信号 |
| T-PORT-03 | kill TERM 后立即重启 | 展示 respawn，不假称端口释放 |
| T-PORT-04 | 进程是其他 UID / 系统关键对象 | 禁用 End，解释原因 |
| T-CONF-01 | 输入配置含恶意命令替换字符串 | 仅作参数文本，拒绝非法模板 |
| T-CONF-02 | 写入中断/无效 YAML | 最后可用配置完整保留 |
| T-UX-01 | 多屏+菜单栏右边缘/暗亮模式 | 不越界，按钮可达 |

### 7.3 测试分层与环境隔离

- Unit（大量，必须自动化）：domain status、config schema、tool discovery、path resolver、lsof parser、CommandPolicy、ProcessIdentity comparator、operation locking；全部通过注入 fake executor / fake clock / fake port inspector，无真实 side effects。
- Contract：每个 ServiceAdapter 的动作与状态契约；Colima 模拟 fixture；tmux session 格式 fixture；错码、超时、半有效结果。
- Integration：临时目录 + 测试专用 tmux socket（`tmux -L devpilot-it-<unique>`），可控测试 HTTP server 绑定动态端口；测试进程必须由测试创建并记录所有权；清理仅测试资源，不触碰生产/用户 dsh、Colima。
- UI：SwiftUI snapshot、重要路径 UI test、VoiceOver/键盘操作、Popover 显隐/焦点/暗色模式，包含错误/空数据和操作中状态。
- Manual on target Mac：Colima `list/status` 只读检查后取得授权才执行 start/stop；dsh 实际启动前保存已有服务状态，需显式确认用户允许；不能用用户真实 3080 进行破坏性自动测试。

### 7.4 性能与工程目标

| KPI | 基线目标 | 测量方法 |
|---|---:|---|
| Popover 首屏显示缓存 | p95 <250ms | XCUITest + os_signpost |
| 端口扫描（100 监听项） | p95 <2s | 性能 fixture / 实机 |
| 空闲平均 CPU | <2% | Instruments/Activity Monitor，记录硬件 |
| 稳态驻留内存 | <120MB | 10min 空闲样本 |
| 端口终止误杀 | 0 | 所有负向用例 |
| 日志占用 | 单操作有界 1MB UI 片段；磁盘日志轮转配置 | 压力测试 |
| 重启配置恢复 | 100% 通过 | 恢复测试 |

指标是**设计验收目标**，非未实测的事实承诺。不得以没有 Mac 实机的 Linux 模拟结果宣称 macOS 终局验收通过。

## 8. 审计与追溯交付物

`baseline.md` 环境快照；`PRD.md`；`SDD.md`；`DESIGN.md`；`ADR-001-native-swift.md` / `ADR-002-process-ownership.md`；`devpilot.example.yaml`；`TRACEABILITY.md`（需求→代码→测试→证据）；`SECURITY.md`；`ACCEPTANCE.md`（逐项 PASS/FAIL/BLOCKED）；CI 日志、最小操作演示 GIF/录屏和构建产物。

所有未知事实必须写「待确认」：3080 是否始终为 dsh 端口、`pnpm dev:web` CLI 参数是否正确、补丁是否真实存在、系统当前 Colima profile、是否允许停止现有 dsh、macOS/Xcode 版本、Sandbox/签名许可等。禁止凭空编造“已验证”。

## 9. 关键风险与优先缓解

| 风险 | 严重度 | 防线 |
|---|---|---|
| 误杀其他用户/其他服务进程 | P0 | ProcessIdentity 二次核验、只当前 UID、危险二次确认 |
| tmux 被外部手工使用 | P0 | 所有权记录 + 实时指纹、同名冲突阻断 |
| Shell 引号/变量展开错误 | P0 | argv 数组、绝对路径、Runner；测试包含空格/特殊字符 |
| 端口监听 ≠ dsh 健康 | P0 | session + PID + port + HTTP 四证据 |
| GUI PATH 缺少 Homebrew/pnpm | P0 | ToolLocator + 用户覆写 + 开始前 doctor |
| 异步 stop/start 竞态 | P0 | actor 单飞、操作 ID、主动复探 |
| 配置可被植入恶意命令 | P0 | 禁止静默自动执行、受控模板、显式授权与可见日志 |
| 代码签名/分发 | P1 | 内部本机先验证，外部分发签名公证 |
| 资源过度轮询 | P1 | 按可见性暂停/自适应调度 |

## 10. 后续路线

- **MVP 1**：原生菜单栏 + Colima profiles + dsh + port inspection + 安全终止 + 配置/UI + P0 门禁。
- **MVP 1.1**：通用命令服务模板、可编辑多服务、保存常用端口、启动依赖与个人场景编排。
- **MVP 2**：Docker Compose、Redis/Postgres、本地 API、代理服务、AI coding sessions（Cursor/Claude Code/Codex 等）适配；不向 AI 直接暴露无限制 `exec`。
- **MVP 3**：可选本地受控 CLI / JSON-RPC 接口，为 Codex/Trellis 提供**带审计与显式授权**的查询/动作能力；默认只读、动作白名单和风险分级。

## 11. 可核验资料

- Apple MenuBarExtra: https://developer.apple.com/documentation/swiftui/menubarextra
- Apple NSPopover: https://developer.apple.com/documentation/appkit/nspopover
- Apple Process arguments: https://developer.apple.com/documentation/foundation/process/arguments
- Apple SMAppService: https://developer.apple.com/documentation/servicemanagement/smappservice
- Apple Distribution: https://help.apple.com/xcode/mac/current/en.lproj/dev033e997ca.html
- Colima profiles: https://colima.run/docs/profiles/
- Colima commands: https://colima.run/docs/commands/
- tmux manual: https://libtmux.org/en/tmux/latest/manual/
- ColimaBar (MIT): https://github.com/tdi/colimabar
- SwiftBar: https://swiftbar.github.io/SwiftBar/
- xbar (MIT): https://github.com/matryer/xbar
- Google Stitch 2026 DESIGN.md: https://blog.google/innovation-and-ai/models-and-research/google-labs/stitch-design-md/
