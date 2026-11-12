# ADR-008：Ports共享监听证据、外部服务路由与确认终止

- 日期：2026-11-10
- 状态：拟定，供最终规划审阅；未进入实现
- 任务：`.trellis/tasks/archive/2026-11/11-10-devpilot-ports/`
- 来源：用户提供的Oh-My-Tools-Ports-PRD-SDD-V1.0及两份本地/平台研究

## 问题

来源草案未审计本地源码，示例包含不存在的ServiceRegistry、重复ProcessIdentity、`ServiceAdapter.stop()`及不完整lsof字段；dsh仍是经核验的外部会话。直接照抄会制造第二套身份/状态与绕过既有Stop流程。原DP-06已经拥有通用安全终止责任，需要同一实现服务两个需求来源。

## 决定

1. **增量原生模块**：Swift6/macOS14+；新增服务/端口页，共用一个inventory和已有工具执行、精确身份读取、私有日志能力。没有registry框架或新依赖。
2. **保留已有类型**：ProcessIdentity非可空安全字段保持，局部元数据单独建模；原PortListener/PortInspection Codable不变，由新PortSocketObservation/PortScanSnapshot承载FD及族/状态metadata，scan结果保留transport/parse/coverage三维。
3. **当前可见范围**：lsof候选显式p/c/u/f/t/P/n/T/0和LISTEN；实际字段语法/空退出先用隔离fixture验证。成功不等于看到所有系统进程，错误不等于无监听，缓存不授权信号。
4. **关联与所有权分离**：经实时proof关联dsh可走既有DshLifecycleManaging Stop，显示外部核验；不叫DevPilot管理，不以port/session/HTTP推断。普通扫描用无副作用核验，不调用prepareStop生成proof。
5. **单一安全终止owner**：复用DP-06，对当前用户可核验且非保护目标发送一次正PID SIGTERM。确认绑定全部监听端点、精确身份/action/policy/expiry，发送前重验，拒绝服务/代理候选兜底和批量kill。结果分别报告退出与重新占用。
6. **默认只读**：用户明确选择普通进程默认只读；enableTermination=false，设置开启后每次仍需确认。现有服务卡片启停按原流程，不受此普通进程开关影响。
7. **force按能力拒绝**：allowForceKill=false。当前研究未建立macOS14公开、可信audit token获取和原子身份绑定signal能力；不使用私有proc常量、group信号或proc_terminate替代。能力没过门禁时保持不可用，即使配置为true。独立二次确认不是身份保证。
8. **偏好复用**：端口使用单键devpilot.ports.preferences的Data JSON envelope及内嵌原值备份，沿用UserDefaults注入/保留原则，不修改旧maintenance版本和未接入YAML schema。坏数据/未知版本保留、危险动作关闭；显式恢复先备份。
9. **基础审计在P0**：复用OperationJournal安全写入，扩展typed端口事件；完整append意图失败则零信号，成功后仍需再次fresh核验且最终native check至signal之间无await，结果写失败不重发。未知argv参数值默认隐藏，raw命令和环境不进UI缓存或磁盘。
10. **原生面板确认**：保留最新dirty的同面板overlay/NSButton修复，不新开alert抢走MenuBarExtra的点击。规划只参考合成预览；菜单hit test/键盘/VoiceOver要在fake App实测。

## 范围裁决

源PORT-01～12全纳入一期规划；M1为P0可用路径及必需审计，M2补齐P1收藏/刷新/偏好体验并完成最终验收。容器映射/UDP/通用Runner/远端发布后续处理。条件性force成功路径未通过不能叫全功能V1.0门禁PASS；正常结束的可交付验收应明列其能力范围。

## 依赖与后果

PORT-00/01由父任务提供，PORT-02/03建立合同/扫描，PORT-04/05并行详情和服务关联，PORT-08持久策略先于DP-06；安全完成后PORT-07完整接线，再09验收/10交付。新建8个独立子任务，原DP-06保持原父归属并作为跨任务依赖。原通用DP-05/08仍未完成，此决策不补签其产品门禁。

普通POSIX TERM仍有check-to-signal竞态；多次身份重验降低风险而非原子保证。未来如果OS公开的identity-bound signal获证实，应在DP-06单一边界增强，不在View或服务adapter加入旁路。

## 证据

- [本地审计](../../../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/research/repository-audit.md)
- [macOS平台研究](../../../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/research/macos-listener-identity.md)
- [需求与用户决策](../../../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md)
- [统一技术合同](../../../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/design.md)
- [16项门禁](../../../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/acceptance.md)

本ADR是规划产物，不是平台测试或已实现保证。

冻结合同：[research/contracts.md](../../../../.trellis/tasks/archive/2026-11/11-10-devpilot-ports/research/contracts.md)明确DTO/consumer map、偏好/备份、完整write非断电durable、服务路由审计及G09a/G09b的PASS/N/A规则。所有其他Ports必需gate未PASS均不得进入本地交付；旧原产品Runner/YAML缺项另计。
