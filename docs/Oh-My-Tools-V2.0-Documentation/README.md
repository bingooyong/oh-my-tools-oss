# Oh My Tools V2.0 --- 完整产品工程文档包

-   文档版本：V2.0-DOCS-1.0
-   日期：2026-11-13
-   产品定位：macOS 原生 AI Developer Workbench
-   状态：规划基线，待本地仓库审计和评审

## 1. 目标

本资料包指导 Oh My Tools 从菜单栏本地工具集合演进为 AI
开发工作环境控制中心，覆盖产品规划、总体 PRD、架构设计、9 个新增模块
PRD/SDD、统一数据模型、配置与扩展、安全、UI/Stitch、测试验收、Trellis
DAG 和 Codex 执行提示词。

本包是规划资料，不是当前仓库的代码审计报告，也不代表任何模块已经实现或通过验收。

## 2. 规划范围

### 已有能力（用户在对话中确认已完成，仍需 WP0 核验）

-   Colima 状态与启停
-   dsh / tmux 服务生命周期
-   本地端口管理
-   Smart Break 智能休息

### 新增规划模块

1.  AI Agent 管理中心
2.  Git Worktree 管理
3.  Project Workspace
4.  Docker / Container 管理
5.  Developer Environment Doctor
6.  GitLab 集成
7.  Log Center
8.  TLS / PKI Inspector
9.  CLI + MCP Agent Bridge

## 3. 文档目录

-   `docs/00-总纲/01-产品总体规划.md`
-   `docs/00-总纲/02-总体PRD.md`
-   `docs/00-总纲/03-版本路线图.md`
-   `docs/01-架构/01-总体技术架构SDD.md`
-   `docs/01-架构/02-ADR技术决策.md`
-   `docs/01-架构/03-领域模型与事件契约.md`
-   `docs/01-架构/04-配置与扩展机制.md`
-   `docs/01-架构/05-安全与隐私设计.md`
-   `docs/02-模块PRD-SDD/01-Agent管理中心.md`
-   `docs/02-模块PRD-SDD/02-Git-Worktree管理.md`
-   `docs/02-模块PRD-SDD/03-Project-Workspace.md`
-   `docs/02-模块PRD-SDD/04-Container管理.md`
-   `docs/02-模块PRD-SDD/05-Environment-Doctor.md`
-   `docs/02-模块PRD-SDD/06-GitLab集成.md`
-   `docs/02-模块PRD-SDD/07-Log-Center.md`
-   `docs/02-模块PRD-SDD/08-TLS-PKI-Inspector.md`
-   `docs/02-模块PRD-SDD/09-CLI-MCP-Bridge.md`
-   `docs/03-设计/01-UI-UX设计规范.md`
-   `docs/03-设计/02-Google-Stitch设计提示词.md`
-   `docs/04-质量/01-测试策略与验收门禁.md`
-   `docs/04-质量/02-发布与运行保障.md`
-   `docs/05-执行/01-Trellis任务DAG.md`
-   `docs/05-执行/02-Codex总执行提示词.md`
-   `docs/06-参考/01-开源项目与技术参考.md`

## 4. 阅读顺序

产品负责人：总体规划 → 总体 PRD → 路线图。 架构师：总体架构 → ADR →
领域模型 → 安全设计。 设计师：UI/UX → Stitch 提示词。 开发 Agent：WP0
审计 → Trellis DAG → Codex 总提示词。 测试人员：测试策略 →
各模块验收标准。

## 5. 重要前置约束

-   本次公开访问 `https://github.com/bingooyong/oh-my-tools` 返回
    404。可能是仓库私有、地址变化或访问限制；本资料不声称已读取仓库源码。
-   实施前必须执行 WP0 本地仓库审计，确认当前目录结构、Swift/Xcode
    版本、最低 macOS 版本、架构支持、现有功能实现、配置机制和测试框架。
-   若现有工程与建议冲突，优先保留已验证的现有架构，通过 ADR
    记录差异；不得为套用文档而大规模重写。
-   所有状态必须区分 confirmed / inferred / unknown。
-   任何破坏性操作必须确认；MCP 默认只读。
-   所有结论以真实构建、测试和运行证据验收。

## 6. 文档维护规则

每份文档需维护版本、状态（Draft/Reviewed/Approved/Implemented/Accepted）、负责人、关联模块、变更记录和证据链接。未核实事实标记
UNKNOWN，不得补猜。

## 7. 补充的详细 SDD 与追溯资料

-   `docs/00-总纲/04-需求追溯矩阵.md`
-   `docs/01-架构/06-模块间接口契约.md`
-   `docs/02-模块SDD/01-Agent-Center-SDD.md`
-   `docs/02-模块SDD/02-Worktree-SDD.md`
-   `docs/02-模块SDD/03-Project-Workspace-SDD.md`
-   `docs/02-模块SDD/04-Container-SDD.md`
-   `docs/02-模块SDD/05-Doctor-SDD.md`
-   `docs/02-模块SDD/06-GitLab-SDD.md`
-   `docs/02-模块SDD/07-Log-Center-SDD.md`
-   `docs/02-模块SDD/08-TLS-PKI-SDD.md`
-   `docs/02-模块SDD/09-CLI-MCP-SDD.md`
-   `docs/04-质量/03-端到端验收场景.md`

以上补充资料将模块级需求与具体接口、状态机、流程、错误模型和测试用例进一步拆开，便于分别分配给不同
Trellis Work Package。
