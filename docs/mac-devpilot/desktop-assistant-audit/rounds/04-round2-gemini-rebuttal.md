# Round 2 — 对抗性辩护、交叉复核与架构收敛报告（`04-round2-gemini-rebuttal.md`）

> **审计元数据**
> - **角色**：Worker 1（Gemini — `Adversarial Defender & Architecture Reconciler`）
> - **日期**：2026-12-06
> - **交叉核验输入**：
>   - [01-round1-gemini-arch.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/desktop-assistant-audit/rounds/01-round1-gemini-arch.md)（`ARCH-001..012`）
>   - [02-round1-gpt-bugfinder.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/desktop-assistant-audit/rounds/02-round1-gpt-bugfinder.md)（`REQ-001..020`、`BF-001..012`）
>   - [03-round1-claude-redteam.md](file:///Users/example/orca/workspaces/oh-my-tools/langouste/docs/mac-devpilot/desktop-assistant-audit/rounds/03-round1-claude-redteam.md)（`SEC-001..021`、`SCOPE-001..022`、`EXP-01..06`）
> - **本轮复核仓内锚点**：`DiagnosticRedactor.swift:51-92`、`scripts/build-app.sh:1-42`、`NativeProcessInspector.swift:105-180`、`ServiceCatalogMigration.swift:32-49`、`ProcessProtectionPolicy.swift:25-66`、`ConfigRepositoryStorage.swift:4-5`、`ServiceCatalogModel.swift:350-382`、`ServiceCatalogPreferences.swift:67-95`、`apps/desktop/src-tauri/tauri.conf.json`、`docs/mac-devpilot/planning/SECURITY.md`、`docs/mac-devpilot/planning/ADR/002-process-ownership.md`、`git show f1c771c`、`.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/verification.md`。
> - **口径声明**：全篇严格区分 `[实测基线]`、`[统计推导/工程估算]` 与 `[待业务与合规签署]`；只读复核，零业务代码修改，零秘钥接触。
> - **裁决汇总**：覆盖全部 55 条他方发现（拆为 **38 条机读裁决条目**）：
>   - 按条目计：**`34 confirmed / 0 false-positive / 4 disputed`**
>   - 按原始编号计（55 条）：**`51 confirmed / 0 false-positive / 4 disputed`**（`SEC-001`、`SCOPE-002`、`SCOPE-009`、`SCOPE-014`）

---

## 1. 机读交叉裁决清单（JSON）

```json
{
  "verdicts_on_gpt_bf": [
    {
      "id": "BF-001",
      "verdict": "confirmed",
      "evidence": "[实测基线] ClipboardCapturePolicy.swift:73-76 优先 .image 且跳过 permitsText；ClipboardPasteboard.swift:142-146 PNG 快路径直返 rawData 未剥离 tEXt/iTXt/zTXt 元数据块；.trellis/spec/mac-devpilot/native/clipboard.md:24 锁定单 item 图片优先契约。",
      "architecture_patch": "在 ClipboardPasteboard.extractImage 中取消对含辅助文本块（tEXt/iTXt/zTXt）PNG 的 rawData 快路径，经 ImageIO 重新编码以剥离文本元数据（不破坏图片优先契约）；叠加 SEC-009 的二维码 otpauth:// 拒收及磁盘模式图片默认关闭；文案明确 L1 文本检测保障域。"
    },
    {
      "id": "BF-002",
      "verdict": "confirmed",
      "evidence": "[实测基线] ServiceCatalogMigration.swift:38-47 ServiceExecutionDigest 仅编码 serviceID/config/toolPaths，不读取脚本正文哈希；ManagedLaunchPlan.make 每次启动按现行文件重新生成 stamp。",
      "architecture_patch": "接受 SCOPE-005 砍掉 ~/.agents/skills 脚本执行与 MCP Client；若远期引入任何外部脚本信任，必须与 ServiceExecutionDigest 分库，使用独立内容 SHA-256 清单并在执行前重算校验。"
    },
    {
      "id": "BF-003",
      "verdict": "confirmed",
      "evidence": "[实测基线] CommandPolicy.swift:6-9,133-163 与我方 ARCH-006 交叉印证：拒绝 shell 名称与非 Node shebang（含 #!/usr/bin/python3）。GPT 在 REQ-007 补充准确：原生 python3 二进制不在 forbiddenExecutables，但 ToolLocator.swift:95 解析软链并覆写 argv[0] 仍破坏 venv pyvenv.cfg。",
      "architecture_patch": "接受 SCOPE-020 移除 Cron/Precheck 脚本执行面；任何短命探针限定为 DevPilotCore 内置编译型原生探针，不放宽 CommandPolicy。"
    },
    {
      "id": "BF-004",
      "verdict": "confirmed",
      "evidence": "[实测基线] 与我方 ARCH-002 完全一致：ClipboardDiskStorage.swift:700 mkdir(..., 0o700) 与 :708 严格校验 0o700，在多线程宿主调用进程级 umask(0o177) 将把并发创建的目录掩码为 0o600 并触发 .unsafeStorage。",
      "architecture_patch": "严禁在宿主进程调用 umask()；且按 Clash B 裁决，Radar v1 直接取消自定义 Hook UDS。"
    },
    {
      "id": "BF-005",
      "verdict": "confirmed",
      "evidence": "[实测基线] ManagedRunnerTransport.swift:173 Darwin 平台无 bindat(dirFD)，bind(path) 仍按字符串解析路径，open/fstat 目录后存在同 UID 路径替换 TOCTOU；lstat 后 unlink 同样非原子。",
      "architecture_patch": "Radar v1 移除自定义 Hook UDS（见 Clash B）；任何未来 UDS 监听须用每实例随机短路径 + flock + unlinkat(dirFD) + bind 后目录/socket inode 交叉复核，并在安全合同 v2 中诚实声明同 UID 残余 TOCTOU 边界。"
    },
    {
      "id": "BF-006",
      "verdict": "confirmed",
      "evidence": "[统计推导/工程估算] SO_RCVTIMEO=2s 仅约束单次 read 字节间隔，1 字节/1.9s 慢滴 64 KiB 可占连接 34.59 小时；且阻塞 read 落在 actor 会饥饿协作线程池（对齐 ManagedRunnerTransport.swift:136-149,211-220 显式将 poll 移出执行器的既有设计）。",
      "architecture_patch": "任何未来 UDS 服务端强制使用 O_NONBLOCK + DispatchSource.makeReadSource + 单调端到端整帧总截止（≤1s）+ 并发连接上限（16）+ 每 PID 限速。"
    },
    {
      "id": "BF-007",
      "verdict": "confirmed",
      "evidence": "[统计推导/工程估算：ACP 规范] session/cancel 仅取消当前 prompt turn，不保证 Agent 进程及 MCP 子进程退出，且要求对悬挂 session/request_permission 回复 cancelled。",
      "architecture_patch": "将 cancelTurn 与 terminateSession 状态机彻底分离；Phase 1–2 按 SCOPE-008 取消自研 ACP Client，若未来重启则以 Process.terminationHandler 为唯一进程退出证据。"
    },
    {
      "id": "BF-008",
      "verdict": "confirmed",
      "evidence": "[统计推导/工程估算：Codex 官方契约] codex exec --json 为单向事件流，无执行前 request_permission 双向屏障。",
      "architecture_patch": "将 probeAvailability() -> Bool 替换为结构化 BackendCapability（显式标注 supportsPreExecutionApproval）；Phase 1–2 不接入 Tier 1B CLI 委托（见 SCOPE-008）。"
    },
    {
      "id": "BF-009",
      "verdict": "confirmed",
      "evidence": "[实测基线] ManagedRunnerTransport.swift:111 为 4 字节长度头 JSON；PLAN:401 将 NDJSON 解码混用于 Tier 1C SSE，但 WHATWG SSE（event:/data:/多行拼接）并非 NDJSON。",
      "architecture_patch": "传输层与 framing codec 解耦；Phase 1b 仅实现单一 OpenAI 兼容 HTTP 后端，使用 URLSession.AsyncBytes 专用 WHATWG SSE 状态机解析器。"
    },
    {
      "id": "BF-010",
      "verdict": "confirmed",
      "evidence": "[实测基线] RESOURCE-ACCEPTANCE.md:7 明确 37.73 MiB 为旧窗口末次 RSS（非均值），且早于 2026-12 剪贴板图片合入；与我方 ARCH-004 共同证伪“37.73 + 15 = 52.73 MiB 绝对门禁”。",
      "architecture_patch": "Phase 0 强制落地磁盘模式剪贴板原图懒加载，并按 (clipboard=off) 与 (clipboard=on, 50 图) 双配置重测同构建基线，同步记录稳定/峰值 RSS 与 phys_footprint。"
    },
    {
      "id": "BF-011",
      "verdict": "confirmed",
      "evidence": "[统计推导/工程估算：Swift SE-0314] 单行 4 MiB 不约束流总内存；且 GPT 准确击中我方 Round 1 ARCH-001 补丁漏洞——.bufferingNewest(256) 在背压下会静默丢弃 approvalRequested / finished 等不可丢控制事件！",
      "architecture_patch": "全面修订我方 Round 1 ARCH-001 补丁（详见 Clash A）：Phase 1b HTTP SSE 直接用 pull 型 URLSession.AsyncBytes 消除无界流；未来子进程流式传输拆分为“永不丢帧的控制通道 + 字节限额/暂停 DispatchIO 读的真背压数据通道”，且 onTermination 仅解绑消费者不遗弃进程监督。"
    },
    {
      "id": "BF-012",
      "verdict": "confirmed",
      "evidence": "[实测基线] LaunchAuthorizationBroker.swift:89-95 使用 32 字节随机 nonce + 字段/对端身份比对，无非对称签名或 MAC。",
      "architecture_patch": "更正 PLAN:80 术语为“同用户且绑定进程身份的一次性 nonce 授权”，不引入多余密码学签名体系。"
    }
  ],
  "verdicts_on_glm_sec": [
    {
      "id": "SEC-001",
      "verdict": "disputed",
      "evidence": "[实测基线] build-app.sh:35-37 与 project.pbxproj:116-117 确为 ad-hoc（codesign --sign -）且无 Hardened Runtime；确认 ad-hoc cdhash 变更会破坏 Keychain ACL。但有两处实现机制分歧：(1) 无 Apple Team ID/Provisioning Profile 时，本机自签证书仅支持传统登录钥匙串（kSecUseDataProtectionKeychain=false），调用 Data Protection Keychain 会报 errSecMissingEntitlement (-34018) [统计推导/工程估算]；(2) build-app.sh 在 Debug 下启用 --options runtime 时必须为 Debug 配置附加 com.apple.security.get-task-allow，否则破坏 Xcode/LLDB 调试与 verification.md:17 的 LLDB 夹具；(3) NativeProcessInspector.swift:117-162 仅使用 libproc/getpeereid，无 Hardened Runtime 时 macOS SIP 仍阻止非 root 同 UID 进程对无 get-task-allow 二进制调用 task_for_pid（exploit_steps #6 高估了 task_for_pid，但 DYLD_INSERT_LIBRARIES 风险成立）。",
      "architecture_patch": "Phase 0 在 build-app.sh 支持可选 DEVPILOT_SIGN_IDENTITY（本机自签开发证书，CI/无证书环境仍回退 ad-hoc 不破坏现有脚本），启用 --options runtime（Debug 带 get-task-allow、Release 剥离），DevPilotRunner 同步签名且经确认不影响 libproc/getpeereid 对端校验；CredentialStore 通过协议注入 fake 供 swift test 运行，实机显式指定传统登录钥匙串并跑通 EXP-01。"
    },
    {
      "id": "SEC-005",
      "verdict": "confirmed",
      "evidence": "[实测基线] ClipboardCapturePolicy.swift:41-49 仅 6 条 .caseInsensitive 正则（确认 Bearer authentication 与 sk-notification 误报及 18/21 漏收）；DiagnosticRedactor.swift:56-62 缺少 JSON 引号键、PASSWD/Pwd、Webhook、裸 sk-proj-/PEM（GPT REQ-020 同步复现）；规则 3 贪婪吃至行尾破坏单行 JSON/logfmt 上下文。",
      "architecture_patch": "采用表驱动 SecretScanner 统一引擎：L1 扩充高置信结构化规则（Provider 前缀+长度、Webhook 域名、严格 Base64URL 头解码 JWT、区分大小写 Bearer 非英文词）与严格式值形态的 key=value（避免误伤代码声明）；L2 修复行尾过度吞噬为值边界截断；建立 ≥300 条合成语料，以可度量漏收/误报门禁替代“100%”空口径 [待业务与合规签署]。"
    },
    {
      "id": "SEC-006",
      "verdict": "confirmed",
      "evidence": "[实测基线] 源码复核 DiagnosticRedactor.swift:59-61 确为未锚定贪婪字符类 + 无占有量词（对照 ClipboardCapturePolicy.swift:44 已显式使用 (?<![a-z0-9+.-]) 与 *+），在连续 [A-Za-z0-9_-] 串上必然触发 Θ(N²) 回溯，直接阻塞 OperationJournal actor 并卡死 SafeProcessTerminator/ManagedTmuxController 审计意图落盘。升级我方 Round 1 ARCH-012（Low）为 Phase 0 P0 阻塞项。",
      "architecture_patch": "Phase 0 立即重写 DiagnosticRedactor.swift:59-61：URL 规则先用 O(N) 字面查找 '://' 再向前限长 32B 校验 scheme；键名规则先定位 '=' / ':' 分隔符再向前限长 128B 提取标识符并按结构边界截断值；所有正则改为 static let；OperationJournal.sanitize 增加单行 2 KiB 预截断；固化 64 KiB 对抗样本 <50ms 单测门禁。"
    },
    {
      "id": "SEC-007",
      "verdict": "confirmed",
      "evidence": "[实测基线] DiagnosticRedactor.swift:3-13 的 DiagnosticPreview 仅含 text/requiresUserPreview/droppedIncompleteTail，无出站完整字节 SHA-256 绑定；PLAN:130,290 仅预览剪贴板而非完整拼装请求。",
      "architecture_patch": "引入单一出站通道 EgressGate.prepare(serializedBody:endpoint:) -> ApprovedEgressPayload(body, sha256, redactionSummary, endpointDigest)；网络层只接受已确认的 ApprovedEgressPayload；占位符采用每回合随机不可逆别名（绝不反向还原模型输出）；@bot 上下文上限收紧至 16 KiB。"
    },
    {
      "id": "SEC-012",
      "verdict": "confirmed",
      "evidence": "[实测基线] CommandPolicy.swift:6-9 与 ProcessExecutor.swift:54-62 无法约束子 CLI 内置 Bash/Read/WebSearch；非 --bare 的 claude -p 在未信任 cwd 自动加载项目 hooks/.mcp.json。",
      "architecture_patch": "接受 SCOPE-008：Phase 1–2 不接入 Tier 1A/1B 子 CLI 委托，重度编码经 Orca Level 1/2 转交；若远期重启，强制 --bare、禁用 terminal/fs/mcpServers 客户端能力声明、封禁 --dangerously-skip-permissions 与宽泛 --allowedTools。"
    },
    {
      "id": "SEC-013",
      "verdict": "confirmed",
      "evidence": "[实测基线] LaunchAuthorizationBroker.swift:82 与 SafeProcessTerminator.swift:86 授权有效期硬上限 30s，与 PLAN:133,492 的 5 分钟 IM 确认卡直接冲突，且引入 3 跳远程信任面与混淆/重放风险。",
      "architecture_patch": "接受 SCOPE-007/SCOPE-018：移出路线图，降级为只出不进的通知，由既有 Hermes/OpenClaw 代发，DevPilot 零入站 IM 凭据与接口。"
    },
    {
      "id": "SEC-019",
      "verdict": "confirmed",
      "evidence": "[实测基线] 本机 5 个目标 Hook 文件中有 4 个已由 Orca 托管（~/.claude/settings.json 59 KB、~/.codex/hooks.json、~/.cursor/hooks.json、~/.hermes/config.yaml 21 KB）；ConfigurationCodec.swift:22,44 的 Codable 往返会破坏手写 YAML；command hook 默认 600s 超时爆炸半径覆盖全机。",
      "architecture_patch": "接受 SCOPE-004：Radar v1 取消自定义 Hook 共存安装器，完全改走 Orca Level 0 只读桥接（详见 Clash B）。"
    },
    {
      "id": "SEC-002/003/004",
      "verdict": "confirmed",
      "evidence": "[实测基线] 同 UID 下 ps -E 可读环境变量且子进程继承父 env（推翻 PLAN:405 环境变量防泄密前提）；ConfigRepositoryStorage.swift:4-5 已明言不声称同 UID 并发原子性；docs/mac-devpilot/planning/SECURITY.md:7 与 ADR/002:27 未覆盖 Keychain/出站 LLM；PLAN:191 确实写反为“写在确定性 Swift 代码与 DevPilotRunner 之外”。",
      "architecture_patch": "Phase 0 产出《安全合同 v2》（修正 PLAN:191 措辞、明确三类对手与同 UID 伤害半径）；如实将 service-trust.json 降级表述为“防意外配置漂移”；剪贴板高风险偏好（storageMode/retention/captureImages）迁出 UserDefaults 至 0600 私有文件。"
    },
    {
      "id": "SEC-008/009/010",
      "verdict": "confirmed",
      "evidence": "[实测基线] ClipboardController.swift:36,536-554,603,692 与 ClipboardPasteboard.swift:90-99 证实：Swift CoW String 无法验证物理内存抹除；微工具回写缺少 org.nspasteboard.transienttype；前景 bundle ID 无法覆盖浏览器扩展/pbcopy；香农熵实测无法区分 SRI 哈希(5.15)/中文(5.24)与密钥(5.00)。",
      "architecture_patch": "OD-3 改用 B+ 零驻留拦截提示条（见 Clash E）；L1 严禁引入熵阈值（熵仅用于 L2 预览高亮）；/tool 输出回写附带 org.nspasteboard.transienttype + 自写 marker；磁盘模式下图片采集默认关闭并加 CIDetector 二维码 otpauth:// 拒收。"
    },
    {
      "id": "SEC-011/014/015",
      "verdict": "confirmed",
      "evidence": "[实测基线] ProcessProtectionPolicy.swift:53-62 确未覆盖 Orca/Hermes/OpenClaw/limactl/ollama；PortAuditEvent 缺 origin 字段；MacDevPilotApp.swift:192-206 硬编码 CombineLatest4 无法承载 6+ 新增确认面（与我方 ARCH-003 互相印证）；旗舰流程恒接触剪贴板令 isTaintedSession 信息熵趋零。",
      "architecture_patch": "删除 ToolPermissionPolicy.isTaintedSession，改为动作侧 ActionOrigin 来源标签 + 确定性快照逐字段绑定；LLM 来源提案卡限一卡一动作、叠加生态进程保护名单、400ms 点击冷却且禁用回车；Phase 0 抽出单一模态槽位 ConfirmationArbiter 替换 CombineLatest4。"
    },
    {
      "id": "SEC-016/017/018",
      "verdict": "confirmed",
      "evidence": "[实测基线] SmartBreakDetectors.swift:34,43,92 确含离席与前台应用情报；Info.plist:25-35 仅对 127.0.0.1 开 ATS 例外（LoopbackHTTPProbe.swift:38 仅重写 localhost）；Ollama :cloud 与本地转发网关证实回环地址≠本地推理；本机 ~/.agents/skills 238 项构成信任疲劳。",
      "architecture_patch": "移出 Phase 1 MCP Server 与 Phase 2 MCP Client/Skill 加载；端点数据类别改由用户显式声明（onDevice/privateGateway/publicCloud）并纳入配置信任摘要；Info.plist 使用 NSAllowsLocalNetworking 并用测试锁定禁止 NSAllowsArbitraryLoads。"
    },
    {
      "id": "SEC-020/021",
      "verdict": "confirmed",
      "evidence": "[实测基线] apps/desktop/src-tauri/tauri.conf.json 确无任何 deep link 配置；ClipboardPanel.swift:627,707 已有 Text(verbatim:) 良好实践。",
      "architecture_patch": "取消 Tier B Deep Link（防触及 ToolDock /2fa 与 CPA 隔离红线）；所有模型/外部状态文本一律 Text(verbatim:)，禁止 Markdown 渲染器解析可点击链接。"
    }
  ],
  "verdicts_on_glm_scope": [
    {
      "id": "SCOPE-001",
      "verdict": "confirmed",
      "evidence": "[实测基线] PLAN:448 将 5 个子系统（约 20 项交付物、含 3 个全新信任面）塞进 3–4 周，与我方 ARCH-011 工期估算结论一致。",
      "architecture_patch": "采纳 GLM 的 1a/1b/1c 三步渐进切片替代我方原 1A/1B（详见 Clash D）：1a 确定性 15 秒（零出网/零新进程）→ 1b @bot 单一 OpenAI 兼容 SSE 文本诊断 → 1c 按使用数据决定是否落地的一卡一动作提案卡。"
    },
    {
      "id": "SCOPE-002",
      "verdict": "disputed",
      "evidence": "[实测基线] 经 git show f1c771c、ServiceCatalogModel.swift:369-380、ServiceCatalogPreferences.swift:67-95、.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/verification.md:10-15 与 CPU-20261120/README.md:7,23 交叉证实：2s 空闲 CPU 循环已定位并修复（50 服务降至 0.043%，Release 均值 0.05%），同意降级为回归门禁。但 GLM 重定的 4 项 Phase 0 遗漏了关键内存债务：ClipboardHistoryRepository.swift:173-182 全量常驻 64 MiB PNG + 8 MiB 文本，不先做磁盘模式原图懒加载（ARCH-004）与 DiscoverySession 单例化（ARCH-008），Phase 1 的 ≤+15 MiB 门禁在数学上必败。",
      "architecture_patch": "合并双方 Phase 0（总计 2 周）：(1) 可选本机自签证书 + Hardened Runtime + EXP-01；(2) DiagnosticRedactor 线性时间修复 + ≥300 合成检测语料；(3) 安全合同 v2 + ConfirmationArbiter + GlobalHotKeyRegistry；(4) 剪贴板磁盘模式原图懒加载 + DiscoverySession 单例 + 双配置 R-01..R-07 回归门禁。"
    },
    {
      "id": "SCOPE-004",
      "verdict": "confirmed",
      "evidence": "[实测基线] Orca 已托管 4/5 目标 Hook 文件（SEC-019），且自定义 Hook UDS 同时触发 BF-004/005/006 与 SEC-002 四个结构性缺陷。",
      "architecture_patch": "Radar v1 仅做 Orca Level 0 只读桥接 + Tier 3 进程存活诚实兜底，移除自定义 Hook 安装器与 UDS 接收器。"
    },
    {
      "id": "SCOPE-007",
      "verdict": "confirmed",
      "evidence": "[实测基线] 结合 SEC-013 与 REQ-016（30s Broker vs 5min IM 卡冲突），IM Bridge 引入高风险远程输入面且与已有 Hermes/OpenClaw 网关高度重叠。",
      "architecture_patch": "移出路线图，降级为只出不进通知，由既有 Hermes/OpenClaw 代发。"
    },
    {
      "id": "SCOPE-008",
      "verdict": "confirmed",
      "evidence": "[实测基线] 结合 ARCH-006（CommandPolicy/DevPilotRunner 耦合）、BF-007/008（ACP cancel 与 Codex JSONL 非审批协议）及 SEC-012（CLI 绕过边界），在 Swift 中重写 5 个异构 CLI 适配器属于重复造 Orca 轮子。",
      "architecture_patch": "取消 Phase 3 自研 ACP/Stream-JSON 适配器，重度多文件任务通过 Orca Level 1/2 委托。"
    },
    {
      "id": "SCOPE-015",
      "verdict": "confirmed",
      "evidence": "[实测基线] 结合 SEC-018 与 REQ-013，回环地址不能代表本地推理（Ollama :cloud / 本地转发代理），我方放弃 Round 1 OD-2 的回环启发式，完全采纳显式数据类别路由。",
      "architecture_patch": "按 EndpointTrustClass（onDevice/privateGateway/publicCloud）显式路由：敏感上下文默认仅发 onDevice，无可用本地模型时停止并提示，绝不静默回退云端。"
    },
    {
      "id": "SCOPE-016",
      "verdict": "confirmed",
      "evidence": "[实测基线] 结合 REQ-001、SEC-005、SEC-008，60s 隔离区无法验证物理抹除且叠加残缺脱敏器会把被拒密钥洗白落盘；B+ 零驻留拦截提示条直接读取仍在系统剪贴板的内容，代码更简、零滞留副本。",
      "architecture_patch": "放弃我方 Round 1 压缩版 OD-3 A，采纳 B+ 零驻留方案，并补齐 changeCount 一致性校验、脱敏后二次 L1/L2 复检与 transienttype 回写（见 Clash E）。"
    },
    {
      "id": "SCOPE-018",
      "verdict": "confirmed",
      "evidence": "[实测基线] 与我方 Round 1 反对 OD-5 A 方向一致，且接受 GLM 更彻底的“只出不进（B−）”立场。",
      "architecture_patch": "OD-5 锁定为 B−：零入站 IM 通道、零 IM 写确认卡。"
    },
    {
      "id": "SCOPE-003/005/006",
      "verdict": "confirmed",
      "evidence": "[实测基线] 同步消除我方 ARCH-005（ClipboardDiskStorage vs FTS5/WAL/trigram 五重冲突）与 ARCH-007（Phase 1 MCP Server 缺跨进程 UDS 桥接）以及 SEC-016/017（MCP/238 Skill 投毒面）。",
      "architecture_patch": "移出 Phase 1 MCP Server（仅留进程内只读 DTO）；砍掉 MCP Client、~/.agents/skills 正文加载与 SOUL/USER/MEMORY+FTS5 记忆库，@bot 仅保留有界内存环形最近 20 条问答（一键清空）。"
    },
    {
      "id": "SCOPE-009",
      "verdict": "disputed",
      "evidence": "[实测基线] 确认取消 Tier B Deep Link（SEC-020，tauri.conf.json 无配置）及低频 Tier A 工具；但反驳将 UUID/Hash 与 JWT 一并砍至仅剩 3 工具：(1) GLM 反对 UUID/Hash 的理由是“与熵规则冲突（SEC-010）”，但在 SEC-010 已裁决 L1 禁用熵阈值且 /tool 回写打 transienttype 后，该冲突完全不存在；(2) 仅用户显式触发 /tool jwt 直读当前系统剪贴板做纯本地只读解码（零后台采集、零落盘、约 80 LOC Swift），解决 ARCH-012/REQ-019 且具备极高联调 ROI。",
      "architecture_patch": "Phase 1a 保留 5 个零出网纯 Swift 微工具：JSON 格式化/压缩、时间戳互转、Base64/URL、只读直读剪贴板 JWT 解码、UUID/SHA-256（全部打 transienttype + 自写 marker）；取消 Tier B Deep Link 与剩余 7 个 Phase 2 工具。"
    },
    {
      "id": "SCOPE-010/011/019/020",
      "verdict": "confirmed",
      "evidence": "[实测基线] 取消 Tier 1 子 CLI 后，StreamingAgentTransport 失去存在前提；HUD 为模态单请求无需 Lane 队列；Ollama/MLX-LM/OpenAI 均支持 OpenAI 兼容 SSE；Cron/Heartbeat/Precheck 与 Orca Automations / Hermes Cron 重叠且触及 CommandPolicy 限制（ARCH-006/BF-003）。",
      "architecture_patch": "Phase 1b 仅实现单请求并发上限=1 + 单一 OpenAI 兼容 SSE（URLSession.AsyncBytes）+ Esc 即 Task.cancel()；移除 Cron/Heartbeat/Precheck/碰撞检测；将 GLM 提出的“攻击面预算门禁”（出站端点/入站接口/子进程种类/确认面计数）纳入阶段验收。"
    },
    {
      "id": "SCOPE-012/013/017/021",
      "verdict": "confirmed",
      "evidence": "[实测基线] ClipboardHistoryRepository.swift:345-364 的 isPinned 已覆盖基础片段能力；WP6/7/11 重型主窗口与 Orca/Docker 重叠并违背内存预算；App Intents/OCR/FoundationModels 扩大权限与签名面。",
      "architecture_patch": "砍掉 /snippet 变量、/note、/env 与 V2 重型主窗口（WP6/7/11）；WP10 仅作 @bot 脱敏日志尾上下文源；App Intents/OCR/FoundationModels 移至“暂无计划”。"
    },
    {
      "id": "SCOPE-014",
      "verdict": "disputed",
      "evidence": "[实测基线] 确认 A′ 精确前缀+空格触发与破坏性动作禁用回车；但反驳 GLM 建议“用 Tab 切换模式”：ClipboardPanel.swift:96-125 由 NSTextField + NSHostingView（含 Picker/Toggle/Button）组成，AppKit 使用 Tab 驱动标准 Key-View Loop 键盘焦点遍历，劫持 Tab 会破坏 Full Keyboard Access 与 VoiceOver 辅助功能。",
      "architecture_patch": "采纳 A′ 精确前缀+空格路由（/svc /port /tool @bot ）与顶部颜色标识模式栏，模式切换使用 ⌃Tab / ⌘K 或显式模式快捷键，保留 Tab 供 AppKit 键盘焦点无障碍遍历。"
    },
    {
      "id": "SCOPE-022",
      "verdict": "confirmed",
      "evidence": "[实测基线] PLAN:9-13 缺失威胁模型章节，PLAN:191 语义写反，竞品数据与 Snyk ToxicSkills 引用缺少访问日期与主来源锚定。",
      "architecture_patch": "Phase 0 补齐《威胁模型与安全合同 v2》，修正 PLAN:191，将未实测外部数据全部降格标注 [统计推导/工程估算] 并钉死引用日期。"
    }
  ]
}
```

---

## 2. 五大核心技术交锋的直接辩护与架构修订

### 交锋 A：我方 `ARCH-001`（`.bufferingNewest(256)`）vs GPT `BF-011`（控制帧静默丢失）

- **坦承失误与精准归因**：GPT 的 `BF-011` **完全击穿**了我方 Round 1 `ARCH-001` 中给出的 `.bufferingNewest(256)` 补丁。在 Swift 标准库（SE-0314）中：
  - `.bufferingNewest(256)` 满队列时丢弃**最旧元素**：若 Agent 先发出 `.approvalRequested(approvalID:)`，紧随其后高速刷出 256 帧日志/文本增量而 `@MainActor` 来不及消费，`.approvalRequested` 会被静默丢弃，CLI 陷入永久悬挂等待审批；
  - 若改为 `.bufferingOldest(256)`，则在满队列时丢弃**最新元素**，可能直接丢掉终态 `.finished(exitCode:cleanupPending:)`；
  - 仅按**条数（256）**限流而不按**总字节**限流同样失败：单帧 4 MiB × 256 = 1 GiB `[统计推导/工程估算]`，瞬间击穿整个 App 内存预算。
- **修订后的 Swift 6 传输架构（按阶段分治）**：
  1. **Phase 1b（Fast Path 唯一实现：OpenAI 兼容 HTTP SSE）**：因采纳 `SCOPE-008/010/019`，Phase 1b **不需要子进程 `StreamingAgentTransport`，也不需要易错的 `AsyncThrowingStream` 中转缓冲！**直接使用 Swift 标准 Foundation 的 **pull 型 `URLSession.shared`（隔离 `.ephemeral` session）`bytes(for:)` → `AsyncBytes`**：
     - 消费者每 `await` 一次才拉取下一块 TCP 数据，内核 TCP 滑动窗口天然提供零丢帧背压；
     - 叠加独立 WHATWG SSE 解析器（修复 `BF-009`，单事件上限 `64 KiB`，单回合总输出上限 `256 KiB` `[统计推导/工程估算]`）；
     - `Esc` 或 HUD 取消直接 `turnTask.cancel()`，由 `URLSession` 立即断开连接，零残留 FD。
  2. **远期子进程流式传输规范（若 Phase 3+ 独立 ADR 重启 Tier 1）**：彻底废除单流 `.bufferingNewest`，改用**双通道（不可丢控制面 + 真背压数据面）**：

```swift
/// 修订版 Swift 6 双通道流式会话契约（彻底修复 ARCH-001 与 BF-011）
public enum AgentControlEvent: Sendable, Equatable {
  case stateChanged(AttentionState)
  case approvalRequested(approvalID: String, toolName: String, summary: String)
  case finished(exitCode: Int32?, cleanupPending: Bool)
}

public enum AgentDataChunk: Sendable, Equatable {
  case deltaText(String)        // 可合并
  case toolLog(String)          // 仅此项可在超字节预算时按高水位降采样并计入 droppedBytes
  case backpressureNotice(droppedBytes: Int)
}

public struct AgentSessionStreams: ~Copyable { // 或通过 sending 返回单消费者包装体
  public let handle: AgentSessionHandle
  public let control: AsyncThrowingStream<AgentControlEvent, any Error>
  public let data: AsyncThrowingStream<AgentDataChunk, any Error>
}
```
  - **控制通道**：独立小容量 FIFO 队列（容量 64 条，永不丢弃）；若连控制事件本身在消费者正常消费下仍积压超 64 条，判定对端协议洪水攻击，fail-closed 触发 `terminateSession`（遵循 `BF-007` 与 `REQ-017`：每步信号前复核 `ProcessIdentityStamp`）。
  - **数据通道 + 真背压**：总字节预算硬封顶 **`2 MiB`**（低水位 `512 KiB`）。当字节缓冲触顶时，专用串行 `DispatchQueue` **暂停调度下一次 `DispatchIO.read`**，让 macOS 内核 64 KiB pipe 缓冲区自然反压子进程；仅当消费者拉空至低水位以下才恢复 `DispatchIO.read`。
  - **取消与监督解耦（对齐 `REQ-009` / `BF-007`）**：`control.onTermination` / `data.onTermination` 仅调用 `detachConsumer(sessionID:)` 并触发 `cancelTurn`（回复未决审批为 `cancelled`），**绝不提前释放 `Process.terminationHandler` 进程监督记录**，直至操作系统确认子进程真实退出或显式转交 `.cleanupPending`。

---

### 交锋 B：`SameUserHookSocketServer` 与 Hook 安装器（vs GPT `BF-005/006` + GLM `SEC-002/019` + `SCOPE-004`）

- **多方独立证据汇聚（零争议证伪原方案）**：
  1. **文件覆盖与全机爆炸半径**（GLM `SEC-019` / `SCOPE-004`，`[实测基线]`）：本机 `~/.claude/settings.json`（59 KB）、`~/.codex/hooks.json`、`~/.cursor/hooks.json`、`~/.hermes/config.yaml`（21 KB）中 **4/5 已被 Orca 托管**；`command` hook 默认超时 **600 秒**；`Yams` Codable 往返破坏手写 YAML 注释。
  2. **信任边界崩溃**（GLM `SEC-002`，`[实测基线]`）：同 UID 下 `ps -E` 可直接读取环境变量，且 Claude Code 等宿主将父环境继承给所有工具子进程，因此 PLAN:405 用环境变量传递 nonce 既防不住 `ps`，也无法在“会话内被提示注入的代码”面前区分 `managedHook` 与 `unmanagedHook`。
  3. **系统调用级漏洞**（我方 `ARCH-002` + GPT `BF-004/005/006`）：`umask(0o177)` 破坏并发 `ClipboardDiskStorage` 的 `0700` 目录校验；Darwin 无 `bindat(dirFD)` 令路径型 `bind` 存在同 UID 目录替换窗；`SO_RCVTIMEO=2s` 可被 1B/1.9s 慢滴占用 **34.59 小时**。
- **明确架构裁决**：
  - **Radar v1（Phase 2）彻底砍掉自定义 Hook 共存安装器与 `SameUserHookSocketServer`**，改为 **Orca Level 0 只读桥接**（有界短命令读 `orca status --json` / `orca agent list --json`）+ **Tier 3 `DevPilotRunner` 存活检测**（严格标 `.processAliveOnly`）。
  - **Zero-Orca 用户的无伤替代路径（若未来有真实诉求再单立 ADR）**：
    - 绝不修改 `~/.claude/settings.json` 或 `~/.hermes/config.yaml`，仅支持**宿主原生独占 drop-in 目录**（如 Claude Code 本地插件 `hooks/hooks.json`）；
    - Hook 通道在安全合同 v2 中永久降级为**“不可信、仅 UI 弱提示”**：不参与 `BreakScheduler` 软延后、不提供窗口聚焦目标、不驱动任何审批状态机（彻底消灭 `SEC-002` 利用价值）；
    - shim 用纯 C 编写（无 Swift/Foundation 冷启开销，通过 `EXP-02` 实测 p99 `< 30 ms`、`O_NONBLOCK`、总截止 `30 ms`、零 stdout、恒 `exit 0`）；服务端用 `O_NONBLOCK` + `DispatchSource` + 1 秒端到端整帧单调截止 + 每实例随机短路径 + `flock` + `unlinkat(dirFD)`（永不调 `umask()`）。

---

### 交锋 C：`DiagnosticRedactor` ReDoS（`SEC-006`）、L1/L2 漏检（`SEC-005`）、自签证书 + Hardened Runtime（`SEC-001`）与删除 `isTaintedSession`（`SEC-011`）

1. **`DiagnosticRedactor.swift:57-61` 源码逐行复核（完全确认 `SEC-006` & `SEC-005`）**：
   - `[实测基线]` 复核 [DiagnosticRedactor.swift:59](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift#L59)：`(?:[a-z][a-z0-9_-]*)(?:api[_-]?key|...|key)` 既无词首锚点又无占有量词，与第 60–61 行 `([a-zA-Z][a-zA-Z0-9+.-]*://)` 一样存在 $\Theta(N^2)$ 灾难性回溯（反观 [ClipboardCapturePolicy.swift:44](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardCapturePolicy.swift#L44) 已显式使用 `(?<![a-z0-9+.-])[0-9+.-]*+[a-z][a-z0-9+.-]*+://` 防护）。且它当前直接运行在 `OperationJournal` actor 同步路径上，是**现网已有可触发的 DoS 缺陷**。我方承认 Round 1 `ARCH-012`（Low, 1 分）严重低估了其严重性，**同意升级为 Phase 0 P0 必解前置**。
   - **修复方案**：放弃把高风险回溯正则塞进 `NSRegularExpression`——URL 规则改用字面搜索 `"://"` + 向前限长 32B 校验 scheme；键名规则改用定位 `=`/`:` + 向前限长 128B 扫描标识符 + **按结构边界（引号/逗号/花括号/空白）截断值**（一并解决 `SEC-005` 单行 JSON `"sort_key"`/`"monkey"` 吞没整行上下文的问题）；全量正则预编译为 `static let`，并在 `RedactionTests` 固化 64 KiB 连续串 `< 50 ms` 硬门禁。
   - **对 `SEC-005` L1 扩充的工程边界修正**：完全同意用 ≥300 条合成样本语料与可度量漏收/误报门禁取代“100%”空口号，但反对在 L1 剪贴板入库阶段引入过于宽泛的裸 `key=value` 规则（否则复制 TypeScript/Go 源码里的 `password: string` 或 `token = ctx.Value(...)` 会大面积误杀）；L1 仅对高置信前缀/结构化凭据及**具备非占位字面值形态（长度 ≥ 8 且非类型/变量名）**的 `key=value` 触发拒收。

2. **核查 `build-app.sh` 与 `SEC-001`（本机自签证书 + `--options runtime` 是否破坏 `DevPilotRunner` 或 `swift test`）**：
   - `[实测基线]` 复核 [scripts/build-app.sh:31,35-37](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/scripts/build-app.sh#L31)：当前使用 `CODE_SIGNING_ALLOWED=NO` 构建后以 `codesign --force --sign - --timestamp=none` 分别对 `DevPilotRunner` 与 `MacDevPilot.app` 做 ad-hoc 签名。
   - **核查 1（是否破坏 `DevPilotRunner` 对端核验？）**：**不会。** `[实测基线]` 复核 [ManagedRunnerTransport.swift:64-74,226-236](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift#L64-L74) 与 [NativeProcessInspector.swift:117-162](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/NativeProcessInspector.swift#L117-L162)：两者仅调用同 UID BSD `libproc`（`proc_pidinfo`、`proc_pidpath`）与 UDS 凭证（`getpeereid`、`LOCAL_PEERPID`），**不调用 `task_for_pid()`，也不动态加载未签名第三方 dylib**。因此对 `DevPilotRunner` 与 `MacDevPilot.app` 同时开启 `--options runtime`（非 App Sandbox）既不破坏 Runner 通信，又能真正封堵 `DYLD_INSERT_LIBRARIES` 注入。
   - **核查 2（GLM 方案的两个工程坑必须修补，故标 `disputed`）**：
     1. **Debug 构建 + LLDB 夹具**：Release 构建用 `--options runtime` 无须额外 entitlement；但 Debug 构建若开启 `--options runtime` 却不附带 `com.apple.security.get-task-allow = true`，将直接破坏 Xcode 调试及 `.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/verification.md:17` 的 LLDB 窗口验收流程 `[统计推导/工程估算]`。
     2. **`swift test` 与 Data Protection Keychain 陷阱**：[verify.sh:20](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/scripts/verify.sh#L20) 的 `swift test` 运行在未签名的 `xctest` 进程内，绝不能触碰真实 Keychain（单测强制通过 `CredentialStoring` 协议注入内存 fake）；且本机自签证书**无法使用 `kSecUseDataProtectionKeychain: true`**（无 Apple Team ID / Provisioning Profile 必返 `errSecMissingEntitlement = -34018` `[统计推导/工程估算]`），`CredentialStore` 在开发自签阶段必须显式走传统登录钥匙串（`kSecUseDataProtectionKeychain: false`）并在 `EXP-01` 验证连续 2 次重编 0 弹窗。同时 `build-app.sh` 应通过环境变量 `DEVPILOT_SIGN_IDENTITY` 启用自签，缺省保持 ad-hoc 兼容零凭据 CI 构建。
     3. **事实纠偏**：GLM `SEC-001` exploit_step #6 称无 Hardened Runtime 可被同 UID `task_for_pid` 注入——在开启 SIP 的 macOS 上，无 `get-task-allow` 的普通 ad-hoc 进程默认已被内核拒绝非 root 同 UID `task_for_pid`；真正成立的是 `DYLD_INSERT_LIBRARIES` 环境变量注入与 Keychain `cdhash` ACL 失效。

3. **评估 `SEC-011`（删除 `isTaintedSession`，改为动作侧来源标签）**：
   - **完全确认并采纳**。当产品核心场景就是剪贴板报错进 `@bot` 时，会话级 `isTaintedSession` 几乎恒为 `true`（信息熵 $\approx 0$），只会诱发危险的“剪贴板白名单豁免”后门。
   - **统一补丁**：从 `ToolPermissionPolicy`（PLAN:361）彻底删除 `isTaintedSession`；改为 **“LLM 输出恒不可信 + 动作侧 `ActionOrigin` 溯源标签 + 确定性本地快照逐字段绑定 + `PortAuditEvent.origin` 审计”**，并在 LLM 来源提案卡中叠加生态进程保护名单（`Orca`/`Hermes`/`OpenClaw`/`limactl`/`ollama`，`SEC-014`）。

---

### 交锋 D：激进裁减（`SCOPE-001..022` / `1a/1b/1c`）vs 我方 `1A/1B` 与 `SCOPE-002`（`f1c771c`）源码复核

1. **`SCOPE-002` 仓库实证复核 `[实测基线]`**：
   - 核验 `git show --stat f1c771c`（2026-11-20 `fix(mac-devpilot): silence unchanged catalog publications`）确认已在 `HEAD` 历史内，改动 [ServiceCatalogModel.swift:369-380](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift#L369-L380) 与 [ServiceCatalogPreferences.swift:67-95](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogPreferences.swift#L67-L95) 实现无变化不重发。
   - 核验 [.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/verification.md:10-15,39-41](file:///Users/example/orca/workspaces/oh-my-tools/langouste/.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/verification.md#L10-L15)：修复前 PID 974 的 2.22s 周期 100.12% 尖峰已彻底消失；修复后 600s 实测未开菜单 `1.080%`、开后关菜单 `0.873%`；后续 [CPU-20261120/README.md:7,23](file:///Users/example/orca/workspaces/oh-my-tools/langouste/apps/mac-devpilot/docs/evidence/CPU-20261120/README.md#L7) 叠加 `ConfigRepository` 字节缓存后进一步压至 **`0.05%` CPU**。该 Trellis 任务维持 `in_progress` 仅因当时 AC7 受管服务 `lsof` IPv4-mapped IPv6 解析缺口（后续已在 `CPU-20261120` 补修），**而非 83% CPU 根因未知**。
   - **但我方坚决反驳 `SCOPE-002` 将“剪贴板原图懒加载”踢出 Phase 0**：`ClipboardHistoryRepository.swift:173-182` 全量常驻高达 `64 MiB PNG + 8 MiB 文本` 是当前代码库的真实静态上界 `[实测基线]`，不先在 Phase 0 改为磁盘模式按行懒加载原图 + `AVCaptureDevice.DiscoverySession` 单例化（`ARCH-004`/`ARCH-008`），Phase 1 资源门禁必然穿仓。

2. **范围裁减对照与最终收敛路线（保留用户“独立本地 Bot”价值，剥离一切重复造轮子）**：

| 裁减项 | 裁决 | 工程理由（兼顾安全攻击面与独立本地 Bot 目标） |
| :--- | :---: | :--- |
| **IM Bridge（`SCOPE-007/018`）** | **接受砍掉** | 消除唯一远程入站写面、30s/5m 授权冲突与 4 平台维护；改为只出不进通知。 |
| **Phase 2 Hook 安装器 & Hook UDS（`SCOPE-004`）** | **接受砍掉** | 4/5 文件归 Orca 管、600s 全机卡顿风险与 `ps -E` nonce 失效；Radar v1 走 Orca Level 0。 |
| **Phase 1 WP12 `stdio` MCP Server（`SCOPE-003`）** | **接受移出 Phase 1** | 无现存消费者且需额外跨进程只读 UDS 桥接（`ARCH-007`）与 Presence 泄密面（`SEC-016`）；Phase 1 仅保留进程内只读 Query DTO。 |
| **SOUL/USER/MEMORY + SQLite FTS5（`SCOPE-006`）** | **接受砍掉** | 契合 0.3–30s 瞬态 HUD 定位，且一次性消除 `ARCH-005`（SQLite DELETE/flock/STRICT/trigram 五重冲突）；改用内存最近 20 轮问答环（一键清空）。 |
| **ACP Client / 5-CLI Stream-JSON / Skills / MCP Client / Cron / V2 大主窗口（`SCOPE-005/008/010/012/013/020`）** | **接受砍掉 / 委派 Orca** | 避免维护第二个 Orca/Hermes，将新增子进程种类压回 **0 种**、入站接口压回 **0 个**。 |
| **Phase 0 剪贴板原图懒加载（`ARCH-004`）** | **坚决捍卫保留** | 保障开启剪贴板图片历史时仍满足 `≤ +15 MiB` `phys_footprint`/RSS 门禁的数学前提。 |
| **5 个零出网纯 Swift 微工具含 `/tool jwt`（反驳 `SCOPE-009` 过度削减）** | **捍卫保留 5 个** | L1 禁用熵阈值（`SEC-010`）+ 工具回写打 `transienttype`（`SEC-008`）已消除 UUID/Hash 冲突；显式直读系统剪贴板的本地 `/tool jwt`（零入库、~80 LOC）价值极高、风险为零。 |
| **`ConfirmationArbiter`（`ARCH-003` + `SEC-015`）** | **坚决捍卫保留（Phase 0）** | 即使仅做 Phase 1a `/svc` `/port` 路由，不替换 `CombineLatest4` 也会在点击停机时自毁关闭面板。 |

- **最终合并排期（采纳 `1a / 1b / 1c` 三步切分，`[统计推导/工程估算]`）**：
  - **Phase 0（2 周，安全与内存地基）**：可选自签证书 + Hardened Runtime（`EXP-01`）+ `DiagnosticRedactor` 线性时间修复与 ≥300 样本语料（`EXP-03/06`）+ 安全合同 v2 + `ConfirmationArbiter` + `GlobalHotKeyRegistry` + **剪贴板磁盘模式原图懒加载** + `DiscoverySession` 单例 + 双配置 `R-01..R-07` 基线。
  - **Phase 1a（2 周，确定性 15 秒闭环，零网络 / 零新进程）**：`QuickCommandPanel`（精确前缀+空格、owner 感知确认遮罩、保留 `Tab` 焦点遍历）+ `/svc` `/port` 路由 + **5 个纯 Swift 微工具（JSON / 时间戳 / Base64-URL / 显式直读 `/tool jwt` / UUID-SHA256）** + OD-3 `B+` 拦截提示条。
  - **Phase 1b（2 周，独立 Local Bot 文本诊断，唯一新增面：1 条受控出站 HTTP/SSE）**：单一 OpenAI 兼容 SSE 客户端（`URLSession.AsyncBytes` 真背压，无缝接本机 Ollama / MLX-LM / 兼容网关）+ 完整序列化请求 `EgressGate`（SHA-256 绑定、不可逆占位符、16 KiB 上限）+ 显式 `EndpointTrustClass` 数据类别路由 + 纯文本诊断结果与“在 `/port` `/svc` 中打开”跳转入口（**零执行权限**）。
  - **Phase 1c（1 周，按 1b 实测使用率门控决定是否交付）**：一卡一动作类型化提案卡（包装既有 `CatalogStopProposal` / `PortActionConfirmation`，生态保护名单、400ms 冷却、禁用回车、`PortAuditEvent.origin`）。
  - **Phase 2（2–3 周，极简协同壁垒）**：Orca Level 0 只读 Agent Attention Radar + 一键窗口聚焦 + `BreakScheduler` 单周期有界 3 分钟软延后 + WP8 Environment Doctor 结构化输入 + WP10 日志尾作为 `@bot` 脱敏上下文源。

---

### 交锋 E：`OD-1` .. `OD-5` 修订后收敛立场

| 编号 | Round 1 立场 | Round 2 最终收敛立场 | 变更原因与关键工程条款 |
| :---: | :--- | :--- | :--- |
| **OD-1** | 有条件 A | **A′（精确前缀+空格 + `ConfirmationArbiter` + 保留 `Tab` 无障碍）** | 三方共识；修正 GLM `SCOPE-014` 的 `Tab` 建议——切模式改用 `⌃Tab` / `⌘K` 或前缀+空格，不破坏 `ClipboardPanel.swift` 的 AppKit 焦点循环。 |
| **OD-2** | 回环本地优先 + 云端 Opt-in | **全面采纳 GLM 数据类别路由（`EndpointTrustClass`）** | **放弃我方 Round 1 的回环地址启发式**。GLM `SEC-018` 证实 Ollama `:cloud` 与本机代理网关均在 `127.0.0.1` 转发云端；改由用户在配置时显式声明 `onDevice` / `privateGateway` / `publicCloud`（纳入配置信任摘要），含剪贴板/日志上下文默认只走 `onDevice`（置空 `connectionProxyDictionary`、禁重定向、拒绝 `:cloud` 标签），无可用本地模型时不静默回退云端；`Info.plist` 用 `NSAllowsLocalNetworking` 且单测封禁 `NSAllowsArbitraryLoads`。 |
| **OD-3** | 有条件收窄版 A（60s 隔离区） | **让步采纳 GLM `B+`（零驻留拦截提示条）+ 补齐 3 条工程护栏** | **放弃 60s 隔离区**。GPT `REQ-001` 与 GLM `SEC-008/005` 证实 Swift CoW 无法验证物理抹除且叠加残缺脱敏器会洗白落盘。`B+` 保持 L1 100% 拒收入库，拦截时仅发布无密元数据 `{rejectedChangeCount, category}` 展示顶部提示条；用户点击时须满足三条补丁：(1) 校验 `pasteboard.changeCount == rejectedChangeCount`（已变更则静默收起）；(2) 脱敏输出必经 L1+L2 二次全量复检，仍有残留则拒写；(3) `[仅复制脱敏文本]` 带 `org.nspasteboard.transienttype` + 自写 marker，绝不落盘。同时保留显式 `/tool jwt` 直读剪贴板本地解码（`ARCH-012`/`REQ-019`）。 |
| **OD-4** | 强烈支持 A | **收敛为 `A−`（Orca Level 0 雷达前置，V2 大主窗口移出路线图）** | 与 GLM `SCOPE-017` 一致：Radar v1 零自建 Hook；`BreakScheduler` 仅做单周期 ≤ 180s 有界软延后；V2 多页主窗口（WP6/7/11）不再承诺。 |
| **OD-5** | Phase 2 锁死 B，Phase 3 再议 A | **收敛为 `B−`（IM 只出不进，彻底移除入站写确认卡）** | 采纳 GLM `SCOPE-007/018` + `SEC-013` + GPT `REQ-016`：零入站 IM 凭据、零远程写面，通知外发直接交由既有 Hermes / OpenClaw。 |
