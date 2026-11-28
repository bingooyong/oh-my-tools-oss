# MCP 服务端认证机制建设方案

> 版本：v1.0 | 日期：2026-11-23
> 适用对象：打算对外提供 MCP 服务的**服务端开发方 / 平台架构师**
> 目标：让你的服务以最小成本、可验证、可跨平台的方式，对 WorkBuddy 及通用 Agent 提供安全认证。
>
> 结论先行：
> 1. **首选路线 A**——自建 OAuth 2.1 授权服务 + DCR 动态注册（WorkBuddy 术语 `server-side` / `mcp_oauth`），一次建设、全平台复用。
> 2. 已有企业 IdP（Keycloak / 企微 / 钉钉 / 自研 SSO）且不想实现 DCR → **路线 B 预注册**（`oauth2_code`）。
> 3. 内测或私有部署求快 → **路线 C API Key**（`token` 模式），但必须自己补轮换、限流、审计。
> 4. **认证只解决"你是谁"，不解决"你能干什么"**。工具级授权（scope → tool / 数据范围）必须由你在 MCP Server 内自行实现，这是本方案的核心落脚点。

---

## 一、结论先行：三条路线怎么选

| 路线 | WorkBuddy `auth_mode` | 客户端注册方式 | 服务端必须实现 | 凭证归属 | 适用 | 推荐 |
|---|---|---|---|---|---|---|
| **A 动态注册 OAuth** | `server-side`，`auth_type: mcp_oauth` | WorkBuddy 云端通过 DCR（RFC 7591）动态注册 | 5 个标准端点 + 401 挑战 | WorkBuddy 云端托管，端侧不持有 | 对外开放、规模化接入 | ⭐⭐⭐ 首选 |
| **B 预注册 OAuth** | `server-side`，`auth_type: oauth2_code` | 你先建 OAuth 应用，把 client 信息交 WorkBuddy 预注册 | 授权端点 + Token 端点（可复用 IdP） | WorkBuddy 云端托管 | 已有企业 IdP、不想做 DCR | ⭐⭐ |
| **C 用户自填凭证** | `token` | 无 | 密钥签发 / 轮换 / 吊销接口 | **用户本机** `~/.workbuddy` | 内测、私有部署、无 OAuth 能力的服务 | ⭐ 过渡 |

**决策树**：

```
你的服务是否已有标准 OAuth 2.1 / OIDC 授权能力？
├─ 否，且愿意按标准建设（推荐）→ 路线 A：实现 5 个端点 + DCR
├─ 是，且授权服务器支持 DCR（RFC 7591）→ 路线 A（把元数据指向已有 IdP）
├─ 是，但不支持 DCR / 不便开放动态注册 → 路线 B：预注册 client 信息
└─ 完全没有 OAuth，只想先跑通 → 路线 C：token 模式（约定 1-2 周内切换 A/B）
```

**三条线的通用底座**：无论选哪条，MCP Server 都要做同一件事——**在每个工具调用入口校验 Bearer Token，并把 token 里的身份/权限映射成工具级授权**。路线只影响"token 从哪来"，不影响"服务端怎么验、怎么授权"。

---

## 二、认证架构与角色边界

### 2.1 三个角色

```
┌──────────────────────────────────────────────────────────────┐
│  Client（Agent 宿主）                                         │
│  WorkBuddy 云端 / Claude / Cursor / 自建 Agent               │
│  职责：发起授权、托管 token、在 MCP 请求中注入 Bearer Token   │
└───────────────┬───────────────────────────┬──────────────────┘
                │ ① OAuth 2.1 授权（浏览器） │ ③ MCP 调用（HTTPS）
                │    授权码 + PKCE S256      │    Authorization: Bearer <token>
                ▼                           ▼
┌───────────────────────────────┐   ┌────────────────────────────────────┐
│  Authorization Server（AS）   │   │  Resource Server（RS）= 你的 MCP    │
│  你自建 / 企业 IdP            │   │  Server                            │
│  职责：认证用户、签发 token、  │   │  职责：校验 token → scope 映射 →   │
│  动态注册客户端、令牌刷新/吊销 │   │  工具级授权 → 数据范围过滤 → 审计  │
└───────────────────────────────┘   └────────────────────────────────────┘
                                                 │
                                                 ▼
                                      ┌────────────────────────┐
                                      │ 业务系统 / 数据库      │
                                      │ 数据库凭证永不出网     │
                                      └────────────────────────┘
```

**关键边界（设计时不许越界）**：

| 边界 | 规则 |
|---|---|
| AS 与 RS 可以同域名，但**逻辑必须分离** | 授权端点处理密码/验证码，MCP 端点只认 token；绝不能在 MCP 工具里接受用户名密码 |
| **Client 不持有第三方 token**（路线 A/B） | token 由 WorkBuddy 云端托管；WorkBuddy 端侧不落盘；路线 C 是唯一例外（凭证在本机） |
| **数据库凭证永不出网** | MCP 暴露的是工具，不是 SQL；数据访问一律经服务端 DAO + 行级过滤 |
| 资源元数据自描述 | RS 通过 `/.well-known/oauth-protected-resource` 告诉 Client "我的授权服务器是谁" |

### 2.2 完整调用时序（路线 A）

