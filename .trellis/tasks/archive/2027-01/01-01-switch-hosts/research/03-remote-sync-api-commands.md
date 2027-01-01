# SwitchHosts v5 领域 3 调研：远程 Hosts 同步、本地 HTTP API、Alfred 集成与更新链路

> **调研范围**：SwitchHosts v5.0.4（Apache-2.0，只读基线） vs MacDevPilot（`apps/mac-devpilot`，只读基线，保留 Pack B dirty worktree）。  
> **方法**：Clean-room 架构、安全边界与产品交互分析；不复制或逐句改写基准源码。  
> **事实标注**：`[实测基线]` 为从仓库源码直接确认的行为/常量/行号；`[推导估算]` 为工程量、风险概率与演进设计估算。

---

## 1. Executive Summary（Top-5 关键洞察）

1. **远程 Hosts 拉取应复用 MacDevPilot 既有 `URLSessionPetMarketFetcher` 安全骨架，而非照搬 SwitchHosts 的宽松 `reqwest` 客户端**：SwitchHosts 允许 `http://`、`https://` 和 `file://`（`refresh.rs:569-581`），无重定向校验、无 SSRF/内网 IP 防护、无 ETag/Last-Modified 条件请求、无 Hosts 语法验证（`hosts_text.rs:74-79` 仅拦截 `\0`），响应上限高达 `32 MiB`（`http.rs:21`）。MacDevPilot 已有 ephemeral `URLSession`、逐跳重定向拦截（最多 2 跳）、流式字节上限、系统代理兼容与直连公网 IP 校验（`PetMarketController.swift:32-265`、`PetMarketCatalog.swift:90-265`）。`[实测基线]`
2. **SwitchHosts 的「每订阅自定义 CA + 脱敏错误分类 + 每节点防乱序锁 + 并发变更冲突检测」值得干净重写吸收**：其 `http/error.rs:1-92` 严禁将含凭据/重定向 URL/证书主题的原始错误链展示给用户，并按 macOS `OSStatus` 数字后缀映射 TLS 错误；`refresh.rs:144-166,299-354` 用每节点互斥锁与快照比对防止慢请求覆盖新内容。`[实测基线]`
3. **坚决 Reject SwitchHosts 式明文本地 TCP HTTP API（`127.0.0.1:50761` / `0.0.0.0:50761`）**：该服务无认证、无 CSRF/Origin 校验、无 Host header 校验、无 CORS、无速率限制，且 `GET /api/toggle?id=` 直接触发系统 `/etc/hosts` 写入（`http_api.rs:6-17,158-206`、`server.rs:12-28`），叠加 `http_api_only_local=false` 绑定 `0.0.0.0` 时暴露于全网段，并存在典型 **DNS rebinding + 跨站 GET CSRF** 风险。MacDevPilot 应以 **原生 `/hosts` QuickCommand + 既有 `0700/0600` Unix Domain Socket MCP（`getpeereid` 鉴权）** 全面替代。`[实测基线]`
4. **Alfred 工作流应内化到既有 `QuickCommandPanel` 的 `/hosts` 命令，零额外守护端口**：MacDevPilot 已有 `/hosts` 只读命令（`AlfredCommandCoordinator.swift:1476-1481,1760-1776`），基于 `NetworkProxySnapshot` 安全读取 `/etc/hosts`（`O_NOFOLLOW` + `256 KiB` 上限）。SwitchHosts 的 `alfred/info.plist` 依赖未编码 `{query}` 拼接 shell `curl`（line 47）和 JXA 字符串插值（line 112），在原生命令面板中可彻底消除注入面与 HTTP API 依赖。`[实测基线]`
5. **定时刷新必须 Opt-in 且禁用时零后台 CPU，更新链路保持与 Hosts 模块解耦**：SwitchHosts 的 `start_background_scanner` 无条件启动每 60 秒唤醒一次的轮询任务（`refresh.rs:41,475-525`），即便没有任何远程订阅也会空转唤醒；且 `auto_check_update` 默认开启（`default_configs.ts:44`）。MacDevPilot 应做到默认纯手动刷新；仅当用户显式为某订阅开启定时刷新时才注册单个 `nextDue` 唤醒计时器，零活跃定时任务时零 CPU。`[实测基线]`/`[推导估算]`

---

## 2. 结构化对比表

