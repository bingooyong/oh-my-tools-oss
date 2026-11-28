# CRM 连接器调研材料包

> 打包时间：2026-11-03 | 打包人：WorkBuddy 调研任务
> 主题：销售易 CRM 连接器调研 + 企业自建 CRM 连接器对接 WorkBuddy 方案

## 材料清单

| # | 文件/目录 | 说明 | 来源 |
|---|---|---|---|
| 00 | `00-工具清单与接口关系说明.md` | neo-crm MCP 全部 146 个工具分类清单；MCP 工具与销售易 REST API 的关系图解；"WorkBuddy 实际访问哪些接口"的权威回答 | 本次调研整理 |
| 01 | `01-销售易官方连接器插件包-neo-crm/` | 销售易官方连接器插件原件：mcp.json（MCP端点配置）、marketplace.json、plugin.json、SKILL.md（AI 使用总纲 9 原则）、icon.svg | 本机 WorkBuddy 插件缓存 v1.5.0 实拷 |
| 02 | `02-销售易API开发手册-V1.2.9.pdf` | 销售易开放平台 REST API 完整手册（225 页，22 个对象域、146 个子接口、OAuth2 认证、SOQL 查询语法、错误码） | xiaoshouyi.com 官网公开 |
| 03 | `03-WorkBuddy连接器开发文档-官方.html` | WorkBuddy 连接器开发权威文档：mcp.json/connector-meta.json 全字段规范、auth_mode 三模式（无认证/token/server-side OAuth）、动态注册 DCR 与预注册、preAuth、disabledTools、版本兼容表、上架流程 | open.workbuddy.cn 官方 |
| 04 | `04-WorkBuddy用户文档-概览.html` | WorkBuddy 产品概览（Agent 宿主能力面） | workbuddy.cn 官方 |
| 05 | `05-CRM连接器对接WorkBuddy方案.md` | 最终交付方案：架构四层、认证三档选型、30-40 工具设计、安全六件套、6 周实施路线、7 项风险对策 | 本次调研产出 |
| 06 | `06-SOQL-XOQL与数据安全分析.md` | SOQL/XOQL 与 MCP 查询能力关系、独立 DSL 判定、五层权限防线、SQL 注入防护机制、自建连接器安全设计启示 | 本次调研产出（工具 schema 实证） |
| 07 | `07-MCP服务端认证机制建设方案.md` | **服务端视角**认证方案：三条路线选型（DCR/预注册/API Key）、5 个 OAuth 端点实现与请求响应示例、JWT 校验清单、scope→工具授权映射、威胁对策表、实施路线与验收清单 | 本次调研产出（2026-11-23 官方规范核实） |

## 关键事实速查

1. **销售易官方 MCP 端点**：`https://mcp.xiaoshouyi.com/mcp`（streamableHttp 传输，OAuth 2.0 授权）
2. **WorkBuddy 与 CRM 的唯一通信通道**：MCP 协议。WorkBuddy 不直接调用销售易 REST API；REST 调用发生在销售易自己的 MCP Server 内部
3. **连接器上架规范**：connector-meta.json（source 全局唯一 kebab-case）+ mcp.json（仅一个 server）+ 可选 SKILL.md + 图标；提交 WorkBuddy 审核
4. **认证推荐**：生产用 OAuth server-side（需 WorkBuddy 回调域名加白 *.workbuddy.cn 等）；内测用 token 模式（WorkBuddy ≥ 4.23.0）

## 使用建议

- **想了解 AI 能调用什么** → 看 00
- **想照抄一个连接器结构** → 看 01（5 个文件即为完整插件包）
- **想设计自建 CRM 的工具/字段** → 看 02（对象模型权威来源）
- **想开发上架连接器** → 看 03（官方规范，开发必读）
- **想向管理层汇报** → 看 05（结论先行，含路线图与风险）
- **你是服务端、要提供 MCP 认证** → 看 07（端点实现、Token 设计、工具级授权全覆盖）