```
1. Client → RS:  任意 MCP 请求（未带 token）
2. RS   → Client: 401 + WWW-Authenticate: Bearer resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource"
3. Client → RS:  GET /.well-known/oauth-protected-resource → 得到 authorization_servers
4. Client → AS:  GET /.well-known/oauth-authorization-server → 得到 register/authorize/token 端点
5. Client → AS:  POST /oauth/register（DCR）→ 得到 client_id（PKCE 公开客户端可无 secret）
6. Client → 浏览器: GET /oauth/authorize?response_type=code&code_challenge=<S256>&state=...&redirect_uri=...
7. 用户在浏览器完成登录授权 → AS 回调 redirect_uri?code=...&state=...
8. Client → AS: POST /oauth/token（code + code_verifier）→ access_token + refresh_token
9. Client → RS: MCP initialize / tools/call，Header: Authorization: Bearer <access_token>
10. RS 校验 token（签名/iss/aud/exp/scope）→ 工具级授权 → 执行 → 返回
11. token 过期 → Client 用 refresh_token 静默换票（用户无感）
```

> WorkBuddy 侧的表述：云端依次完成"元数据发现 → 动态客户端注册 → 打开浏览器授权 → 换取并托管 Token"。服务端只需按标准实现上述端点，不需要为 WorkBuddy 写任何专用逻辑。

---

## 三、路线 A：自建 OAuth 授权服务 + DCR（推荐方案）

### 3.1 必须实现的五个端点

全部**强制 HTTPS**。端点清单与 WorkBuddy 官方文档完全一致：

| # | 端点 | 方法 | 规范 | 作用 |
|---|---|---|---|---|
| 1 | `/.well-known/oauth-protected-resource` | GET | RFC 9728 | 返回资源 URL 与授权服务器地址 |
| 2 | `/.well-known/oauth-authorization-server` | GET | RFC 8414 | 返回授权服务器端点元数据 |
| 3 | `/oauth/register` | POST | RFC 7591 | 动态客户端注册（DCR） |
| 4 | `/oauth/authorize` | GET | RFC 6749 + RFC 7636 | 授权端点，必须支持 **PKCE S256** |
| 5 | `/oauth/token` | POST | RFC 6749 / 6749bis | 授权码换票 + 刷新令牌 |

另加一条**贯穿所有 MCP 端点**的行为：未认证请求返回 `401`，且 `WWW-Authenticate` 头带 `resource_metadata`。

### 3.2 端点 1：受保护资源元数据（RFC 9728）

```http
GET /.well-known/oauth-protected-resource HTTP/1.1
Host: mcp.example.com
Accept: application/json
```

```json
{
  "resource": "https://mcp.example.com/mcp",
  "authorization_servers": ["https://auth.example.com"],
  "scopes_supported": ["crm.read", "crm.write", "crm.approve"],
  "bearer_methods_supported": ["header"],
  "resource_documentation": "https://docs.example.com/mcp"
}
```

实现要点：
- `resource` 必须与 `connector-meta.json` 中 `server_auth.data.mcp_oauth.server_url` 一致（一般就是 MCP Server 对外 URL）。
- `authorization_servers` 是 AS 的 issuer 根地址，不带路径；Client 会据此拼 `/.well-known/oauth-authorization-server`。
- `scopes_supported` 决定 Client 能申请哪些 scope，**建议按工具域命名**（见第七节）。

### 3.3 端点 2：授权服务器元数据（RFC 8414）

```http
GET /.well-known/oauth-authorization-server HTTP/1.1
Host: auth.example.com
```

```json
{
  "issuer": "https://auth.example.com",
  "authorization_endpoint": "https://auth.example.com/oauth/authorize",
  "token_endpoint": "https://auth.example.com/oauth/token",
  "registration_endpoint": "https://auth.example.com/oauth/register",
  "scopes_supported": ["crm.read", "crm.write", "openid", "offline_access"],
  "response_types_supported": ["code"],
  "grant_types_supported": ["authorization_code", "refresh_token"],
  "code_challenge_methods_supported": ["S256"],
  "token_endpoint_auth_methods_supported": ["none", "client_secret_basic", "client_secret_post"],
  "id_token_signing_alg_values_supported": ["RS256"],
  "revocation_endpoint": "https://auth.example.com/oauth/revoke"
}
```

实现要点：
- **`code_challenge_methods_supported` 只写 `S256`**，不要暴露 `plain`——WorkBuddy 强制 PKCE S256，暴露 plain 只会扩大攻击面。
- 若走路线 A 的公开客户端（DCR 无 secret），`token_endpoint_auth_methods_supported` 必须包含 `none`。
- `issuer` 必须与 token 里的 `iss` claim 逐字节一致。

### 3.4 端点 3：动态客户端注册（RFC 7591）

请求（WorkBuddy 云端发出）：

```http
POST /oauth/register HTTP/1.1
Host: auth.example.com
Content-Type: application/json

{
  "client_name": "WorkBuddy Connector",
  "redirect_uris": [
    "https://workbuddy.cn/oauth/callback/<generated-id>",
    "https://a.b.workbuddy.cn/oauth/callback/<generated-id>"
  ],
  "grant_types": ["authorization_code", "refresh_token"],
  "response_types": ["code"],
  "scope": "crm.read crm.write",
  "token_endpoint_auth_method": "none"
}
```

响应（`201 Created`）：

```json
{
  "client_id": "wb_7f3a9c21d8e4",
  "client_secret": null,
  "client_name": "WorkBuddy Connector",
  "redirect_uris": ["https://workbuddy.cn/oauth/callback/<generated-id>"],
  "grant_types": ["authorization_code", "refresh_token"],
  "response_types": ["code"],
  "scope": "crm.read crm.write",
  "token_endpoint_auth_method": "none",
  "client_id_issued_at": 1763880000
}
```