| 能力项 | SwitchHosts v5 基线（`file:line`） | MacDevPilot 现状（`file:line`） | 分类 | 工作量 | 结论与理由 |
|---|---|---|---|---|---|
| 远程 URL 协议策略 | 支持 `http://`、`https://`、`file://`，无默认 HTTPS-only（`src-tauri/src/refresh.rs:569-581,843-848`） | `PetMarketURLPolicy` 强制 HTTPS-only、禁 userinfo、禁 IP 字面量与本地后缀（`PetMarketCatalog.swift:98-145`）；`URLCleanerEngine` 校验 `http/https` 且禁 `@` 与控制字符（`URLCleanerEngine.swift:155-225`） | `Wave 1 MVP` | `S` | 默认 **HTTPS-only 公网**；`Wave 2` 提供逐订阅显式勾选「允许企业内网 HTTP/私有 IP」；永久拒绝远程订阅 `file://` 自动读取路径遍历。 |
| SSRF 与重定向防护 | 使用 `reqwest::Client::builder()` 默认策略（无自定义 redirect hook、无直连 IP 校验）（`src-tauri/src/http.rs:45-68`） | `MarketSessionDelegate` 逐跳校验（最多 2 跳），`verifyPeerMetrics` 在非代理直连时 fail-closed 校验公网 IP（`PetMarketController.swift:131-265`、`PetMarketCatalog.swift:183-265`） | `Wave 1 MVP` | `M` | 抽出通用安全下载器原语供 Hosts 订阅与 PetMarket 共用；逐跳校验 scheme/host/IP，拒绝 HTTPS→HTTP 降级。 |
| 字节与超时上限 | 30s 超时；远程 hosts 上限 `32 MiB`（`src-tauri/src/http.rs:20-21,123-148`），先查 `Content-Length` 再流式计数 | PetMarket 默认 25s 超时、资源 45s、JSON `64 KiB` / 目录 `6 MiB`（`PetMarketController.swift:41,66-67`、`PetMarketCatalog.swift:92-95`）；`NetworkProxySnapshot.maximumHostsBytes = 256 KiB`（line 222） | `Wave 1 MVP` | `S` | 远程 hosts 建议默认上限 **`1 MiB`**（`[推导估算]`，足够覆盖 ~2–3 万条 hosts 记录，远低于 32 MiB），超时 15–20s；本地应用前再走统一字节上限。 |
| 错误信息脱敏与 TLS 诊断 | 严禁暴露原始错误链（防凭据/URL/证书名泄露）；按 macOS `OSStatus` 数字后缀映射过期/主机名不匹配/未受信任/吊销（`src-tauri/src/http/error.rs:1-92`） | `PetMarketController` 将错误收敛为强类型枚举 `PetMarketFetchError`（`PetMarketController.swift:9-17`），不透出原始错误字符串 | `Wave 1 MVP` | `S` | 吸收 SwitchHosts 的 macOS TLS 诊断枚举，给出可操作中文提示，绝不回显带 token/query 的 URL。 |
| 内容校验与编码边界 | `response_text_with_limit` 用 `String::from_utf8_lossy`（`http.rs:123-129`）；`validate_system_text` 仅拒 `\0`（`hosts_text.rs:74-79`），无 HTML 错误页/语法校验 | `NetworkProxySnapshot.readHostsFile` 用 `O_NOFOLLOW|O_NONBLOCK|O_CLOEXEC` + `S_IFREG` + 有界解析（`NetworkProxySnapshot.swift:618-678`） | `Wave 1 MVP` | `M` | **应用前必校验**：拒绝 HTML/XML/二进制/NUL/非法 UTF-8/异常行占比过高的响应，避免把 200 登录页或网关错误页写入 `/etc/hosts`。 |
| 每订阅私有 CA 与跳过 TLS | 支持每订阅 `custom_ca_pem`（限 `64 KiB`、禁私钥、全 DER 校验）与显式布尔 `ignore_certificate_errors`（`http.rs:70-121`、`refresh.rs:664-682`、`tls_tests.rs:1-182`） | 无自定义 CA / 跳过校验机制 | `Wave 2 Advanced` | `M` | 企业内网常需私有 CA；仅限逐订阅显式导入公开 CA（不污染系统钥匙串）；默认**不提供**或强警告二次确认跳过 TLS 校验。 |
| `ETag` / `Last-Modified` 条件缓存 | **未实现**（全仓无 `If-None-Match` / `If-Modified-Since` / `304` 处理） | `PetMarketDiskCache` 本地缓存但不发送条件请求（`PetMarketController.swift:361-376`） | `Wave 1 MVP` | `S` | 支持持久化 `ETag`、`Last-Modified`、响应 SHA-256；`304 Not Modified` 仅刷新 `lastCheckedAt`，零写入零提权。 |
| 并发锁、快照防覆盖与 Stale Fallback | 每节点 `REFRESH_LOCKS` + `strong_count` 清理（`refresh.rs:144-166`）；commit 前比对 target/内容防覆盖（`refresh.rs:299-354`）；失败保留旧缓存内容 | 无远程 hosts 状态机 | `Wave 1 MVP` | `M` | 必选语义：拉取在锁外执行，提交时校验 `configVersion`；失败仅更新 `lastAttemptAt` 与错误摘要，保留上次成功缓存并提示 stale。 |
| 定时刷新调度 | 后台任务启动后无条件每 60s 轮询全树（`refresh.rs:41,475-525`），`refresh_remote_hosts_on_startup: false`（`default_configs.ts:36`） | 无后台远程轮询 | `Wave 2 Advanced` | `S` | 默认纯手动（Wave 1）；Wave 2 支持逐订阅 Opt-in 间隔（最小 15 分钟 `[推导估算]`），无启用项时不创建任何 Timer/Task（零空闲 CPU）。 |
| `file://` 远程源 | 允许 `file://` 且注释明示保留 `symlink/..` 路径遍历（`refresh.rs:605-641`） | `NetworkProxySnapshot` 明确拒绝符号链接 `O_NOFOLLOW`（`NetworkProxySnapshot.swift:619-625`） | `Reject` | — | **拒绝 `file://` URL**（易被导入的订阅包诱导读取任意本机文件）；若需引用本机文件，改用显式 NSOpenPanel + Security-Scoped Bookmark。 |
| 本地 TCP HTTP API | 默认关闭 `http_api_on: false`、端口 `50761`、`only_local: true`（`default_configs.ts:39-41`、`constants.ts:12`）；`GET` 暴露 `/api/list`、`/api/toggle`、`/api/refresh`，无认证/CSRF/Host 校验（`http_api.rs:6-235`） | 无本地 TCP API；MCP 采用 `0700/0600` Unix Domain Socket + `getpeereid` 鉴权（`ClipboardMCPServer.swift:107-110,630-670`） | `Reject` | — | **坚决 Reject**。存在 DNS rebinding、GET CSRF、0.0.0.0 暴露与全量内容泄露风险；由原生 `/hosts` 与可选只读 MCP 替代。 |
| 本地 HTTP API 监听器热切换 | 换端口先 bind 新 socket 再停旧服务，持久化失败自动回滚（`http_api/server.rs:150-207`） | 不适用（不引入 TCP 监听） | `Reject` | — | 仅在放弃 TCP HTTP API 后无需复用。 |
| Alfred Workflow 集成 | `alfred/info.plist`：关键词 `swh`，调 `127.0.0.1:50761`，`curl` 未编码 `{query}`（line 47），JXA `includes("{query}")` 字符串插值（line 112） | 已有 `QuickCommandPanel` 的 `/hosts` 只读命令，展示 `/etc/hosts` 自定义条目与重复域名，支持 `↩` 复制行（`AlfredCommandCoordinator.swift:1476-1481,1760-1776`） | `Wave 1 MVP`（列表/搜索/复制）+ `Wave 2`（切换/刷新） | `S`–`M` | 直接增强既有 `/hosts`：Wave 1 搜索/预览/状态徽章/一键复制，Wave 2 接入受控切换与手动刷新（显式确认），零 HTTP 端口、零 shell 拼接。 |
| MCP 只读集成 | 无 | `ClipboardMCPServer`（默认关闭，`ClipboardController.swift:500-532`）+ `ClipboardMCPEngine` 只读工具注解与 secret 扫描（`ClipboardMCPEngine.swift:755-775`） | `Wave 2 Advanced` | `M` | 若未来暴露 Hosts 给本地 AI 工具，复用既有 `dp-mcp-<uid>` UDS + `getpeereid` 鉴权，仅先暴露 `hosts_list_profiles` / `hosts_get_active` 只读工具，禁止静默写入 `/etc/hosts`。 |
| 应用自动更新链路 | Tauri `updater` 插件，GitHub Releases `latest.json` + minisign 公钥，每 12h 检查（`tauri.conf.json:66-71`、`commands.rs:1991-2158`、`update.ts:1-20`），`auto_check_update: true`（`default_configs.ts:44`） | 未见原生自更新器（`apps/mac-devpilot` 无 Sparkle/AppUpdate 引用 `[实测基线]`） | `Reject`（本模块作用域外） | — | Hosts 功能不得耦合应用自更新器；若 MacDevPilot 未来引入 Sparkle 应独立立项并保持默认可关、EdDSA 验签与代理一致。 |
| 域名 DoH 批量源 | `refresh.rs:198-213,544-567` 将域名列表通过 DoH 解析生成 hosts 并缓存旧 IP | 无 | `Reject`（非核心）或延后独立评估 | `L` | 与「远程 Hosts 文件同步」属不同安全/隐私面（主动向第三方 DoH 泄露内部域名查询），不纳入 Wave 1/2。 |

