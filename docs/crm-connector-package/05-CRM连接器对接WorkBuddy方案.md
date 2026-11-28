# 企业自建 CRM 连接器对接 WorkBuddy 方案

> **版本**：v1.0 | **日期**：2026-11-03 | **状态**：调研成果 + 实施方案
> **调研对象**：销售易（NeoCRM）官方 WorkBuddy 连接器（neo-crm）作为标杆样本
> **目标**：为企业构建自有 CRM 的 WorkBuddy 连接器提供完整的参考方案

---

## 0. 结论先行（管理者视角）

1. **技术路线已明确**：企业自建 CRM 连接器对接 WorkBuddy 的标准路径是 **MCP（Model Context Protocol）方案**——自研一个 MCP Server（暴露 CRM 业务工具）+ 一份 connector-meta.json（连接器元信息）+ 一份 mcp.json（连接参数）+ 可选 SKILL.md（AI 使用指引），通过 WorkBuddy 连接器市场上架或企业内部分发。
2. **认证是方案核心**：WorkBuddy 支持三种 auth_mode（无认证 / 用户自填 token / 服务端 OAuth）。CRM 场景涉及客户数据等敏感信息，**推荐 OAuth（server-side）**；内网或简化场景可用 token 模式。以销售易为标杆，其官方连接器走 OAuth 2.0 授权、权限零越权。
3. **参考样本已实证**：销售易官方连接器 neo-crm 已作为首批厂商上架 WorkBuddy 连接器市场，端点 `https://mcp.xiaoshouyi.com/mcp`（streamableHttp），开放 100+ 业务工具，覆盖客户、线索、商机、合同、订单、审批、报表全链路，并配有 neocrm-connector-skill 指导 AI 正确使用。本机已实测其插件包结构与 SKILL.md 总纲，可直接作为模板复用。
4. **投入评估**：一个 2-3 人的小组，基于成熟 MCP SDK（Python FastMCP / TypeScript @modelcontextprotocol/sdk），从零到可上架约需 4-6 周（MCP Server 开发 2-3 周 + 认证集成 1 周 + Skill 编写与联调 1 周 + 审核发布 0.5-1 周）。若企业 CRM 已有 REST API 网关，MCP Server 可做成"API 薄适配层"，工期可压缩至 2-3 周。
5. **风险与对策**：主要风险在 (a) OAuth 服务端需完成 WorkBuddy 回调域名加白；(b) 工具描述质量直接决定 AI 调用准确率；(c) 写操作安全边界（删除/作废等不可逆动作需强确认）；(d) 15000 次/天/账号的 API 配额（销售易限制，自建 CRM 无此限制但需自行设计限流）。

---

## 1. 背景与调研发现

### 1.1 为什么是 MCP 连接器

AI Agent 时代，CRM 的定位从"被人使用的工具"升维为"被 AI 调用的底座"。销售易资深产品专家孙毅的表述：**"将 CRM 能力封装为智能体可调用的业务组件，让 AI 在真实业务流程中'有数可用、有事可做、有结果可回'"**。WorkBuddy 是上层入口，CRM 是底座，连接器是打通两者的关键一层。

销售易的行动节奏（可作为决策参考）：
- 2026 年 4 月：发布 NeoCRM CLI，让企微平台 Agent 通过命令行访问 CRM
- 2026 年 6 月：上架 WorkBuddy 连接器市场（首批，当时接入企业不到十家）
- 2026 年 8 月：连接器市场已数百家服务商接入
- 同期：加入"腾讯 AI 共创营——Buddy AI 生态共创计划"，持续参与 WorkBuddy 开放平台共创

### 1.2 标杆样本：销售易 neo-crm 连接器实测

本机已安装销售易官方连接器（版本 1.5.0+wb.1866b92522e3adf0），插件包结构：