**服务端校验清单（缺一不可）**：

| 校验项 | 做法 | 失败后果 |
|---|---|---|
| `client_name` 加白 | 只允许 `WorkBuddy Connector` / `CodeBuddy`（WorkBuddy 生态）；其他 Agent 平台按各自名称维护白名单 | 未加白直接注册失败（这是最常见的联调故障） |
| `redirect_uri` 域名白名单 | 逐条解析 host，做**多级通配**匹配（见下表） | 开放重定向 → 授权码被劫持 |
| `redirect_uri` 精确匹配 | 注册时存全量 URI，授权/换票时**逐字节比对**（不要用前缀匹配） | 授权码注入 |
| scope 收敛 | 申请 scope 必须 ⊆ 服务端 `scopes_supported` | 越权令牌 |
| 注册频率限制 | 按来源 IP / client_name 限流（如 10 次/分钟） | 恶意批量注册耗尽存储 |

**WorkBuddy 必须加白的域名清单**（`*` 需支持**多级子域名**匹配，例如 `*.workbuddy.cn` 要同时匹配 `a.workbuddy.cn` 和 `a.b.workbuddy.cn`）：

```
*.workbuddy.cn
*.codebuddy.cn
*.workbuddy.ai
copilot.tencent.com
staging-codebuddy.tencent.com
```

回调地址由 WorkBuddy 系统按 Connector 的 `source` 自动生成，无需你填写，只需保证其域名命中上述白名单。若你的授权服务不支持通配符域名，需与 WorkBuddy 团队对接处理。

### 3.5 端点 4：授权端点（PKCE S256）

```http
GET /oauth/authorize?response_type=code
    &client_id=wb_7f3a9c21d8e4
    &redirect_uri=https%3A%2F%2Fworkbuddy.cn%2Foauth%2Fcallback%2Fxxx
    &scope=crm.read%20crm.write
    &state=<random>
    &code_challenge=<base64url(SHA256(verifier))>
    &code_challenge_method=S256 HTTP/1.1
```

服务端必须做：

1. 校验 `client_id` 存在且状态正常；
2. 校验 `redirect_uri` 与该 client 注册值**完全一致**；
3. 校验 `code_challenge` 存在且 `code_challenge_method == "S256"`，否则拒绝（不允许降级到 plain 或无 PKCE）；
4. 校验 `scope` ⊆ 该 client 注册范围；
5. 展示登录页 / 复用企业 SSO 会话，完成用户身份认证；
6. 生成一次性授权码 `code`，绑定：`client_id` + `redirect_uri` + `code_challenge` + `scope` + `user_id` + `tenant_id` + 过期时间（建议 60 秒）+ 单次使用标记；
7. 302 回 `redirect_uri?code=...&state=<原样回传>`。

> **安全要点**：`state` 由 Client 生成并原样回传，服务端不校验其内容但要原样带回；Client 侧用它防 CSRF。授权码必须单次消费，重放即作废整个码并告警。

### 3.6 端点 5：Token 端点（换票 + 刷新）

授权码换票：

```http
POST /oauth/token HTTP/1.1
Content-Type: application/x-www-form-urlencoded

grant_type=authorization_code
&code=<one-time-code>
&redirect_uri=https%3A%2F%2Fworkbuddy.cn%2Foauth%2Fcallback%2Fxxx
&client_id=wb_7f3a9c21d8e4
&code_verifier=<random-verifier>
```

服务端校验：`code` 未用且未过期 → `client_id` 匹配 → `redirect_uri` 与授权时一致 → `code_verifier` 经 S256 哈希后等于 `code_challenge`。任一失败返回 `400 invalid_grant`。

响应：

```json
{
  "access_token": "eyJhbGciOiJSUzI1NiIs...",
  "token_type": "Bearer",
  "expires_in": 7200,
  "refresh_token": "rt_9c2f...",
  "scope": "crm.read crm.write"
}
```

刷新：

```http
POST /oauth/token HTTP/1.1
Content-Type: application/x-www-form-urlencoded

grant_type=refresh_token
&refresh_token=rt_9c2f...
&client_id=wb_7f3a9c21d8e4
```

要点：
- refresh token 建议**一次性轮换**（用旧换新，旧 token 立即失效），泄露时可快速收敛。
- 刷新时重新判定用户是否仍在职、是否被停用、scope 是否仍有效；不再满足则拒绝并吊销。
- 返回新 token 时 `scope` 不得扩大。

### 3.7 401 挑战（元数据发现入口）

所有 MCP 端点在未认证/token 失效时：

```http
HTTP/1.1 401 Unauthorized
WWW-Authenticate: Bearer resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource", error="invalid_token"
Content-Type: application/json

{"error": "unauthorized", "message": "Bearer token required"}
```

`resource_metadata` 值必须是可被 Client 直接 GET 的完整 URL——这是 DCR 流程的起点，写错会导致授权流程根本启动不了。

### 3.8 WorkBuddy 侧配套配置（你需要交付给对接方的文件）

**connector-meta.json**：

```json
{
  "name": "您的服务",
  "source": "your-service",
  "type": "mcp",
  "auth_mode": "server-side",
  "examples_zh": ["示例指令"],
  "minWorkbuddyVersion": "4.24.0",
  "server_auth": {
    "auth_type": "mcp_oauth",
    "data": {
      "mcp_oauth": {
        "server_url": "https://mcp.example.com/mcp",
        "scopes": "crm.read crm.write"
      }
    }
  }
}
```