---

## 3. 深度分析

### 3.1 远程 Hosts URL 拉取与安全模型

#### (a) 默认 HTTPS-only vs 显式 Opt-in 企业内网 HTTP / 私有 IP
- `[实测基线]` SwitchHosts 在 `refresh.rs:574-578` 同时放行 `http://` 与 `https://`，不区分公网与私网地址，也不校验跳转目标。企业用户在内网 GitLab/Nginx 托管明文 HTTP 或私有 IP（`10.0.0.0/8`、`172.16.0.0/12`、`192.168.0.0/16`、`.internal`、单标签主机名）的 hosts 订阅是真实场景，但默认放开会引入中间人篡改（直接劫持本地 DNS）与 SSRF 风险（恶意导入配置探测 `169.254.169.254` 云元数据或 `127.0.0.1` 本机服务）。
- `[推导估算]` 推荐采用 **两档显式信任模型（per-subscription，不可全局降级）**：
  1. **默认档（Public HTTPS，Wave 1 MVP）**：严格复用 `PetMarketURLPolicy.validateURL` 与 `verifyPeerMetrics` 语义——仅 `https://`、禁止 `user:pass@` userinfo、禁止控制字符、禁止 IP 字面量与 `.localhost`/`.local`/`.internal`/`.home.arpa`/单标签域名；非代理直连时通过 `URLSessionTaskMetrics` 校验对端 IP 为公网 IP（拒绝 loopback、RFC1918、CGNAT、link-local、ULA、IPv4-mapped/NAT64）。
  2. **显式 Opt-in 档（Enterprise Intranet，Wave 2 Advanced）**：用户新建/编辑单条订阅时必须**主动勾选**「允许内网地址」或「允许明文 HTTP」（默认关闭，导入备份包时强制重置为 `false` 需人工复核，参考 SwitchHosts `refresh.rs:664-682` 对非布尔值的 fail-closed 解析思路）。即便开启内网 HTTP/私网 IP，仍**永久禁止**：
     - `169.254.0.0/16`（link-local / 云元数据）、`0.0.0.0/8`、multicast 及未指定地址；
     - `127.0.0.0/8` / `::1`（除非用户二次确认「本地测试环回」）；
     - 跨来源 `file://` 自动读取与重定向降级（`https://` → `http://` 一律拦截）。

