# Requirement / planned test traceability

Source IDs完全保留：G来源总体PRD、RTM来源需求追溯矩阵、Q来源测试策略、E2E来源端到端验收场景；源file:line详见 `research/source-requirements.md`。这是计划映射，Test ID是待实现的验收用例ID，不是宣称同名测试已经存在/通过。每个用例必须在归属WP开始前细化fixture、预期/实际、平台和证据记录；具体行为已有子PRD AC。

| Requirement | Observable outcome | Work packages | Planned test ID | Status |
| --- | --- | --- | --- | --- |
| G-001 | 主窗口导航 | WP1, WP2, WP13 | V2-G001 | PLANNED |
| G-002 | 菜单栏两次交互内状态 | WP1, WP2, WP13 | V2-G002 | PLANNED |
| G-003 | 来源/时间/置信度状态 | WP1, WP2, WP3, WP4, WP5, WP6, WP7, WP8, WP9, WP10, WP11, WP13 | V2-G003 | PLANNED |
| G-004 | 参数数组进程执行 | WP2, WP3, WP4, WP5, WP6, WP7, WP13 | V2-G004 | PLANNED |
| G-005 | 统一脱敏日志/通知 | WP2, WP3, WP5, WP8, WP10, WP13 | V2-G005 | PLANNED |
| G-006 | 版本配置迁移/回滚 | WP2, WP6, WP13 | V2-G006 | PLANNED |
| G-007 | Keychain凭证 | WP2, WP9, WP13 | V2-G007 | PLANNED |
| G-008 | 模块独立可用性 | WP2, WP3, WP4, WP6, WP7, WP8, WP9, WP10, WP11, WP13 | V2-G008 | PLANNED |
| G-009 | CLI状态/诊断导出 | WP12, WP13 | V2-G009 | PLANNED |
| G-010 | 只读MCP | WP12, WP13 | V2-G010 | PLANNED |
| RTM-001 | Agent会话发现管理 | WP3, WP5, WP13 | V2-RTM001 | PLANNED |
| RTM-002 | 并行Worktree隔离 | WP4, WP5, WP13 | V2-RTM002 | PLANNED |
| RTM-003 | 项目DAG启停 | WP6, WP7, WP13 | V2-RTM003 | PLANNED |
| RTM-004 | 本地Container管理 | WP7, WP13 | V2-RTM004 | PLANNED |
| RTM-005 | 证据化Doctor报告 | WP8, WP13 | V2-RTM005 | PLANNED |
| RTM-006 | GitLab只读聚合 | WP9, WP13 | V2-RTM006 | PLANNED |
| RTM-007 | 多来源有界日志 | WP10, WP13 | V2-RTM007 | PLANNED |
| RTM-008 | TLS/证书诊断 | WP11, WP13 | V2-RTM008 | PLANNED |
| RTM-009 | CLI/MCP本地查询 | WP12, WP13 | V2-RTM009 | PLANNED |
| RTM-010 | 安全命令执行 | WP1, WP2, WP13 | V2-RTM010 | PLANNED |
| RTM-011 | 凭证保护 | WP1, WP2, WP9, WP13 | V2-RTM011 | PLANNED |
| RTM-012 | 旧功能保持 | WP0, WP1, WP2, WP13, WP14 | V2-RTM012 | PLANNED |
| Q-001 | 旧功能回归 | WP0, WP2, WP13, WP14 | V2-Q001 | PLANNED |
| Q-002 | shell/参数注入安全 | WP1, WP2, WP3, WP4, WP6, WP12, WP13 | V2-Q002 | PLANNED |
| Q-003 | 退出任务/窗口与受管新会话 | WP2, WP3, WP5, WP6, WP7, WP8, WP9, WP10, WP11, WP12, WP13, WP14 | V2-Q003 | PLANNED |
| Q-004 | Worktree删除保护 | WP4, WP5, WP13 | V2-Q004 | PLANNED |
| Q-005 | PID复用安全 | WP1, WP2, WP3, WP5, WP6, WP7, WP8, WP13 | V2-Q005 | PLANNED |
| Q-006 | Secret无泄漏 | WP2, WP3, WP4, WP5, WP6, WP7, WP8, WP9, WP10, WP11, WP12, WP13, WP14 | V2-Q006 | PLANNED |
| Q-007 | Docker危险能力保护 | WP7, WP13 | V2-Q007 | PLANNED |
| Q-008 | GitLab只读/401/403/429/分页 | WP9, WP13 | V2-Q008 | PLANNED |
| Q-009 | 大文件日志内存有界 | WP10, WP13 | V2-Q009 | PLANNED |
| Q-010 | TLS主机名/有效期/信任区分 | WP11, WP13 | V2-Q010 | PLANNED |
| Q-011 | MCP无写/监听且协议stdout | WP12, WP13 | V2-Q011 | PLANNED |
| Q-012 | 迁移备份/失败回滚 | WP1, WP2, WP6, WP13, WP14 | V2-Q012 | PLANNED |
| Q-013 | 权限降级 | WP2, WP3, WP4, WP6, WP7, WP8, WP9, WP10, WP11, WP12, WP13 | V2-Q013 | PLANNED |
| Q-014 | Unknown不显示Healthy | WP1, WP2, WP3, WP5, WP6, WP7, WP8, WP9, WP13 | V2-Q014 | PLANNED |
| Q-015 | 按支持矩阵多架构 | WP0, WP2, WP13, WP14 | V2-Q015 | PLANNED |
| Q-016 | 基线与批准资源预算 | WP0, WP1, WP2, WP3, WP4, WP5, WP6, WP7, WP8, WP9, WP10, WP11, WP12, WP13, WP14 | V2-Q016 | PLANNED |
| E2E-01 | 两个Agent独立Worktree并停止其中一个 | WP3, WP4, WP5, WP13 | V2-E2E01 | PLANNED |
| E2E-02 | 项目依赖失败与只清理本次资源 | WP6, WP7, WP13 | V2-E2E02 | PLANNED |
| E2E-03 | 端口/PID/log/finding脱敏证据链 | WP8, WP10, WP13 | V2-E2E03 | PLANNED |
| E2E-04 | 测试容器生命周期/Stats/端口 | WP7, WP13 | V2-E2E04 | PLANNED |
| E2E-05 | GitLab测试实例分页/限流/鉴权 | WP9, WP13 | V2-E2E05 | PLANNED |
| E2E-06 | 受控TLS多种阶段失败 | WP11, WP13 | V2-E2E06 | PLANNED |
| E2E-07 | stdio MCP只读/越权/超限/退出 | WP12, WP13 | V2-E2E07 | PLANNED |
| E2E-08 | 新任务/网络/tail/窗口退出清理 | WP2, WP3, WP10, WP12, WP13 | V2-E2E08 | PLANNED |

## Evidence policy

全部初始状态PLANNED。源/Mock/历史证据不自动转PASS。禁用功能的相关成功路径N/A并证明不能触发；失败/缺测试NOT_RUN/BLOCKED；适用P0缺证据阻断发布。P1场景按源压力/边界/并发策略追加，不能用这46个ID掩盖P1缺口。真实硬件和生产授权测试范围单列，不能推导扩大权限。
