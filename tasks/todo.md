# Mac DevPilot 任务清单

DP-00、DP-02、DP-03、DP-04 已完成并归档；DP-01 的原生菜单/设置交互待补验，Core 按 ADR-005 独立推进；DP-05 已开始纯 Core 授权/只读切片；下一前置工作为 DP-06、DP-08，完成后再接 DP-05 Runner 生命周期。按依赖执行，不按编号强行排序。

## [DP-00 本机只读基线审计](../.trellis/tasks/archive/2026-11/11-09-dp-00-baseline/implement.md)

前置：无。

- [x] 00.1 采集 OS、架构、Xcode/Swift、工具路径和版本；每条命令独立记录退出码。
- [x] 00.2 只读审阅 dsh package.json 的 dev:web 调用链、pnpm/Node 配置与补丁结构；验证外层双引号中 PWD 提前展开的纯字符串实验。
- [x] 00.3 只读采集 Colima profiles、tmux session 标识和 TCP LISTEN；提交脱敏 baseline 与风险清单。

## [DP-01 Swift 原生工程与构建基建](../.trellis/tasks/11-09-dp-01-native-scaffold/implement.md)

前置：DP-00。

- [x] 01.1 创建 Swift 6/macOS 14 的 Package、App 与 Runner target；固定 App Scheme 为 MacDevPilot。
- [x] 01.2 配置 LSUIElement、Debug/Release、arm64/x86_64 编译和 helper bundle 路径；不引入 XcodeGen 等未授权依赖。
- [x] 01.3 建立本地 verify/doctor/build-app 命令入口、CI 定义和文档入口；注册 Trellis 原生包与规范，绑定规划 ADR。

## [DP-02 领域模型、状态机与配置契约](../.trellis/tasks/archive/2026-11/11-09-dp-02-domain-contracts/implement.md)

前置：DP-01。

- [x] 02.1 定义 ServiceDefinition、ServiceConfiguration、ProbeEvidence、OperationResult、错误域、Adapter/openWeb 协议与 LaunchAuthorization/OwnershipVerdict。
- [x] 02.2 先写完整状态表和 FakeClock 测试，再实现状态归约、同服务 actor single-flight 与 Reconciling。
- [x] 02.3 定义 schemaVersion=1、范围/唯一 ID/token/loopback 校验和信任摘要；核验 Yams 许可证与 Swift 6 兼容版本后精确锁定依赖。

## [DP-03 受控执行器、工具发现与诊断](../.trellis/tasks/archive/2026-11/11-09-dp-03-process-executor/implement.md)

前置：DP-02。

- [x] 03.1 先写路径/参数攻击样例、工具缺失与 GUI PATH 测试，再实现 ToolLocator 与 CommandPolicy。
- [x] 03.2 实现 Process argv、双流持续消费、总量 1 MiB 上限、超时/取消/回收，仅处理持有的子进程。
- [x] 03.3 建立 OperationJournal、日志轮转、敏感键/query/日志内容脱敏及诊断预览模型。

## [DP-04 Colima 多 profile 发现与生命周期](../.trellis/tasks/archive/2026-11/11-09-dp-04-colima-adapter/implement.md)

前置：DP-03。

- [x] 04.1 建立 DP-00 版本对应、脱敏且含坏数据的 list/status fixtures 与 parser。
- [x] 04.2 实现 per-profile 操作锁、start/stop 进度、120s 默认超时与状态复探；动作通过 fake executor 测试。
- [x] 04.3 只读比较目标 Mac list/status 结果和 UI 快照；真实 start/stop 列为另行授权的手工验收。

## [DP-05 Runner、tmux 所有权与 dsh 生命周期](../.trellis/tasks/11-09-dp-05-tmux-dsh/implement.md)

前置：DP-03, DP-06, DP-08。

- [ ] 05.1 实现一次性 LaunchAuthorization 与 App/Runner 原子消费握手、防重放/过期/实例变更测试；建立私有启动记录及按动作所有权判定。
- [ ] 05.2 隔离 socket 验证 tmux 多 argv 直启 helper、精确 session 匹配、端口冲突拒绝与并发单飞。
- [ ] 05.3 实现 loopback 健康探测、日志、stop/restart 与残留/重生判定；App 退出默认保留服务。

## [DP-06 TCP 监听识别与安全终止](../.trellis/tasks/11-09-dp-06-ports-safety/implement.md)

前置：DP-03。

- [ ] 06.1 先完成只读 lsof 结构化解析、IPv4/IPv6/FD 区分、部分可见状态与完整 ProcessIdentity。
- [ ] 06.2 以 fake signal sender 覆盖 PID reuse、UID/path/start-time/port 变化、系统/当前 App/未知进程拒绝。
- [ ] 06.3 在测试创建的进程上验证 TERM、等待、重新扫描、独立 KILL 确认及 respawn；接口接受绑定身份的确认凭据。

## [DP-07 原生菜单栏、设置与安全确认 UI](../.trellis/tasks/11-09-dp-07-swiftui/implement.md)

前置：DP-02, DP-04, DP-05, DP-06, DP-08。

- [ ] 07.1 用 mock 实现服务/Colima/dsh 详情与八画板状态，复核临时 DESIGN 合同与 340/380pt 约束。
- [ ] 07.2 连接 Ports/详情/TERM-KILL 独立确认、受管 Running 的安全 Open Web，以及 Settings 配置导入/预览导出、路径和诊断。
- [ ] 07.3 接入 MainActor ViewModel 与 single-flight scheduler；完成键盘、VoiceOver、多屏焦点、明暗和不越界验证。

## [DP-08 配置存储、备份与安全热加载](../.trellis/tasks/11-09-dp-08-config-repository/implement.md)

前置：DP-02, DP-03。

- [ ] 08.1 将 Yams 映射为严格 Codable schema；校验重复 ID、未知字段/kind、范围、路径/token 和 loopback。
- [ ] 08.2 实现私有目录、验证/备份/原子替换与恢复；建立迁移分派合同（v1 无历史迁移），测试不支持版本只读及迁移备份规则。
- [ ] 08.3 实现热加载/编辑冲突/信任失效、可移植导出与预览模型；Settings 接线交 DP-07，导入导出不带运行态授权且不自动启动。

## [DP-09 隔离集成、故障注入与 P0 验收](../.trellis/tasks/11-09-dp-09-acceptance/implement.md)

前置：DP-04, DP-05, DP-06, DP-07, DP-08。

- [ ] 09.1 完整执行领域/契约/隔离 tmux 与动态端口测试，覆盖交叉并发、失效所有权、IO 压力和配置中断。
- [ ] 09.2 执行原生 UI、多屏键盘/VoiceOver、退出恢复、资源泄漏及硬件标注的性能测量。
- [ ] 09.3 汇总需求→代码行→用例→命令→证据，单列真实 Colima/dsh 授权测试，给出聚合结论。

## [DP-10 本地应用交付与条件发布](../.trellis/tasks/11-09-dp-10-local-delivery/implement.md)

前置：DP-09。

- [ ] 10.1 建立可复现本地 Debug/ad-hoc .app 构建，确认 Runner 打包、版本、许可证与双架构。
- [ ] 10.2 在目标 Mac 验证首次启动、配置、诊断、升级/回滚与退出保留；整理 README 和验收证据。
- [ ] 10.3 条件项：具备证书且获得分发/上传授权后再执行 Developer ID、公证、DMG；未具备时明确 BLOCKED，不伪造签名。