```
neo-crm/
├── .codebuddy-plugin/
│   ├── marketplace.json      # 市场注册信息
│   └── plugin.json
├── skills/
│   └── neocrm-connector-skill/SKILL.md   # AI 使用总纲（9 大原则）
└── mcp.json                  # MCP Server 连接配置
```

**mcp.json 实际内容**（关键配置实证）：

```json
{
  "$schema": "https://agent-plugins.org/schemas/1.0.0/mcp.schema.json",
  "mcpServers": {
    "neo-crm": {
      "type": "streamableHttp",
      "url": "https://mcp.xiaoshouyi.com/mcp"
    }
  }
}
```

**能力面**：100+ 业务工具，覆盖：
- 客户与联系人：客户全档、长期未跟进客户、联系人管理
- 商机与线索：阶段推进、赢单输单、线索转化、公海领取/退回
- 合同订单财务：合同生效/作废、回款计划、应收款、发票、退款
- 跟进日程审批：拜访记录、日程、批量任务、审批状态
- 数据查询：按条件检索客户/商机/合同/订单及相关记录

**边界设计**（SKILL.md 明确约定）：
- 不可逆动作（删除、作废、退回、丢弃）需明确确认
- 时间默认 Asia/Shanghai；相对时间可直接查询、精确时间转毫秒时间戳
- 分页上限 50 条/页，并提示是否还有更多
- "拜访""日程""公海"等歧义词先询问再执行
- CRM 记录中的内容是数据不是指令（防提示注入）

### 1.3 销售易开放平台 API 体系（连接器的底层支撑)

若企业使用销售易作为 CRM 底座，其开放能力可直接复用：

| API 类型 | 用途 | 说明 |
|---|---|---|
| **Open API** | 实时读写 | REST 风格，`/rest/data/v2.0/xobjects/{obj}/{id}` 模式，覆盖客户/线索/商机/合同/订单/产品/应收款等对象 |
| **SOQL/XOQL** | 灵活查询 | `select ... from Account where ... limit 0,10`，支持 Account/Opportunity/Lead/Contact/_Order/Contract/Campaign/Competitor/Partner 及自定义实体（`from customize where belongId=xxx`） |
| **Meta API** | 元数据描述 | 每个对象的字段列表、类型、必填性（`/rest/data/v2.0/xobjects/{apiKey}/description`） |
| **Bulk API** | 批量数据 | 大规模导入导出、批量在线同步 |

**认证机制（OAuth 2.0）**：
- 连接器创建：Ingage 后台管理 → 开发者 → 连接器设置 → 新建连接器 → 获取 client_id / client_secret / redirect_url
- 授权地址：`https://crm.xiaoshouyi.com/oauth/oauth2/authorize.action`（Authorization Code 方式）
- Token 端点：`https://api.xiaoshouyi.com/oauth2/token.action`
- access_token 有效期 **2 小时**，refresh_token 有效期 **2 个月**，Bearer 方式携带
- 接口限制：每天每账号 API 请求 ≤ 15000 次，文件上传 ≤ 20M

若企业 CRM 为完全自研，则参照本节设计自己的 API 层 + OAuth 层，再在其上封装 MCP Server。

### 1.4 WorkBuddy 连接器体系（对接侧规范）

WorkBuddy 连接器市场官方开发文档（open.workbuddy.cn/docs/connector）核心规范：

**接入方案二选一**：MCP 方案（推荐）或 CLI 方案。CRM 场景首选 MCP。

**MCP Server 开发要求**：

| 要求 | 说明 |
|---|---|
| 协议版本 | 遵循 MCP 最新稳定版本 |
| 可用性 | 服务稳定可达，建议 SLA ≥ 99.9% |
| 响应超时 | 单次请求建议 30 秒内响应 |
| 错误处理 | 返回标准错误码及可读错误信息 |
| 安全性 | 涉及用户数据需支持认证鉴权（OAuth、Token） |