- `server_auth` **只填服务商需要填的字段**；`scope` / `owner_id` / `status` / `capabilities` / `version` 由 WorkBuddy 侧维护，**不要填**。
- `client_id` / `client_secret` / `redirect_uri` 由系统动态注册后回写，**不要填**。
- 授权服务器地址由资源元数据发现得到，无需单独填写。
- `source` 只允许小写字母、数字、`-`、`_`；展示名称与描述用顶层 `name` / `description*`，不要写进 `server_auth.data`。

**mcp.json**：

```json
{
  "mcpServers": {
    "your-service": {
      "type": "streamableHttp",
      "url": "https://mcp.example.com/mcp",
      "timeout": 30000
    }
  }
}
```

> 版本要求：`server_auth` 字段需 WorkBuddy **v4.24.0+**；同一服务若同时提供 OAuth 版和 Token 版，必须用两个不同 `source`（如 `tapd` 与 `tapd-token`），因为它们是用户视角下的两个独立连接器。

---

## 四、路线 B：预注册 OAuth（对接已有 IdP）

### 4.1 什么时候选它

- 企业已有 Keycloak / Auth0 / 企微 / 钉钉 / 自研 SSO，不想再实现一套 DCR；
- 授权服务器不支持 RFC 7591 动态注册，或出于合规不允许开放注册；
- 需要提供 `client_secret`（机密客户端）换取更强的客户端身份认证。

与路线 A 的唯一区别：**客户端不是动态注册的**——你先创建 OAuth 应用，把 client 信息交给 WorkBuddy 云端预注册。

### 4.2 你需要提供的信息

| 项 | 说明 |
|---|---|
| `client_id` | OAuth 应用的 Client ID |
| `client_secret` | Client Secret（WorkBuddy 服务端加密存储、查询时脱敏） |
| `auth_url` | 授权端点 |
| `token_url` | Token 交换端点 |
| `scopes` | 申请的权限范围，空格分隔 |
| 回调地址域名 | 仍需命中上一节的 WorkBuddy 白名单（由系统按 `source` 生成，不开放填写） |

**加白要求与路线 A 完全相同**：`client_name`（`WorkBuddy Connector` / `CodeBuddy`）+ 五个域名条目（多级通配）。

### 4.3 完整配置示例

```json
{
  "auth_mode": "server-side",
  "server_auth": {
    "auth_type": "oauth2_code",
    "data": {
      "oauth2": {
        "client_id": "your_client_id",
        "client_secret": "your_client_secret",
        "auth_url": "https://auth.example.com/oidc/authorize",
        "token_url": "https://auth.example.com/oidc/token",
        "scopes": "openid offline_access crm.read"
      },
      "provider_config": {
        "auth_type": "oauth2_code",
        "authorize_url": "https://auth.example.com/oidc/authorize",
        "token_endpoint": "https://auth.example.com/oidc/token",
        "scopes": ["openid", "offline_access", "crm.read"],
        "pkce_enabled": true,
        "token_auth_method": "body",
        "token_content_type": "application/x-www-form-urlencoded",
        "token_response_map": { "access_token": "mcp_token" },
        "refresh_enabled": true,
        "refresh_endpoint": "https://auth.example.com/oidc/token",
        "refresh_auth_method": "body"
      }
    }
  }
}
```

### 4.4 provider_config 全字段速查

| 字段 | 必填 | 说明 |
|---|---|---|
| `auth_type` | 是 | 固定 `"oauth2_code"` |
| `authorize_url` | 是 | 授权端点，与 `oauth2.auth_url` 保持一致 |
| `token_endpoint` | 是 | Token 端点，与 `oauth2.token_url` 保持一致 |
| `scopes` | 否 | 权限范围数组；**有值时优先于 `oauth2.scopes`** |
| `pkce_enabled` | 否 | PKCE 开关，默认 `false`。服务端支持就开 `true` |
| `token_auth_method` | 否 | 换票时 client 信息传递方式：`body`（默认）/ `basic_auth` |
| `token_content_type` | 否 | 换票请求体编码：`application/x-www-form-urlencoded`（默认）/ `application/json` |
| `token_response_map` | 否 | Token 响应字段映射：标准字段名 → 实际字段名，如 `{"access_token":"mcp_token"}` |
| `refresh_enabled` | 否 | 是否启用刷新，默认 `true` |
| `refresh_endpoint` | 否 | 刷新端点，默认跟随 `oauth2.token_url` |
| `refresh_auth_method` | 否 | 刷新请求 client 信息传递方式：`body`（默认）/ `basic_auth` |
| `authorize_extra_params` | 否 | 附加到授权请求的 query 参数（字符串键值对）；固定参数如 `response_type` 优先，不会被覆盖 |
| `token_extra_params` | 否 | 附加到换票请求的参数；固定字段如 `grant_type` 优先 |
| `refresh_extra_params` | 否 | 附加到刷新请求的参数 |

> `token_response_map` 是非标 IdP 的救命字段——有些授权服务返回 `access_token` 之外的字段名，映射后无需改造服务端。

---

## 五、路线 C：API Key / Token（内测过渡）

### 5.1 工作方式

你提供一份 `token-schema.json` 描述表单，WorkBuddy 生成表单让用户填写；凭证**保存在用户本机** `~/.workbuddy`，连接 MCP 时按 `${VAR}` 占位符注入。全程不打开浏览器，无需实现任何 OAuth 端点。