#### (b) 重定向、字节、超时与代理边界
- `[实测基线]` SwitchHosts 使用 `30s` 超时与 `32 MiB` 上限（`http.rs:20-21`），依赖 `reqwest` 默认重定向（最多 10 跳且无目标 IP/协议复检）。MacDevPilot `URLSessionPetMarketFetcher` 已实现 `ephemeral` 会话（无 cookie/credential/URLCache）、保留 macOS 系统代理（兼容开发者本机代理如 `127.0.0.1:7890`）、`maxRedirects = 2`、逐跳策略复检、流式 `AsyncBytes` 字节熔断（`PetMarketController.swift:54-126,177-205`）。
- `[推导估算]` 远程 hosts 拉取配置建议：
  - **超时**：连接/请求 `15s`、资源总计 `30s`（避免慢滴响应占住任务）。
  - **重定向**：最多 `3` 跳；每跳重新跑同一订阅的 URL 策略；从 `https` 跳往 `http` 强制拒绝；默认不跨主域（或在 UI 提示重定向目标主机）。
  - **字节上限**：单订阅响应体硬上限 `1 MiB`（`[推导估算]`：平均每条 `40 B` 约支持 `25,000` 条记录）；超过即中断流，先查 `Content-Length` 再做实时字节计数。
  - **代理行为**：延续 `URLSessionConfiguration.ephemeral` 继承系统代理的策略；注意在代理模式下 `isProxyConnection == true` 时无法验证真实远端 IP（与 `PetMarketController.swift:145-153` 一致），应在 UI 文档中说明代理场景依赖代理自身策略。