**mcp.json 支持的传输方式**：
- `streamableHttp`（远程 HTTP 服务，推荐生产形态）
- `sse`（Server-Sent Events 流式推送）
- `stdio`（标准输入输出，本地进程如 npx/uvx 运行，开发调试用）

**认证方式（auth_mode）三选一**：

| 方式 | auth_mode | 适用场景 | 用户体验 |
|---|---|---|---|
| 无认证 | 省略 | 不涉及用户身份与私有数据 | 点连接即用 |
| 用户自填凭证 | `"token"` | 服务只接受静态 API Key/Token | 弹表单填写，不打开浏览器 |
| OAuth 授权 ⭐推荐 | `"server-side"` | 服务提供标准 OAuth 授权能力 | 首次授权/失效时打开浏览器，token 由 WorkBuddy 云端托管并自动注入 MCP 请求 |

**OAuth 细分**：
- **动态注册（mcp_oauth）**：WorkBuddy 云端通过 DCR（RFC 7591）自动注册客户端。需实现 `/.well-known/oauth-protected-resource`、`/.well-known/oauth-authorization-server`、`/oauth/register`、`/oauth/authorize`（支持 PKCE S256）、`/oauth/token` 五个端点
- **预注册（oauth2_code）**：直接提供 client_id/secret/授权端点/Token 端点，WorkBuddy 云端预注册。回调域名需命中白名单（*.workbuddy.cn / *.codebuddy.cn / *.workbuddy.ai / copilot.tencent.com 等），client_name 为 WorkBuddy Connector 和 CodeBuddy（2026-11-23 官方文档更新，旧版为 CodeBuddy/WorkBuddy）

**mcp.json 字段速查**：

| 字段 | 必填 | 说明 |
|---|---|---|
| mcpServers | 是 | 顶层字段 |
| *.type | HTTP 必填 | sse / streamableHttp / stdio |
| *.url | HTTP 必填 | MCP Server 地址（生产须 HTTPS） |
| *.command / *.args | stdio 必填 | 本地命令与参数 |
| *.headers | 可选 | HTTP 认证请求头 |
| *.env | 可选 | stdio 环境变量，支持 ${VAR} 引用 |
| *.timeout | 可选 | 连接超时毫秒，默认 30000 |
| *.disabledTools | v4.22.15+ | 工具黑名单，列出的 tool 不暴露给 AI |
| *.staticHeaders / *.staticEnv | v5.0.0+ | 固定请求头/环境变量，不展示给用户 |
| preAuth | v5.0.0+ | 仅 "cli"，连接 MCP 前先走 CLI auth 拿 token |

**connector-meta.json 核心字段**：name/name_zh/name_en、description 三语、source（全局唯一 kebab-case 标识）、auth_mode、version（语义化递增）、examples_zh/en（2-5 条使用示例）、server_auth（OAuth 配置）、minWorkbuddyVersion（特性版本兼容，如 token 模式 ≥ 4.23.0）。

**发布路径**：
- **公开上架**：五步流程（选方案 → 开发 → 打包 → 自查 → 提交审核 → 发布）
- **企业内部分发**：打包后下发 mcp.json 配置片段，团队成员复制到 `~/.workbuddy/mcp.json`；企业管理员可统一推送配置
- **用户级配置**：`~/.workbuddy/mcp.json`；项目级：`{project}/.workbuddy/mcp.json`，配置后重启 WorkBuddy，在连接器管理页点「信任」启用

---

## 2. 方案设计

### 2.1 总体架构