- 输入项不限于 Token：API Base URL、工作区 ID 都可以是表单项（私有部署场景靠这个让用户填自己的服务地址）。
- `"token"` 只是叫法，实际叫 API Key / Access Token / Secret 都可以。
- 与传输类型无关：`stdio` / `sse` / `streamableHttp` 都支持，只是注入位置不同。
- 自 WorkBuddy **v4.23.0** 起支持，`minWorkbuddyVersion` 至少写 `4.23.0`。

### 5.2 你需要的两个文件

**token-schema.json**：

```json
{
  "title": "服务对接配置",
  "description": "连接您的账号以调用服务。凭证仅存储在本机 ~/.workbuddy 目录下。",
  "docUrl": "https://example.com/docs/api-token",
  "docLabel": "如何获取 Access Token？",
  "fields": [
    {
      "key": "API_KEY",
      "label": "Access Token",
      "type": "password",
      "required": true,
      "placeholder": "在个人中心 → 开放平台 → API 中生成"
    },
    {
      "key": "API_BASE_URL",
      "label": "API 基础地址",
      "type": "text",
      "required": true,
      "defaultValue": "https://api.example.com"
    }
  ]
}
```

**mcp.json**（HTTP 模式必须显式写 headers/url）：

```json
{
  "mcpServers": {
    "my-api": {
      "type": "streamableHttp",
      "url": "${API_BASE_URL}/mcp",
      "headers": { "Authorization": "Bearer ${API_KEY}" },
      "timeout": 30000
    }
  }
}
```

`${VAR}` 的 `VAR` 必须与 `fields[].key` **区分大小写一致**；stdio 模式下用户填的值自动平铺进子进程环境变量（`env`）。

**connector-meta.json** 声明：

```json
{ "type": "mcp", "auth_mode": "token", "minWorkbuddyVersion": "4.23.0" }
```

### 5.3 服务端必须自己补的安全措施

路线 C 没有 OAuth 的令牌生命周期管理，这些全部是你的责任：

| 措施 | 最低要求 |
|---|---|
| 密钥签发 | 绑定用户/租户，禁止共享通用 key；生成时展示一次，之后只存哈希 |
| 权限绑定 | 每个 key 带 scope 白名单，服务端按 scope 过滤工具（见第七节） |
| 轮换与吊销 | 提供自助轮换入口；泄露可即时吊销；支持过期时间 |
| 限流 | 按 key 维度 QPS/日调用量限额，异常峰值告警 |
| 审计 | 记录 key_id（不记明文）、工具名、参数摘要、IP、时间、结果 |
| 传输 | 强制 HTTPS；内网 HTTP 仅限可信网络 |
| 退出机制 | 文档写明 1-2 周内迁往路线 A/B 的计划，避免长期键成为永久后门 |

---

## 六、Token 设计与服务端校验（核心实现）

### 6.1 推荐采用 JWT（自包含令牌）

MCP Server 可本地验签，无需每次回调 AS，适合高并发。

**claims 设计**：

| claim | 含义 | 示例 | 说明 |
|---|---|---|---|
| `iss` | 签发者 | `https://auth.example.com` | 必须与元数据 `issuer` **逐字节一致** |
| `sub` | 用户唯一标识 | `usr_8f21` | 权限判定的主体 |
| `aud` | 受众 | `https://mcp.example.com/mcp` | 防止 token 被拿到别的 RS 用；可用 RFC 8707 resource indicator |
| `exp` / `iat` / `nbf` | 时间窗口 | Unix 秒 | `exp` 建议 3600~7200 秒 |
| `scope` | 权限范围 | `crm.read crm.write` | 空格分隔字符串，用于工具级映射 |
| `tenant_id` | 租户 | `tnt_001` | 多租户隔离必填 |
| `client_id` | 客户端标识 | `wb_7f3a9c21` | 审计与限流维度 |
| `jti` | token 唯一 ID | `uuid` | 吊销名单 / 重放检测 |
| `auth_time` | 认证时间 | Unix 秒 | 高敏感工具要求近期认证 |

**签名算法**：RS256 或 ES256；用非对称密钥，RS 只持有公钥，签名私钥留在 AS。

### 6.2 服务端校验清单（每个 MCP 请求必做）

```
□ Authorization 头存在且为 "Bearer <token>" 格式
□ JWT 签名验签通过（公钥来自 AS 的 JWKS，定期刷新并缓存）
□ iss 在允许列表内（防冒签）
□ aud 包含本 MCP Server 的 resource URL（防跨服务重放）
□ exp 未过期、nbf 已生效；允许 ≤60s 时钟偏移
□ scope 字段存在且非空
□ tenant_id 存在（多租户场景）
□ jti 不在吊销名单
□ client_id 在已注册客户端列表
→ 任一项失败：401 + WWW-Authenticate（带 resource_metadata）+ error 描述
```

**Node.js 中间件示例**（Express + `jose`）：

