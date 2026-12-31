# WP0 现状审计与回归基线

- Status: planning / proposed backlog; not authorized for implementation
- Release: V2.0
- Parent: [11-14-oh-my-tools-v2-plan](../11-14-oh-my-tools-v2-plan/prd.md)

## Goal

核验当前 native 工程、旧功能证据和工具链；区分源码存在、历史验收与本轮新证据。

## Evidence and source

- [01-产品总体规划.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/00-总纲/01-产品总体规划.md)
- [01-Trellis任务DAG.md](../../../docs/Oh-My-Tools-V2.0-Documentation/docs/05-执行/01-Trellis任务DAG.md)

当前实现事实见父任务 `research/repository-baseline.md`；源文档是规划建议，不是已完成证据。

## Dependencies

无；首个候选任务。

依赖是执行与契约成熟的顺序，不由 Trellis 父子关系自动保证。WP6 先完成抽象容器接口，WP7 再实接；不得为此形成双向依赖。

## In scope

- 更新只读仓库/工具链报告与依赖版本矩阵
- 梳理 Colima/dsh/Ports/Smart Break 回归用例和未关闭硬件门禁
- 记录生产 App/配置不参与测试的隔离方案

## Acceptance criteria

- WP0-AC1: 源码与 Xcode/SPM target 一致
- WP0-AC2: 列出 macOS14/Intel/VoiceOver/物理信号未验证项
- WP0-AC3: 真实工具版本核验不读取业务日志或凭证
- WP0-AC4: 执行已实现且隔离的 Core 基线；失败/无法运行如实登记

- WP0-AC5: 记录冷启动与稳定空闲 soak、Smart Break/可见性配置、CPU/内存/线程/FD/子进程及版本；83% 未复现仍保留 OPEN，不能以本次短时采样关闭。

- 门禁：Q-001, Q-015, Q-016。必须为适用项提供新证据；未执行项保持 NOT_RUN/BLOCKED。
- 追溯：RTM-012
- V2.0–V2.3 的阶段验收/本地候选门禁由 WP2/WP5/WP8/WP10 持有；WP13/WP14 为最终 V2.4 汇总。每阶段门禁验证累计前置工作包，远端发布单独授权。

## Out of scope

本轮仅规划，不运行本任务实现。未经后续明确授权，不操作生产App/服务、发布、安装或新增依赖；不引入任意动态插件、自动升级、远端写入、私钥导出或自动强制清理。

## Resource acceptance

Q-016 按[资源验收方案](../../../docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md)执行；本工作包须证明所属刷新、并发、取消、内存与保留边界，不能用短时低占用关闭历史 CPU 异常。

## Readiness and next review

本文件是分阶段 backlog。开始前刷新仓库与官方版本行为证据，完成本阶段未决技术 ADR、精确预算及测试资源方案，收敛本阶段 PRD/设计/步骤，再向用户展示最终计划。只有后续批准该阶段最新计划后才能 `task.py start`。未来阶段不得因父规划获批自动启动。
