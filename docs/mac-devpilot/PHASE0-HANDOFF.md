# MacDevPilot Desktop Assistant Phase 0 交接文档

- **交接日期**: 2026-12-12
- **主规划依据**: [DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md](./DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md)（v2.0 §4–§6）、[adversarial-audit-ledger.md](./desktop-assistant-audit/adversarial-audit-ledger.md)
- **Trellis 任务**: [prd.md](../../.trellis/tasks/12-10-desktop-assistant-phase0/prd.md) / [task.json](../../.trellis/tasks/12-10-desktop-assistant-phase0/task.json)（状态：`completed`）
- **集成分支**: `bingooyong/plan-desktop-assistant-local` → 已合并入本地 `main`（未自动 `push` 到 `origin`）

---

## 1. Phase 0 交付总览

Phase 0 聚焦 Track A 前置安全合同与零新增信任面底座加固，包含 V2 裁剪签署与 4 条并行实施通道（L1–L4）：

| 项目 / 通道 | 核心改动与契约 | 关键文件 | 代表提交 |
| --- | --- | --- | --- |
| **规划签署与范围收敛** | 落盘 `Q-01..Q-12` 全部采纳推荐方案；标记 V2 `WP6`/`WP7`/`WP11` 裁剪、`WP10` 降格为 `@bot` 只读源、`WP12` 延后至 Track B | `DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md`、`.trellis/tasks/11-14-v2-wp*/prd.md`、`.trellis/tasks/12-10-desktop-assistant-phase0/*` | `8adffb2`, `84b497c` |
| **L1 诊断脱敏线性化 (`EXP-06`)** | 预编译 2 条头部正则，用严格单遍 `[UInt8]` 扫描重写键值与 URL（userinfo/query）脱敏；修复 R1 发现的 UTF-8 乱码、复合键漏脱敏、CRLF 截断和 `.`/`+`/反向域名二次方退化 | `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift`, `Tests/DevPilotCoreTests/DiagnosticRedactorPerformanceTests.swift`, `RedactionTests.swift` | `fb8687a`, `834af2f`, `60e1352` |
| **L2 剪贴板密钥守卫 (`EXP-03`)** | 新增 `ClipboardSecretScanner`（30 条预编译、占有量词 + 字节前缀预过滤正则，仅返回规则 ID 不暴露匹配明文）及 348 条合成语料；移除 `password` 等占位符豁免与宽泛 `example-` 豁免，限定配置型元信息键名仅豁免显式配置值 | `ClipboardSecretScanner.swift`, `ClipboardCapturePolicy.swift`, `ClipboardSecretCorpus.swift`, `ClipboardSecretScannerTests.swift` | `e584651`, `7739f8a`, `1654b80`, `939653d`, `f7c44ee` |
| **L3 PNG 剥离与 OTP QR 拦截 (`BF-001`)** | 新增 `ClipboardImageSanitizer` 严格逐块遍历 PNG（上限 1024 块、校验 IHDR/IEND 与边界、丢弃 `tEXt`/`iTXt`/`zTXt`/`eXIf`/`tIME` 及未知辅助块）；快路径与重编码路径均先剥离，离线 `CIDetector` 拦截 `otpauth://` 与 `otpauth-migration://` 二维码 | `ClipboardImageSanitizer.swift`, `Apps/MacDevPilot/ClipboardPasteboard.swift`, `ClipboardImageSanitizerTests.swift`, `Tests/NativeClipboardHarness/NativeClipboardHarness.swift` | `acda28e`, `bce7eda`, `09de945`, `fe7ee4e` |
| **L4 签名矩阵 (`BF-R2-005` / `Q-10`)** | `build-app.sh` 与 `package-release.py` 支持 `--signing-profile adhoc|self-signed|developer-id`（默认保持 `adhoc` 不变）；验证 `TeamIdentifier` 去空白与大小写规范、fail-fast 退出码 64 与 `release-provenance.json` 记录 | `apps/mac-devpilot/scripts/build-app.sh`, `package-release.py`, `test_package_release_signing.py`, `.trellis/spec/mac-devpilot/native/release.md` | `002a7e5`, `c3b53b6`, `1fc525f`, `da8521b`, `376e5a1` |

---

## 2. 跨家族交叉审查汇总（0 Open High）

审查记录归档于 [01-gpt-critic-l2-l4.md](./desktop-assistant-audit/phase0-review/01-gpt-critic-l2-l4.md) 与 [02-gemini-critic-l1.md](./desktop-assistant-audit/phase0-review/02-gemini-critic-l1.md)。