```javascript
import { createRemoteJWKSet, jwtVerify } from 'jose';

const JWKS = createRemoteJWKSet(
  new URL('https://auth.example.com/.well-known/jwks.json')
);
const ISSUER = 'https://auth.example.com';
const AUDIENCE = 'https://mcp.example.com/mcp';

export async function requireAuth(req, res, next) {
  const header = req.headers.authorization || '';
  const match = /^Bearer\s+(.+)$/i.exec(header);
  if (!match) return challenge(res, 'missing_token');

  try {
    const { payload } = await jwtVerify(match[1], JWKS, {
      issuer: ISSUER,
      audience: AUDIENCE,
      clockTolerance: 30,
      algorithms: ['RS256', 'ES256'],
    });

    if (!payload.scope || !payload.tenant_id) {
      return challenge(res, 'insufficient_claims');
    }
    if (await isRevoked(payload.jti)) {
      return challenge(res, 'token_revoked');
    }

    req.auth = {
      userId: payload.sub,
      tenantId: payload.tenant_id,
      scopes: String(payload.scope).split(/\s+/),
      clientId: payload.client_id,
      jti: payload.jti,
    };
    next();
  } catch (err) {
    challenge(res, 'invalid_token');
  }
}

function challenge(res, error) {
  res.set('WWW-Authenticate',
    `Bearer resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource", error="${error}"`);
  res.status(401).json({ error: 'unauthorized', code: error });
}
```

> 注意：不要只验签名就放行。`iss`/`aud`/`scope`/`tenant_id` 的校验与签名同等重要——签名正确但 `aud` 是别人服务的 token，一样必须拒绝。

### 6.3 Python 版本要点（FastAPI）

```python
from fastapi import Depends, HTTPException, Request
import jwt  # PyJWT

async def current_user(request: Request):
    auth = request.headers.get("authorization", "")
    if not auth.lower().startswith("bearer "):
        raise HTTPException(401, detail="missing_token")
    token = auth.split(None, 1)[1]
    try:
        claims = jwt.decode(
            token, PUBLIC_KEY, algorithms=["RS256"],
            issuer="https://auth.example.com",
            audience="https://mcp.example.com/mcp",
        )
    except jwt.PyJWTError:
        raise HTTPException(401, detail="invalid_token")
    return {
        "user_id": claims["sub"],
        "tenant": claims["tenant_id"],
        "scopes": claims.get("scope", "").split(),
    }
```

### 6.4 有效期与刷新策略建议

| 凭证 | 建议有效期 | 理由 |
|---|---|---|
| 授权码 `code` | 60 秒，单次使用 | 缩短码泄露窗口 |
| `access_token` | 1~2 小时 | 兼顾安全与静默刷新频率 |
| `refresh_token` | 30~90 天，一次性轮换 | 长期会话 + 泄露收敛 |
| 高敏感工具重认证 | `auth_time` ≤ 15 分钟 | 删除/转账/签署等不可逆动作 |

刷新时**重新检查用户状态与 scope**，不要无条件续期——用户离职/停用后旧 refresh token 必须失效。

---

## 七、从认证到授权：scope → 工具级权限（最容易被忽略的一层）

认证成功只代表"这是个合法用户"，**不代表他可以调用所有工具**。必须在每个工具入口做二次判定。

### 7.1 scope 命名与工具映射

**按业务域命名 scope**，不要按 HTTP 方法命名：

| scope | 含义 | 允许的工具举例 | 禁止 |
|---|---|---|---|
| `crm.read` | 只读查询 | `customer-search`、`opportunity-query`、`entity-search` | 任何写操作 |
| `crm.write` | 常规写入 | `customer-create`、`lead-convert`、`followup-create` | 审批、删除 |
| `crm.approve` | 审批动作 | `approval-agree`、`approval-reject` | 无 `crm.read` 时不应单独授予 |
| `crm.admin` | 管理/配置 | 元数据、用户管理、自定义 API 执行 | 默认不授予 Agent |

**服务端强制映射表**（伪代码）：

```javascript
const TOOL_SCOPES = {
  'customer-search':  ['crm.read'],
  'opportunity-query':['crm.read'],
  'customer-create':  ['crm.write'],
  'lead-convert':     ['crm.write'],
  'approval-agree':   ['crm.approve'],
  'contract-effect':  ['crm.approve'],
  'custom-api':       ['crm.admin'],
};