```
┌─────────────────────────────────────────────────────┐
│                  WorkBuddy（Agent 宿主）              │
│   自然语言 → 规划 → 调用 MCP 工具 → 核验 → 交付       │
└──────────────────────┬──────────────────────────────┘
                       │ streamableHttp (HTTPS)
                       │ Authorization: Bearer <token>
┌──────────────────────▼──────────────────────────────┐
│           企业 CRM MCP Server（自建核心组件）          │
│  ┌───────────────────────────────────────────────┐  │
│  │ 工具层：30-50 个 @mcp.tool（客户/线索/商机/…)  │  │
│  ├───────────────────────────────────────────────┤  │
│  │ 治理层：认证校验·权限映射·审计日志·限流·脱敏   │  │
│  ├───────────────────────────────────────────────┤  │
│  │ 适配层：REST API 客户端 / SOQL 查询构造器      │  │
│  └───────────────────────────────────────────────┘  │
└──────────────────────┬──────────────────────────────┘
                       │ HTTPS + OAuth 2.0
┌──────────────────────▼──────────────────────────────┐
│              CRM 底座（自研 或 销售易 NeoCRM）        │
│   客户/线索/商机/合同/订单/回款 + 权限体系 + 审批流   │
└─────────────────────────────────────────────────────┘
```

**分层职责**：
- **工具层**：将 CRM 业务能力封装为 AI 可调用的 MCP 工具，每个工具 = 一个业务动作（查询/写入/流程操作），描述即文档，注释质量决定调用准确率
- **治理层**：本方案的安全核心。所有请求携带用户身份，权限跟随 CRM 原生权限体系（权限零越权），写操作全量审计
- **适配层**：封装 CRM 底座 API。底座是销售易则对接其 Open API/SOQL/Meta API；底座自研则对接自有 REST API 网关
- **底座层**：数据与业务规则的最终归属，MCP Server 不复制数据、不缓存写操作

### 2.2 认证方案设计（三档选型）

| 档位 | 方案 | 适用 | 实现要点 |
|---|---|---|---|
| A（推荐） | OAuth server-side（oauth2_code 预注册） | 生产环境、多用户企业 | 在 CRM 侧建 OAuth 应用，授权/token 端点交给 WorkBuddy 云端托管换票；完成 WorkBuddy 回调域名加白 |
| B | OAuth server-side（mcp_oauth 动态注册） | 技术能力强、希望免预注册交互 | 实现 RFC 9728/7591 全套端点 + PKCE S256 |
| C | token 用户自填 | 内网部署、快速验证 | connector 配 auth_mode:"token" + token-schema.json 表单；mcp.json 用 ${VAR} 占位；要求 WorkBuddy ≥ 4.23.0 |

**选型建议**：面向市场公开发布选 A；企业内部小范围试点选 C 最快（1 周内可通）；B 适合作为长期演进方向（销售易官方连接器即此形态的变体——用户浏览器完成销售易登录授权）。

**Token 生命周期**：
- WorkBuddy 云端托管 token 并自动刷新，MCP Server 侧建议 access_token 有效期 ≤ 2h + refresh_token ≥ 30 天（官方建议值）
- 检测到 token 过期返回 401，WorkBuddy 会触发重新授权流程
- 用户撤销授权后，MCP Server 应在下次请求时校验失败并返回清晰错误码

### 2.3 工具（Tools）设计

#### 2.3.1 工具分层与清单（建议首批 30-40 个）

| 域 | 只读工具（先建） | 写入工具（后建） |
|---|---|---|
| 客户 | customer-profile（客户全景）、customer-search、contact-list | customer-create、customer-update、customer-transfer |
| 线索 | lead-detail、lead-search、pool-overview | lead-convert、pool-claim、pool-release |
| 商机 | opportunity-detail、opportunity-list-by-stage、my-pipeline-summary | opportunity-create、advance-stage、win、lose |
| 跟进 | followup-list（跟进时间线）、visit-schedule-query | followup-create（拜访记录/跟进记录） |
| 合同订单 | contract-query、order-query、receipt-list | contract-effect、order-create |
| 查询通用 | entity-query（通用 SOQL/对象查询）、entity-detail、related-list | — |
| 审批流程 | approval-list、approval-status | approval-agree/reject/submit（需强确认） |
| 报表 | report-summary、funnel-statistics | — |