| 通道 | 作者 → 审查方 | 轮次 | 最终结论 | 关键闭环与残余项 |
| --- | --- | :---: | --- | --- |
| **L1** | Codex GPT → Gemini | R1 REVISE → R2 **APPROVE** | **APPROVE**（0 High / 0 Med） | 27/28 对照样例与旧版 `ddd3e63` 逐字节一致（双 `@` authority 改为更严格的完整 userinfo 脱敏）；10 组 64 KiB 对抗输入均 `< 35 ms`（`dot-run` `9.79 ms`、`reverse-dns` `6.48 ms`） |
| **L2** | GLM → Codex GPT | R1 REVISE → R2 **REVISE (0H / 2M)** | **0 High / 2 Med** | R1 `CR-L2-001..003` 与协调方探测 `CR-L2-004..005` 已全部修复；348 样本召回 `1.0000`、误报 `0.0000`、64 KiB 最慢 `19.33 ms`。残余 2 条 Med（可留后续收口）：`CR-L2-006`（`token_mode=supersecretpass` 仍命中短词配置值豁免）、`CR-L2-007`（OpenAI/Anthropic 规则仍要求含数字，全字母 key 未单独命中） |
| **L3** | MiniMax → Codex GPT | R1 **APPROVE** | **APPROVE**（0 High / 0 Med） | 边界校验、chunk 白名单、双路径剥离、离线 QR 拦截及 `NativeClipboardHarness` 同步更新均通过 |
| **L4** | DeepSeek → Codex GPT | R1 REVISE → R2 **APPROVE** | **APPROVE**（0 High / 0 Med） | `CR-L4-001`（`TeamIdentifier` 空白与 `not set` 大小写校验）已修复并纳入 39 项单元测试 |

---

## 3. 合并前实测验证结果

所有测试均在合并后最新代码上实测通过：

- **DevPilotCore 全量单测**（`swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel`）：**592 tests / 54 suites 全部通过**（`exit 0`）。
- **发布签名脚本单测**（`python3 -m unittest apps/mac-devpilot/scripts/test_package_release_signing.py`）：**39 tests OK**（`exit 0`）。
- **剪贴板 Sampler 原生夹具**（`python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py`）：**53 项断言全部 PASS**（覆盖文本/图片采集、off-main 归一化、Sanitizer 剥离后字节比对、自写 marker 忽略）。
- **原生 App Debug 通用构建**（`bash apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local`）：**Exit 0**，`DevPilotRunner` 与 `MacDevPilot.app` ad-hoc 签名及 `codesign --verify --deep --strict` 通过（未替换 `/Applications/MacDevPilot.app`）。

### 未运行 / 延后项（必须如实保留状态）
- **`EXP-01`（Keychain ACL 弹窗实测）**：仍为 **`NOT_RUN`**，需在交互式 macOS GUI 会话中使用本地自签证书连续重编 2 次实测验证，不可口头推算弹窗次数。
- **独立 `swift-format lint --strict`**：本机当前环境未安装 `swift-format`，未在本轮单独运行格式化检查。
- **已安装 `/Applications/MacDevPilot.app`**：本次 Phase 0 仅合并源码与通过构建/单测验证，尚未执行本地 Release 打包与 `/Applications` 热替换安装。

---

## 4. 安全与环境提醒

- **环境变量凭据轮换提醒**：Codex GPT 在 L2/L4 Round 2 复核期间汇报，其运行 `xctest` 诊断输出时，工具转录日志中暴露了当前宿主机 Shell 环境中的一个含凭据环境变量（仓库源代码与提交历史均不含该值）。请检查当前开发机 Shell 环境变量并按已暴露处理（轮换对应密钥/Token）。
- **契约沉淀位置**：后续编码前须先阅读以下已更新规范，避免破坏 Phase 0 安全门禁：
  - [.trellis/spec/mac-devpilot/native/clipboard.md](../../.trellis/spec/mac-devpilot/native/clipboard.md)
  - [.trellis/spec/mac-devpilot/native/processes.md](../../.trellis/spec/mac-devpilot/native/processes.md)
  - [.trellis/spec/mac-devpilot/native/release.md](../../.trellis/spec/mac-devpilot/native/release.md)

---

## 5. 下一阶段（Phase 1a）接手步骤

1. **可选收口（若要零 Med 进 Phase 1a）**：处理 `CR-L2-006`（收紧 `isMetadataName` 的枚举字段值白名单）与 `CR-L2-007`（对齐 `openAIKey`/`anthropicKey` 与注释，补充全字母正例）。
2. **补齐 GUI 实测 (`EXP-01`)**：在带 GUI 会话配置 `DEVPILOT_SIGN_IDENTITY` 自签证书，按 `--signing-profile self-signed` 连续编译两次并观察 Keychain 访问行为，需要时更新 `/Applications/MacDevPilot.app`。
3. **启动 Phase 1a**：按 [DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md §3 & §5](./DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md) 创建 Phase 1a 任务，推进 `QuickCommandPanel` 统一命令面板、`/svc` & `/port` 直控、4 个零出网微工具（含瞬态 `/tool jwt`）与 `OD-3 B+′` 内存单槽闭环。