function canInvoke(auth, toolName) {
  const required = TOOL_SCOPES[toolName];
  if (!required) return false;                 // 未登记工具默认拒绝
  return required.every(s => auth.scopes.includes(s));
}
```

三条硬规则：
1. **默认拒绝**：未登记的工具、无 scope 的调用一律拒绝；
2. **不可逆动作强确认**：删除、审批、生效、转订单等写入工具，除 scope 外还要在工具描述中标注"需二次确认"，并实现 `dryRun` 预览；
3. **权限在出口强制**：无论 AI 传了什么查询条件，数据范围过滤（本人/本团队/本部门）在返回结果前统一生效——这是防提示注入导致越权的最后一道闸。

### 7.2 数据范围过滤（多租户 / 行级）

```javascript
// 构造任何查询前，先注入租户与数据范围约束
function scopedQuery(auth, query) {
  return {
    ...query,
    tenant_id: auth.tenantId,
    owner_scope: resolveVisibleUsers(auth.userId), // 本人/团队/部门
  };
}
```

- `tenant_id` **永远从 token 取，绝不接受工具参数传入**——这是多租户越权最常见的漏洞来源。
- 工具参数中若出现 `tenant_id` / `user_id` / `org_id` 等身份字段，应校验是否属于 token 身份的可见范围，越界即拒绝。
- 审计日志必须记录 `(jti, user_id, tenant_id, tool_name, 参数摘要, 结果码)`，但不记完整敏感参数。

### 7.3 提示注入场景下的认证边界

Agent 可能被 CRM 数据里的恶意文本诱导调用越权工具。认证层能做的：

| 攻击 | 防护 |
|---|---|
| 诱导调用未授权工具 | scope 映射层默认拒绝（第七节） |
| 诱导传 `tenant_id` 越界 | 身份字段从 token 取，忽略工具参数的身份覆盖 |
| 诱导大量查询（DoS） | token 维度限流 + 单次分页上限 + 查询长度上限 |
| 诱导执行不可逆动作 | 高敏 scope 隔离 + dryRun + 用户二次确认 |

---

## 八、安全控制清单与威胁对策

| # | 威胁 | 对策 | 优先级 |
|---|---|---|---|
| 1 | 授权码被截获 | PKCE S256 强制绑定 `code_verifier`；码 60 秒单次使用 | P0 |
| 2 | 开放重定向 | `redirect_uri` 注册时全量存储、授权/换票时精确匹配；host 走多级通配白名单 | P0 |
| 3 | DCR 被滥用注册恶意客户端 | `client_name` 白名单 + IP 限流 + 回调域名白名单 + 注册审核告警 | P0 |
| 4 | token 跨服务重放 | `aud` 绑定 resource URL + `iss` 白名单 + 签名验签 | P0 |
| 5 | refresh token 泄露 | 一次性轮换 + 绑定 `client_id` + 刷新时复查用户状态 | P0 |
| 6 | 越权调用工具 | scope → tool 映射默认拒绝 + 身份字段只从 token 取 | P0 |
| 7 | 多租户串数据 | `tenant_id` 从 token 注入数据层 + 行级过滤出口强制 | P0 |
| 8 | 密钥硬编码/日志泄露 | 私钥只在 AS；日志只记 `jti`/`key_id` 与参数摘要 | P1 |
| 9 | 令牌长期有效 | access 1~2h / refresh 30~90d 轮换 + 吊销名单 | P1 |
| 10 | 工具调用 DoS | 按 `client_id`/`jti` 限流；分页上限；长查询拒绝 | P1 |
| 11 | 降级攻击（诱导 plain PKCE） | 元数据只声明 S256，授权端点拒绝非 S256 | P1 |
| 12 | 审计缺失 | 全量写操作与授权事件审计，留存 ≥180 天 | P1 |

**补充实践**：
- 所有端点 HSTS + TLS 1.2+；证书过期监控。
- JWKS 公钥轮换要支持多密钥并存（kid 匹配），避免切换瞬间大面积 401。
- 对 `custom-api` 这类"可执行任意租户 REST"的工具，默认 `execute=false`，配 `dryRun` 影响评估，并纳入最高等级审计。
- 建立吊销名单（按 `jti` / `sub`）与紧急全局失效开关。

---

## 九、多平台通用性：一次建设，多处复用

这套方案 **约 80% 是通用标准资产**，不是 WorkBuddy 专有：

| 组件 | 通用性 |
|---|---|
| MCP 协议（streamableHttp / sse / stdio） | 开放标准，2025-12 由 Anthropic 捐赠给 Linux Foundation 旗下 Agentic AI Foundation；规范版本 2026-07-28；Claude / ChatGPT / Cursor / Gemini / Copilot 均有支持 |
| OAuth 2.1 授权码 + PKCE | IETF 通用规范（RFC 6749 / 7636） |
| 受保护资源元数据 | RFC 9728，通用 |
| 授权服务器元数据 | RFC 8414，通用 |
| DCR 动态注册 | RFC 7591，通用 |
| 资源指示器 | RFC 8707，通用 |
| WorkBuddy 专有的壳 | `connector-meta.json` 字段结构、`client_name` 白名单、回调域名清单、市场上架流程、`SKILL.md` 格式 |

**换平台的实际影响**：MCP Server + AS **不用动**，只需：
1. 写一份目标平台的客户端配置（WorkBuddy 是 `mcp.json`，Claude Desktop 是 `claude_desktop_config.json`……）；
2. 在 AS 加白对方平台的 `client_name` 与回调域名；
3. 如果要上架对方市场，按对方规范提交元数据。

因此建议把 **AS + MCP Server 当作企业长期资产**建设：有 owner、有版本号、有测试、有升级策略；WorkBuddy 适配层做薄，只放配置和 Skill。

---

## 十、实施路线与验收清单

### 10.1 阶段计划

| 阶段 | 交付物 | 关键动作 | 参考工期 |
|---|---|---|---|
| P0 方案决策 | 路线选型表、scope 清单、工具权限矩阵 | 确定 A/B/C；列出所有工具及所需 scope | 3~5 天 |
| P1 AS 建设 | 5 个端点、JWKS、数据库 | 实现元数据/DCR/授权/换票/刷新；完成加白 | 1~2 周 |
| P2 MCP Server 改造 | 认证中间件、scope 映射、租户隔离 | 每个工具入口强制校验；出口数据范围过滤 | 1~2 周 |
| P3 WorkBuddy 对接 | connector-meta.json / mcp.json / Skill | 按 `source` 生成注册名；联调授权回调 | 3~5 天 |
| P4 安全测试与上线 | 测试报告、审计看板、运行手册 | 负向用例 + 渗透测试 + 灰度 | 1 周 |

总计约 **4~6 周**（若已有 OAuth IdP 且只走路线 B，可压缩至 2~3 周）。

### 10.2 验收清单

**功能**
- [ ] 未带 token 调用返回 401 且 `WWW-Authenticate` 带 `resource_metadata`
- [ ] 元数据端点可被 Client 正常发现并拼出后续端点
- [ ] DCR 注册成功，`client_name` 与域名白名单生效（非白名单被拒）
- [ ] 浏览器授权完成，code 换票成功，PKCE 校验生效
- [ ] refresh token 能静默换票，旧 token 轮换后失效
- [ ] 不同 scope 的 token 调用同一工具，结果符合权限矩阵

**安全**
- [ ] 篡改 `redirect_uri` / `code_verifier` 被拒
- [ ] 授权码重放被拒
- [ ] 跨服务 token（`aud` 不匹配）被拒
- [ ] 过期 token、被吊销 `jti` 被拒
- [ ] 工具参数尝试覆盖 `tenant_id` 被忽略或拒绝
- [ ] 未登记工具调用被默认拒绝
- [ ] 写操作 100% 有审计记录

**运维**
- [ ] JWKS 密钥轮换不停机
- [ ] 限流阈值明确，告警通道打通
- [ ] 有紧急吊销与全局失效开关
- [ ] 文档写明用户授权范围、过期处理、常见错误（WorkBuddy 官方要求 Skill 中说明）

### 10.3 curl 调试速查

```bash
# 1. 验证资源元数据发现
curl -i https://mcp.example.com/.well-known/oauth-protected-resource