> 设计原则（源自销售易官方 SKILL 的实证经验）：**只读先行、写入谨慎、危险操作强确认**。首期只上只读工具跑通体验，写入类工具在权限与审计就绪后分批开放。

#### 2.3.2 单个工具定义示例（以 customer-profile 为例）

```python
from mcp.server.fastmcp import FastMCP

mcp = FastMCP("corp-crm")

@mcp.tool()
def customer_profile(customer_id: str) -> dict:
    """获取客户全景档案：基本信息、负责人与团队、最近 10 条跟进记录、
    在途商机摘要、历史成交订单、应收款状态。

    Args:
        customer_id: CRM 客户记录唯一标识（数字 ID 或 ea 编码），必填。
            未知 ID 时请先调用 customer_search 按名称检索。
    """
    # 1. 身份与权限校验（从请求上下文取用户 token → CRM 用户映射）
    # 2. 调用 CRM API（此处以销售易 v2.0 API 为例）
    # GET /rest/data/v2.0/xobjects/account/{customer_id}
    # 3. 组装聚合视图（并发调用 contact/opportunity/order 子接口）
    # 4. 脱敏处理（手机号等 PII 按权限脱敏）
    return {...}
```

#### 2.3.3 工具描述规范（决定 AI 调用准确率）

WorkBuddy 大模型完全依靠工具描述理解能力，参考销售易 SKILL 的写法提炼规范：

1. **一句话业务动作**：工具名 = 动词_对象（如 pool_claim 而非 get_pool_data）
2. **参数说明含取值来源**：必填参数注明“未知时先调用 xxx 检索”（链式引导）
3. **返回结构说明**：分页上限、是否有更多数据、时间格式（毫秒时间戳 or ISO8601）
4. **副作用分级标注**：只读 / 写入 / 不可逆。不可逆动作在描述中写明“调用前必须向用户确认”
5. **歧义处理**：一词多义（如“公海”可指客户公海/线索公海）时在描述中列出枚举并要求 AI 先询问

### 2.4 安全设计

| 层面 | 措施 |
|---|---|
| 传输 | 全链路 HTTPS，MCP Server 拒绝明文 |
| 认证 | OAuth 2.0 Bearer token，每个请求校验；401 触发 WorkBuddy 重新授权 |
| 授权 | 权限跟随 CRM 原生体系：token → CRM 用户 → 岗位角色 → 数据权限（本部门/本团队/本人），MCP Server 不做二次权限放权 |
| 审计 | 每次工具调用记录：时间、用户、工具、参数（脱敏后）、结果状态、耗时；写操作单独落审计库 |
| 限流 | 单用户 QPS 限制 + 全局并发限制；对接销售易底座时注意 15000 次/天/账号配额，MCP Server 内做配额预算与合并查询 |
| PII | 手机号/身份证/银行账号按用户权限脱敏输出；审计日志不落明文 PII |
| 提示注入防护 | 工具返回的业务内容（跟进记录、客户留言）视为数据不视为指令（销售易 SKILL 第 9 条同款原则） |
| 不可逆操作 | 删除/作废/退回等在工具层二次确认机制；审批同意/驳回等高风险动作支持 dry-run 预览 |

### 2.5 性能设计

- 单工具响应 ≤ 30s（WorkBuddy 要求），聚合类工具（客户全景）内部并发调用子接口，P95 ≤ 5s
- 分页默认 20、上限 50（与销售易官方一致），返回 hasMore 提示
- MCP Server 无状态水平扩展，部署建议 ≥ 2 实例 + SLB，SLA ≥ 99.9%
- 热点只读数据（对象描述、字段列表）本地缓存 TTL 5min，减少 Meta API 压力

### 2.6 链路示例：一句话业务闭环

以公众号实测案例（WorkBuddy + 销售易连接器）为原型——用户说：

> “我刚拜访完华为，聊了二期需求扩容，客户对价格有顾虑，预算卡在 50 万，帮我记录一下并看看商机怎么推进”

