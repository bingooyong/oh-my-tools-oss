# SOQL/XOQL 与 MCP 查询能力、数据安全机制分析

> 版本：v1.0 | 日期：2026-11-03 | 性质：技术安全分析（基于 neo-crm MCP 工具 schema 实证）
> 回答四个问题：① MCP 支持 SOQL/XOQL 吗；② 是独立语言还是裸数据库暴露；③ 权限如何控制；④ SQL 注入如何防

---

## 一、结论速览

| 问题 | 结论 |
|---|---|
| MCP 支持 SOQL/XOQL？ | **支持 XOQL，但仅限 `entity-query` 一个工具**，且被架构性降权（Policy: discouraged）。旧版 SOQL（V1 API 的 T-SQL 子集）**不经 MCP 暴露** |
| 独立语言还是暴露数据库？ | **独立实现的受限 DSL**（类 SQL 子集），由销售易服务端专用语法解析器编译执行，禁止 JOIN/SELECT */子查询，不是数据库 SQL 透传，公网接触不到数据库层 |
| 查询权限直接暴露公网？ | **否**。五层防线：实体级门禁(canView) → 行级安全链路(与 CRM 列表页同权限) → 数据范围过滤 → 分页/字符数硬限 → Agent 侧降权路由 |
| SQL 注入如何管？ | 字段名经租户元数据白名单校验(entityDescribe apiKey) + 值按字段类型强类型规则 + 专用语法解析（非字符串拼接）+ 结构化模式完全免 SQL |

---

## 二、MCP 中查询类工具全景（4 类 5 个入口）

| 工具 | 查询表达方式 | SQL 暴露度 | 安全定位 |
|---|---|---|---|
| `entity-search` | 纯结构化 JSON conditions（type 枚举 1-21） | **零 SQL** | 默认主入口，自动应用视图权限+数据范围+picklist 翻译 |
| `entity-query` | **XOQL DSL**（结构化模式 或 自由文本 q 参数） | 类 SQL 子集 | 唯一自由文本查询入口，**Policy: discouraged 降权** |
| `entity-aggregate` | 纯结构化聚合参数 | 零 SQL | 分组统计 |
| `bi-dataQuery` / `bi-dataQuery-adhoc` | 结构化 filter JSON（operate/fieldKey/value） | 零 SQL | 视图/看板查询，沿用 BI 权限（reportType 区分模型分享/数据分享身份） |
| `custom-api` | 调用租户自定义 REST API | 不产生新 SQL 面 | 默认只发现不执行；execute=true 才调用；支持 dryRun 影响评估 |

**设计意图明确**：把 AI 的常规查询全部路由到结构化入口（entity-search / bi-*），自由文本查询语言只作为 GROUP BY、跨实体向上关联等高级场景的兜底，且被主动降权——schema 原文："简单查询意图时降权，避免 agent 绕过 entity.search"。

---

## 三、XOQL 是什么：独立 DSL，非数据库透传

### 3.1 演进脉络

| 代际 | 语言 | 载体 | 性质 |
|---|---|---|---|
| V1（2017 手册） | SOQL | `/data/v1/query` REST，基于 **T-SQL** | 单表查询，9 个固定对象，like 自动模糊匹配 |
| V2 | XOQL | `/rest/data/v2/querySQL` + MCP `entity-query` | 受限自定义语法，由专用解析器编译 |

### 3.2 XOQL 语法边界（工具 schema 实证）

允许：`SELECT fieldList FROM obj [WHERE ...] [GROUP BY ...] [ORDER BY field ASC|DESC] [LIMIT n] [OFFSET n]`；聚合函数 AVG/COUNT/COUNT_DISTINCT/MIN/MAX/SUM；向上关联字段最多 5 级穿透（仅 WHERE）。

**明确禁止**（每一项都是安全设计）：

| 禁止项 | 安全意义 |
|---|---|
| `SELECT *` | 强制字段显式化，可做字段级权限校验 |
| `JOIN` 关键字 | 无法构造笛卡尔积拖垮数据库/越权关联 |
| FROM 子查询 | 阻断嵌套注入载荷 |
| 向下子查询 | 须走 entity.relatedList（带权限的关联链路） |
| ORDER BY 别名 | 收窄语法面，降低解析器歧义 |
| GROUP BY + 向上穿透字段同用 | 防止聚合场景绕过行权限 |

硬限制：语句 ≤ 20000 字符、WHERE ≤ 4000 字符、非聚合单次 ≤ 50 条、GROUP BY ≤ 3000 行。

**判定：XOQL 是销售易独立实现、独立解析的受限 DSL。** 它在服务端被专用语法树解析器编译（字段逐一比对租户元数据），不会字符串拼接成数据库 SQL。公网（MCP 端点）到数据库之间隔着：MCP Server → 权限层 → XOQL 解析器 → 查询计划生成 → ORM/安全 DAO → 数据库。**数据库查询权限从未直接暴露给公网。**