#### (c) `ETag` / `Last-Modified` 条件缓存与 Stale Fallback
- `[实测基线]` SwitchHosts 全仓未发送 `If-None-Match` / `If-Modified-Since`，每次刷新都全量下载并用 `old_content != new_content_lf` 判重（`refresh.rs:331-333`）。
- `[推导估算]` MacDevPilot 应为每条订阅保存元数据：`etag`、`lastModified`、`contentSHA256`、`lastSuccessAt`、`lastAttemptAt`、`lastErrorCode`、`cachedContent`（与主配置分离原子写）：
  - 发送请求时按需携带 `If-None-Match` / `If-Modified-Since`；
  - 收到 `304 Not Modified` 时不改写内容、不触发 `/etc/hosts` 提权，仅更新 `lastSuccessAt` 并清理旧错误状态；
  - 收到 `200 OK` 但 SHA-256 未变时同样跳过系统写入；
  - 任何失败（断网、超时、TLS 错误、HTTP 非 2xx、超限、校验失败）**绝不清空旧缓存**，仅更新 `lastAttemptAt` 与脱敏错误摘要，在列表项旁展示「更新失败 · 使用上次缓存（X 分钟前）」徽章与重试按钮。

#### (d) 调度策略与零空闲 CPU
- `[实测基线]` SwitchHosts 在 `lib.rs:477` 启动后台 `start_background_scanner`，每 `60s` 无条件唤醒并读一次 manifest（`refresh.rs:41,475-525`），即便用户零订阅或全部设为手动。
- `[推导估算]` MacDevPilot 遵循零空闲开销约束：
  - **Wave 1**：仅提供手动刷新按钮（「刷新当前」「全部刷新」）与 `/hosts` 内手动触发，**零后台定时器**。
  - **Wave 2**：允许逐订阅开启 Opt-in 自动刷新（可选预设：`1h` / `6h` / `24h`，最小值 `15m`），且仅当「至少有一条订阅启用自动刷新」时才排程**单个**基于最早 `nextDue` 的可取消 `Task`/Timer（带指数退避与系统唤醒防抖）；所有订阅关闭自动刷新时立即取消定时器，空闲 CPU 为 0。

#### (e) 应用前内容校验（Content Validation Before Apply）
- `[实测基线]` SwitchHosts 的 `hosts_text.rs:74-79` 只检查是否含 `\0`，`http.rs:128` 甚至用 `String::from_utf8_lossy` 吞掉非法 UTF-8。如果公司 SSO 过期返回 `200 OK` 的 HTML 登录页或 CDN 返回 JSON 错误体，该脏数据可能被直接落盘。
- `[推导估算]` 在写入订阅缓存与触发聚合应用前，必须通过纯函数 `HostsContentValidator` 校验：
  1. 严格 UTF-8 解码（拒绝替换字符与 NUL 字节）；拒绝非文本 `Content-Type`（如 `image/*`、`application/octet-stream`；若为 `text/html` 或 `application/json` 且首部匹配 `<!DOCTYPE`/`<html`/`{` 直接拒收）；
  2. 逐行词法校验：允许空行、注释行（`#` 开头）、以及 `<valid IPv4/IPv6> <hostname>+ [# comment]`；
  3. 拒绝非法控制字符（除 `\n`/`\r`/`\t`）、拒绝过长单行（如 `> 4 KiB`）；
  4. 设定熔断阈值：若非空非注释行中非法行占比 `> 0%`（严格模式）或至少返回详细行号警告并阻止自动应用，等待用户在 diff 预览中确认。

---

### 3.2 SwitchHosts 本地 HTTP API 评估：Reject vs Default-OFF vs 原生替代