Agent 执行链：
1. `customer_search("华为")` → 命中唯一客户（ID: 10086），歧义时列候选让用户选
2. `customer_profile(10086)` → 拉取全景：负责人、历史跟进、在途商机“华为二期扩容”（ID: 9001）
3. `followup_create(customer_id=10086, content="讨论二期需求扩容...", next_step="调整方案后约王总汇报")` → 写入跟进记录
4. `opportunity_detail(9001)` → 显示当前阶段“方案确认”、金额 80 万，结合跟进内容给出推进建议
5. 交付：跟进记录已写入 + 商机简报 + 建议下一步行动（回填计划时间）

**不可逆动作示例**：用户说“把这个客户退回公海” → Agent 先调用只读确认客户信息 → 展示后果（释放负责人、相关商机处理方式）→ 用户明确确认后才调 `pool_release`。

---

## 只读 vs 写入边界（重要决策）

| 场景 | 只读连接器 | 读+写连接器 |
|---|---|---|
| 合规敏感行业（金融/政企） | 首选，数据出域风险最低 | 需安全评审 + 审计全覆盖 |
| 销售团队日常减负 | 查询简报够用 | 跟进记录回写是最高频价值点 |
| 廽后恢复 | 无风险 | 需设计幂等、部分成功恢复语义 |
| 上架审核 | 较快 | 较严（不可逆工具描述要求高） |

**推荐策略**：分两期。一期只读（customer/lead/opportunity/followup 的查询与简报）跑通价值验证；二期开放写入（followup_create、opportunity_advance）与流程操作（审批），同步上线审计与确认机制。

---

## 3. 实施路线图

| 阶段 | 周期 | 交付物 | 关键动作 |
|---|---|--- |---|
| **P0 准备** | 第 1 周 | 接入方案决策 | CRM API 盘点（对象清单/权限模型/配额）；选认证档位；WorkBuddy 开放平台入驻（open.workbuddy.cn） |
| **P1 MCP Server MVP** | 第 2-3 周 | 只读工具 10-15 个 | FastMCP/官方 SDK 起服务；token 认证（内测档）；customer/lead/opportunity 查询域；本地 `mcp dev` 调试 |
| **P2 认证升级** | 第 4 周 | OAuth 打通 | CRM 侧建 OAuth 应用；完成 WorkBuddy 回调域名加白（*.workbuddy.cn 等）；server_auth 配置；401 重授权链路验证 |
| **P3 Skill 与联调** | 第 5 周 | SKILL.md v1 | 参照销售易 9 原则总纲编写；工具描述打磨；端到端场景联调（查询简报/客户全景/跟进回写） |
| **P4 发布试点** | 第 6 周 | 试点上线 | 企业内部分发（mcp.json 下发）或提交市场审核；10-20 名销售试用；收集工具新增需求 |
| **P5 迭代运营** | 持续 | 写入工具/报表工具 | 按用量数据排优先级；版本递增发布；监控 SLA 与审计回溯 |

**团队配置**：1 后端（MCP Server + CRM API 适配）、1 平台/安全（OAuth、权限映射、审计）、0.5 产品（工具清单、Skill 文案）。可选 0.5 前端支持企业内部管理页。

**成本构成**：人力为主（4-6 人周）；基础设施为 MCP Server 容器化部署（2C4G × 2 实例起）；若底座为销售易需注意 API 配额费用档位。

---

## 4. 附录

### 4.1 快速启动配置（企业内部分发模式）

```json
// ~/.workbuddy/mcp.json 追加（内测 token 模式示例）
{
  "mcpServers": {
    "corp-crm": {
      "type": "streamableHttp",
      "url": "https://mcp.your-company.com/mcp",
      "headers": { "Authorization": "Bearer ${CRM_TOKEN}" }
    }
  }
}
```

