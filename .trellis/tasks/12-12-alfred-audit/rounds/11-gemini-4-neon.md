# Round 4 独立复核（Gemini 4 Neon）

**裁决：APPROVE（规划可执行）**；用户范围扩充待 `lvyong` 批准（`PENDING`），未来实机/签发门禁保持 `BLOCKED/NOT_RUN`。

缩略：`FSP` = `.trellis/tasks/12-12-alfred-file-search`，`WFG` = `.trellis/tasks/12-12-alfred-workflows-openai-gateway`，`W0` = `WFG/research/local-bot-plan-summary.md`。

## 09 五项 High 当前证据（5/5 已闭环）

1. **入口**：已删 `⌃Space` 误述与 P0 每工作流热键；面板沿用 `ClipboardPreferences`（默认 `nil`，`isValid` 拒冲突，合 `ClipboardHotKey.swift:29-30`），明确 `GlobalHotKeyRegistry` 迁移 `ClipboardHotKey`/`SmartBreakDetectors` 两套 Carbon handler 及失败回滚（`W0:13`，合 `SmartBreakDetectors.swift:345`）；统一精确前缀+空格与 `⌃Tab`/`⌘K`/Mode Chip 逃生（`W0:15`、`WFG/design.md:7,27`）；W0 独占面板/滚动侧栏/`ConfirmationArbiter`（`W0:13`、`FSP/design.md:57`、`FSP/implement.md:25`）。
2. **ATS/信任/预算**：已废除机械三态，恢复 `onDevice`/`privateGateway`/`publicCloud` 与 Strict 本地模型/无转发证据校验，网关禁全部 HTTP 含 `localhost`/`::1`/`127.0.0.1`（`Info.plist:25-35` 仅限既有探针），`GatewayURLPolicy` 独立验证仅参考语法检查（`WFG/design.md:12,39`、`WFG/implement.md:33`）；`GatewayLimits.maxRequestBytes = 16_384` 与仅 `GET /v1/models` 瞬时 5xx 重试一次（POST 零重试）四处一致（`W0:24`、`WFG/prd.md:14`、`WFG/design.md:14,43`、`WFG/implement.md:11,32`）。
3. **路径预览**：已删旧符号链接解析文案，统一 `openat + O_NOFOLLOW`、`fstatat`、目录 dev/inode 去重、普通文件 `nlink == 1`（否则跳过计入 `incomplete`，动作报 `unsafeLink`）及不可移除硬排除（`FSP/design.md:18,21,27,41`）；P0 零正文读取，P1 `FilePreviewReading` 独立重建链并持有 fd，失败报 `previewUnavailable` 丢缓冲禁 URL 回退；负面矩阵改名 `FS-SEC-01..12` 避开资源 `R-01..07`（`FSP/design.md:4,10-11,29,60`、`FSP/implement.md:16,22,26-27`）。
4. **性能**：合并为单一夹具（种子 42、深 8、扇出 256、目录外 100k 叶互斥构成）、索引上限归单一 actor（100k 条或 64 MiB）、冷建 ≤15s / 首批 ≤300ms / 增量 ≤100ms（N=30）及 100ms 心跳不连丢两次（`FSP/design.md:34,36,38`）；双架构与 `swift-format` 缺环境均规范记 `NOT_RUN`，证据字段与四份 `jsonl` 审计回路已闭合（`FSP/implement.md:16,27,29`、`WFG/implement.md:36`、`FSP/WFG` `implement.jsonl`/`check.jsonl`）。
5. **DTO**：`W0:19-24` 冻结 `FileSearchQueryDTO`/`FileSearchResultDTO`（含 `rootID`/`generation`/`FileIdentitySnapshot`/`localOnly`）与只读 `FileSearchReading`；文件来源及衍生值全网关（含 `onDevice`）拒发且无提案豁免；累计确认面与攻击面预算表已合并（`W0:5-11`）。

## 规划可执行性 vs 门禁区分与实现期反例（非阻塞）

- **门禁区分**：两任务规划内部及与源码事实自洽，可基于合成目录与假凭据启动 Core/协议开发；真实目录读取及新增 `/find `、`/wf ` 命令启用前须记录 `lvyong` 书面范围批准（`W0:3,15`）；`EXP-01`、`CR-L2-006/007`、Keychain 实机、外部云端、VoiceOver、macOS 14/Intel 硬件及 Track B S3 保持 `BLOCKED`（`FSP/implement.md:16,27`、`WFG/implement.md:25,28,34`）。
- **反例 1（DNS/TLS 实现约束）**：`WFG/design.md:12,39` 使用 `URLSession ephemeral` 又要求连接前复核并拒绝私网/链路本地/元数据地址；`URLSession` 无 pre-connect 解析 IP 钩子，W1 须以底层连接校验或不可验证即 fail-closed 落地，并在 `WFG/implement.md:10,28` 补齐 TLS 身份失败与跨地址密钥复用负例。
- **反例 2（性能夹具边界）**：`FSP/design.md:34,36,38` 夹具含 92k 普通文件 + 8k 跳过项，须约束生成目录数 ≤8000 避免误触 100k 截断，并明示含跳过项终态为 `incomplete` 时仍可执行热查。
- **反例 3（文案收紧）**：`WFG/implement.md:25`“混合来源零远端请求”对文件来源应严格按 `W0:24` 与 `WFG/implement.md:33` 断言“含 `onDevice` 全部零请求”；`FSP/implement.md:11` 挂载设置侧栏须通过 W0 子视图注入，严守 `:25` 不改 `SettingsWindowController`。