#### 风险清单（基于 `[实测基线]`）
1. **无认证与全量数据读取**：`http_api.rs:138-151` 的 `GET /api/list` 直接返回扁平化 hosts 树及节点内容（可能包含内网 IP、内部服务拓扑、测试环境域名）。
2. **GET 请求产生特权副作用（CSRF）**：`GET /api/toggle?id=<id>` 直接切换条目并触发 `/etc/hosts` 写入（`http_api.rs:158-206`）；`GET /api/refresh?id=<id>` 触发外网请求与写入（`http_api.rs:208-235`）。任意恶意网页只需 `<img src="http://127.0.0.1:50761/api/toggle?id=...">` 即可盲打触发切换。
3. **DNS Rebinding 风险**：`http_api.rs:115-123` 的 axum `Router` 不校验 `Host` / `Origin` header，也不限制 `Sec-Fetch-Site`。攻击者将 `attacker.example` 的短 TTL DNS 记录重绑定到 `127.0.0.1`，即可绕过浏览器同源策略跨域读取 `/api/list` 的全部 JSON 并解析出所有 `id` 再调 `/api/toggle` 与 `/api/refresh`。
4. **LAN 暴露面**：当用户关闭 `http_api_only_local`（`default_configs.ts:40`），`server.rs:19-28` 直接绑定 `0.0.0.0:50761` 明文 HTTP，局域网内任何设备都可读取与操作。
5. **恒返回 HTTP 200 与弱语义**：所有错误都返回 `200 OK`（`http_api.rs:13-17`），对自动化脚本极易误判成功。
6. **热切换复杂度高**：`http_api/server.rs` 花了近 400 行处理端口抢占、keep-alive socket 释放与保存失败回滚，仅为了维护一个高危明文 TCP 监听。

#### 方案对比与决策
| 方案 | 安全性 | 开发/维护成本 | 生态兼容性 | 结论 |
|---|---|---|---|---|
| A. 照搬 SwitchHosts TCP HTTP API（默认关闭） | **低**（一旦用户打开，即暴露 DNS rebinding + GET CSRF + 盲读） | 高（热切换、端口冲突、CSRF/Host/Token 加固） | 仅兼容旧 Alfred 脚本 | **Reject** |
| B. 加固版 localhost HTTP API（Bearer Token + POST + Host 校验） | 中（仍占用 TCP 端口，需管理 Token 分发与轮换） | 高 | 需改造所有客户端 | **不推荐**（收益不如方案 C） |
| C. **原生 `/hosts` QuickCommand + 可选只读 UDS MCP** | **高**（零 TCP 端口、`0700/0600`、`getpeereid` 同 UID + PID 校验、默认关闭） | **低**（直接复用 MacDevPilot 既有基础设施） | 原生体验 + 主流 AI Agent（Claude Code/Cursor/Codex） | **采纳** |

`[实测基线]` MacDevPilot 的 `ClipboardMCPServer` 已经沉淀了完备的本地 IPC 安全基建：`0700` 目录 + `0600` socket、inode/device 防 TOCTOU 删除、`getpeereid` 校验同 UID、`LOCAL_PEERPID` 校验、`maxConcurrentClients = 8`、`maxLineBytes = 1 MiB`、`10s` 写超时以及默认关闭的生命周期开关（`ClipboardMCPServer.swift:13-22,107-110,630-670`、`ClipboardController.swift:500-532`）。Hosts 模块只需在 `Wave 2` 评估向既有 MCP Server 增加只读工具（`hosts_list_profiles` / `hosts_get_active`），绝不开新的 TCP 监听端口。

---

### 3.3 Alfred 工作流对等性：映射到 `QuickCommandPanel` 的 `/hosts`

#### SwitchHosts Alfred 基线剖析（`[实测基线]`）
- 关键词 `swh` 触发 JXA Script Filter，调用 `http://127.0.0.1:${port}/api/list`（`alfred/info.plist:84-106`）；
- 用 `result.data.filter((item)=>item.title.includes("{query}"))` 做过滤（line 112，大小写敏感且存在 `{query}` 引号注入风险）；
- 列表展示 `title`、`on.png/off.png` 状态图标、`subtitle` 为 `content` 第一行（lines 86-92）；
- 回车调用 bash action `curl "http://127.0.0.1:${port}"'/api/toggle?id={query}'`（line 47，未 URL-encode 且依赖 `escaping=102`）。

#### MacDevPilot `/hosts` 演进设计（零端口、零 Shell）
MacDevPilot `AlfredCommandCoordinator.swift:1476-1481,1760-1776` **已经内置 `/hosts` 命令**（目前为只读 `/etc/hosts` 摘要 + 前 10 条记录复制）。推荐无缝扩展而非另造入口：