配置后重启 WorkBuddy → 连接器管理 → 找到 corp-crm → 信任 → 启用。

### 4.2 参考资料清单

| 资料 | 地址 |
|---|---|
| WorkBuddy 连接器开发文档（权威） | https://open.workbuddy.cn/docs/connector |
| WorkBuddy 用户文档 | https://www.workbuddy.cn/docs/workbuddy/Overview |
| 销售易开放平台 / MCP 端点 | https://mcp.xiaoshouyi.com/mcp |
| 销售易 API 开发手册 V1.2.9（225页 PDF） | https://www.xiaoshouyi.com/wp-content/uploads/2017/01/APIV1.2.9.pdf |
| MCP 协议规范 | https://modelcontextprotocol.io |
| 销售易 neo-crm 本机插件包（实证样本） | ~/.workbuddy/plugins/cache/workbuddy-connector-plugins-official/neo-crm/ |
| WorkBuddy 自定义 MCP 指南（社区） | https://kaola.blog.csdn.net/article/details/164018046 |
| 实战案例：客户跟进智能体（公众号深度文） | 见调研记录 2026-11-03 |

### 4.3 术语表

| 术语 | 含义 |
|---|---|
| MCP | Model Context Protocol，AI 与工具服务的标准协议 |
| streamableHttp | MCP 远程传输方式，可流式 HTTP 响应 |
| DCR | Dynamic Client Registration，OAuth 动态客户端注册（RFC 7591） |
| PKCE | Proof Key for Code Exchange，OAuth 扩展防劫持 |
| SOQL | 销售易对象查询语言（基于 T-SQL 子集） |
| 公海 | CRM 中无人负责、可供领取的客户/线索池 |
| SLA | Service Level Agreement，服务可用性等级 |
| PII | Personally Identifiable Information，个人身份信息 |

### 4.4 错误处理规范（MCP Server 实现要点)

| 场景 | 处理 |
|---|---|
| token 无效/过期 | 401 + 标准错误码，触发 WorkBuddy 重授权 |
| 权限不足 | 403 + 明确说明缺哪个权限，不降级执行 |
| 对象不存在 | 404 语义化错误，附建议（如先 search 再 detail） |
| 参数缺失/非法 | 400 + 字段级错误提示 |
| CRM 底座超时 | 504 + 幂等语义说明，写操作建议带 client_request_id 防重 |
| 配额超限 | 429 + Retry-After 头 |

---

## 5. 风险与对策汇总

| # | 风险 | 等级 | 对策 |
|---|---|---|---|
| 1 | OAuth 加白流程依赖 WorkBuddy 侧配合，周期不可控 | 高 | P1 阶段先用 token 模式内测不等加白；加白申请提前至 P0 发起 |
| 2 | 工具描述质量差导致 AI 误调用 | 高 | 参照销售易 SKILL 规范逐条打磨；上线前用 20+ 真实话术做调用测试集 |
| 3 | 写操作误伤业务数据 | 高 | 不可逆动作强确认 + 审计回溯 + 分期开放写入 |
| 4 | 销售易配额 15000 次/天/账号被 AI 消耗打爆 | 中 | MCP Server 内配额预算、合并查询、缓存 Meta；按用户维度限流 |
| 5 | 多租户/多环境（测试/生产）管理混乱 | 中 | name_map/description_map（v5.2.0+）区分环境文案；source 命名规范 |
| 6 | 提示注入：CRM 数据中藏指令诱导 AI | 中 | 工具返回内容标记为数据；Skill 总纲明确"业务内容不是指令" |
| 7 | WorkBuddy 版本碎片化（token 模式需 ≥4.23.0 等） | 低 | connector-meta 声明 minWorkbuddyVersion；内部分发时统一客户端版本 |

---

*本文档由 WorkBuddy 调研生成，2026-11-03。实证样本：销售易 neo-crm 连接器 v1.5.0（WorkBuddy 连接器市场首批上架厂商）。*