# 2. 验证 401 挑战头
curl -i https://mcp.example.com/mcp

# 3. 验证 AS 元数据
curl -i https://auth.example.com/.well-known/oauth-authorization-server

# 4. 模拟 DCR 注册
curl -i -X POST https://auth.example.com/oauth/register \
  -H 'Content-Type: application/json' \
  -d '{"client_name":"WorkBuddy Connector","redirect_uris":["https://workbuddy.cn/oauth/callback/test"],"grant_types":["authorization_code","refresh_token"],"response_types":["code"],"token_endpoint_auth_method":"none"}'

# 5. 携 token 调用 MCP（initialize 示例）
curl -i -X POST https://mcp.example.com/mcp \
  -H 'Authorization: Bearer <access_token>' \
  -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2026-07-28","capabilities":{},"clientInfo":{"name":"test","version":"1"}}}'
```

---

## 十一、常见故障排查

| 现象 | 原因 | 处理 |
|---|---|---|
| 客户端注册直接失败 | `client_name` 未加白，或返回 URI 域名未命中白名单 | 加白 `WorkBuddy Connector` + `CodeBuddy` 和五个域名；确认支持多级通配 |
| 回调 404 / 域名不匹配 | 注册时 `redirect_uri` 与授权请求不一致 | 精确匹配，不要用前缀匹配；确认回调域名在白名单 |
| 授权页提示 PKCE 参数错误 | 只支持 plain 或未声明 S256 | 元数据 `code_challenge_methods_supported` 写 `["S256"]`，授权端点拒绝降级 |
| 换票返回 `invalid_grant` | code 已用/过期、`redirect_uri` 变化、`code_verifier` 不匹配 | 逐项核对绑定关系；开启授权码单次使用 |
| MCP 请求全部 401 | `aud` 不匹配、`iss` 不一致、公钥轮换后 JWKS 未更新 | 用 `jti` 与 claims 逐项打印排查；JWKS 支持多 kid 并存 |
| token 有效但工具被拒 | scope 未映射或映射表未登记该工具 | 检查 `TOOL_SCOPES` 与 token 中的 `scope`，未登记默认拒绝 |
| 用户授权后马上又要求授权 | refresh 失败或 refresh_token 未返回 | 检查 `offline_access` scope、`refresh_enabled` 配置、刷新端点 |
| 本地能连、云端连不上 | 网络策略只放通了本机出口 | 云端也要能访问 MCP 端点与 AS 端点（两处都是 HTTPS 公网可达） |

---

## 附录 A：关键字段速查

| 配置项 | 位置 | 路线 A | 路线 B | 路线 C |
|---|---|---|---|---|
| `auth_mode` | connector-meta.json | `server-side` | `server-side` | `token` |
| `auth_type` | server_auth | `mcp_oauth` | `oauth2_code` | 无 |
| 客户端注册 | — | 云端 DCR | 你预建应用 | 无 |
| 凭证托管 | — | WorkBuddy 云端 | WorkBuddy 云端 | 用户本机 |
| 最低版本 | minWorkbuddyVersion | `4.24.0` | `4.24.0` | `4.23.0` |
| 额外文件 | — | 无 | 无 | `token-schema.json` |
| 服务端端点 | — | 5 个 | 2 个（可复用 IdP） | 0 个 |
| WorkBuddy 加白 | 你的 AS | client_name + 域名（必需） | client_name + 域名（必需） | 无 |

## 附录 B：参考资料

1. WorkBuddy 连接器开发文档（官方，2026-11-23 核实）：`open.workbuddy.cn/docs/connector`
   - 认证方式、`server-side` 两种形式、加白清单、`server_auth` / `provider_config` 全字段、TaskFlow 完整示例
2. MCP 规范 2026-07-28（Linux Foundation / Agentic AI Foundation）
3. IETF RFC 6749（OAuth 2.0）/ RFC 7636（PKCE）/ RFC 7591（DCR）/ RFC 8414（AS Metadata）/ RFC 9728（Protected Resource Metadata）/ RFC 8707（Resource Indicators）
4. 本系列前序文档：`CRM连接器对接WorkBuddy方案.md`、`06-SOQL-XOQL与数据安全分析.md`（工具级安全设计的实证参考）

---

> 本方案基于 WorkBuddy 官方文档 2026-11-23 快照撰写。官方规范会迭代，实施前请重新核对 `client_name` 白名单与 `server_auth` 字段；MCP 规范每数月更新，建议为 AS 与 MCP Server 建立版本升级机制。