| 交互 | Wave 1 MVP（只读 + 本地管理） | Wave 2 Advanced（受控切换 + 远程刷新） |
|---|---|---|
| `/hosts` | 展示当前 `/etc/hosts` 统计、重复域名告警、前 N 条记录（延续现有行为） + 受管 Profile 列表（状态徽章、来源类型：本地/远程、缓存新鲜度） | 增加远程订阅上次更新状态与 `stale`/失败警告图标 |
| `/hosts <关键字>` | 内存内大小写不敏感模糊匹配（标题、域名、IP、备注），无字符串插值、无 URL 拼接 | 支持子命令提示如 `/hosts refresh` |
| `↩`（默认动作） | 对单条解析记录：复制 `<ip> <hostname>`；对 Profile：展开详情/复制内容 | 对 Profile：切换启用状态（走受控应用管线，遇提权弹窗由系统显式授权） |
| `⌘↩` / 副动作 | 打开 Hosts 设置/编辑视图 | 手动触发该远程订阅刷新（显示拉取进度/304 未变更/失败保留旧缓存） |
| 安全边界 | 只读、+0 TCC、+0 网络、+0 后台轮询；复用 `NetworkProxySnapshot` `O_NOFOLLOW` + 字节上限 | 切换前执行冲突与语法校验；无 HTTP 端口、无 `curl` 子进程 |

---

### 3.4 更新链路备注（Update Flows）

- `[实测基线]` SwitchHosts 使用 `tauri-plugin-updater` 从 GitHub Releases 的 `latest.json` 检查更新并验证 minisign 公钥（`tauri.conf.json:66-71`），每 12 小时自动检查一次（`commands.rs:1991-2027`），`auto_check_update` 默认 `true`（`default_configs.ts:44`），复用应用代理配置（`commands.rs:2135-2158`）。
- `[实测基线]` MacDevPilot 当前未内置应用自更新器。
- **建议**：将应用更新与 Hosts 同步完全解耦（不纳入本任务 Wave 1/2）。若后续 MacDevPilot 独立引入 Sparkle/自更新能力，必须满足：EdDSA 签名校验、HTTPS-only、复用系统代理、默认可关闭、不在恢复/错误弹窗期间弹窗打断（借鉴 `commands.rs:2006-2013` 的 `data_dir_recovery` 守卫）。

---

## 4. Clean-Room 实施建议摘要

1. **Wave 1 MVP（低风险高价值）**：
   - 将 `URLSessionPetMarketFetcher` 的安全拉取原语（ephemeral 会话、逐跳重定向复检、流式字节上限、系统代理兼容、非代理公网 IP 校验）下沉为 App 层共享 helper；
   - 实现 `HostsRemoteFetcher`（HTTPS-only 默认、`1 MiB` 上限、`15s/30s` 超时、`ETag`/`Last-Modified` 304 跳过、脱敏错误枚举含 macOS `OSStatus` TLS 提示）+ `HostsContentValidator`（严格 UTF-8、拒 HTML/JSON/二进制/NUL）+ 每订阅快照防覆盖与 stale cache fallback；
   - 保持纯手动刷新（零后台 Timer）；
   - 扩展既有 `QuickCommandPanel` `/hosts <query>` 搜索与结果展示。
2. **Wave 2 Advanced（按需 Opt-in）**：
   - 逐订阅显式 Opt-in「企业内网 HTTP / 私有 IP」（仍永久封禁 link-local/元数据/file:// 与 HTTPS→HTTP 降级）及逐订阅私有 CA PEM 导入（限 `64 KiB`、禁私钥）；
   - 逐订阅 Opt-in 定时刷新（单个 `nextDue` 计时器，全关即零空闲 CPU）；
   - 评估在既有 `ClipboardMCPServer` 上增量暴露只读 `hosts_*` MCP 工具（默认关闭，沿用 `0700/0600` UDS + `getpeereid`）。
3. **明确 Reject**：
   - 本地明文 TCP HTTP API（`50761` 及类似端口）；
   - 远程订阅的 `file://` 自动读取与路径遍历；
   - 独立于 `QuickCommandPanel` 的外置 Alfred/shell `curl` 工作流；
   - 无条件 60s 后台空转扫描器；
   - 强耦合到 Hosts 模块的第三方 DoH 批量域名源与应用自更新器。