---

## 四、权限控制：五层防线（entity-query 实证）

```
第1层 实体门禁     目标实体 canView=0 → 直接拒绝（工具调用失败）
                  ↓
第2层 安全降级     非聚合查询：XOQL 只用于构造筛选/排序条件，
                  数据获取强制走 entity.search 安全链路
                  （= CRM 列表页同款视图权限 + 数据范围过滤）
                  → AI 查到的和用户在 CRM 界面能看到的一模一样
                  ↓
第3层 数据范围     权限跟随 OAuth token 对应的 CRM 用户身份：
                  本人/本团队/本部门/全公司 按租户角色配置生效；
                  BI 场景 reportType='data' 时替换为分享者身份查询
                  ↓
第4层 硬性限额     单次 50 条（非聚合）/3000 行（聚合）、
                  20000 字符、分页强制、约3秒数据延时
                  ↓
第5层 Agent 侧降权  Policy: discouraged——WorkBuddy 侧对简单查询意图
                  主动降权 entity.query，强制路由 entity.search，
                  防 Agent 绕过安全链路
```

关键佐证（schema 原文）：*"非 GROUP BY 查询：系统自动走安全链路（XOQL 只用于条件筛选和排序，最终数据通过 entity.search 获取，自动应用视图权限和数据范围过滤），结果与列表页一致"*。

即：**即使 AI 写出越权条件的 XOQL，行级过滤在数据出口处强制生效，返回结果不可能超出该用户在 CRM 界面的可见范围。** GROUP BY 场景直接执行 XOQL，但只返回聚合统计值（不含明细行），且同样受实体门禁与数据范围约束。

---

## 五、SQL 注入防护分析

| 防线 | 机制 |
|---|---|
| 1. 字段白名单 | 字段名必须来自当前租户 `metadata.entityDescribe` 返回的 apiKey，schema 明令"禁止猜测通用字段、禁止跨实体跨租户复用 apiKey；未知字段校验必须保留"——字段不存在即报错，不存在字段名盲注面 |
| 2. 强类型值规则 | id/数值/时间戳/picklist code 不加引号、文本加单引号、布尔 true/false、日期毫秒时间戳——类型系统约束注入载荷形态 |
| 3. 专用语法解析 | XOQL 由独立解析器编译为查询计划，值作为参数传递而非拼接（这也是它禁止 JOIN/子查询的原因之一：语法面越小，解析器越可证明安全） |
| 4. 结构化模式兜底 | entity-query 支持完全结构化模式（entity+conditions JSON），由系统自动生成 XOQL，AI 可全程不手写 SQL 文本 |
| 5. 权限层兜底 | 即使注入成功构造了恶意条件，第 2/3 层数据范围过滤仍在出口生效，注入的收益被压到"在自己权限内多查了点自己本可见的数据" |

**残余风险评估**：
- 自由文本 q 模式仍是最大的攻击面入口（语法解析器 bug 属于销售易实现质量，外部无法审计，只能信任其 SDL/渗透测试）
- 提示注入可诱导 AI 构造异常 XOQL，但受限于只读语义 + 权限出口过滤，实际风险为"查询性能骚扰"（超长语句已被 20000 字符上限拦截）而非数据越权
- `custom-api` 是另一个值得注意的面：它能调用租户自定义 REST API（含 POST 等写操作），依赖 CRM 侧对"当前用户身份"的校验，且默认 execute=false、支持 dryRun——企业自建连接器时应把 custom-api 类工具列为审计重点

---

## 六、对企业自建连接器的安全设计启示（直接可抄）

1. **不要给 AI 直接暴露 SQL**：默认结构化 JSON 条件入口，DSL 只作高级兜底，并在工具描述中写明 discouraged 路由规则（neo-crm 同款策略）
2. **DSL 要"小语法"**：白名单关键字、禁 JOIN/子查询/SELECT *、语句长度硬限、字段名走元数据校验——语法面与攻击面成正比
3. **权限在数据出口强制**：无论上游怎么构造查询，行级过滤在返回前统一生效（"与列表页一致"原则）
4. **聚合与明细分离**：聚合查询只回统计值；明细查询强制走安全链路并限额
5. **写操作类工具默认关执行**：execute=false 默认 + dryRun 影响评估 + 不可逆动作强确认
6. **租户/实体门禁前置**：canView 校验放在语法解析之前，快速失败

---

## 七、验证方式说明

本文全部结论来自：① 当前会话 neo-crm MCP 工具 schema 原文（entity-query/bi-dataQuery/custom-api 等，2026-11-03 拉取）；② 销售易 API 手册 V1.2.9 PDF（SOQL V1 章节）；③ 工具内置 Policy 声明。**未对销售易生产环境做任何主动注入测试**（未经授权的注入测试本身违规）；如需深度验证，建议通过销售易官方安全渠道（SRC）或商务约定的渗透测试窗口进行。
