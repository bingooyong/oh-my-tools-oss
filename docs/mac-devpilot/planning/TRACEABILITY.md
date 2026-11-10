# Mac DevPilot 规划追溯矩阵

来源为原始 PRD/SDD §1.3、§2.1、§7。所有代码路径、用例运行与证据目前均未产生；下表是责任分配，不是 PASS 报告。实际源码 `path:line` 由各实施任务补入工程 docs/TRACEABILITY.md，DP-09 做全量核对。

## 需求与用户故事

| 需求 | 范围 | 任务 | 门禁 | 用户故事/验证 |
| --- | --- | --- | --- | --- |
| F-001 | P0 | DP-01、DP-07 | G-01、G-11 | US-01；T-UX-01 |
| F-002 | P0 | DP-03、DP-04 | G-02、G-09 | US-01；T-COL-01..03 |
| F-003 | P0 | DP-04 | G-02、G-09 | US-02；T-COL-04；X-COL-01 |
| F-004 | P0 | DP-05 | G-03、G-05、G-10 | US-03/04/08；T-DSH-01/02/04/05/07；X-UI-02 |
| F-005 | P0 | DP-05、DP-06 | G-02、G-04、G-09 | US-05；T-DSH-03/06 |
| F-006 | P0 | DP-06、DP-07 | G-06、G-07、G-11 | US-06；T-PORT-01 |
| F-007 | P0 | DP-06、DP-07 | G-06、G-07 | US-06；T-PORT-02..04 |
| F-008 | P0 | DP-02、DP-08、DP-07 | G-03、G-08 | US-07 已知类型部分；T-CONF-01/02；X-CONF-04 |
| F-009 | P0 | DP-03、DP-05、DP-07 | G-09、G-12 | US-02/04；X-LOG-01 |
| F-010 | P0 基础 / P1 登录项 | DP-03、DP-07、DP-08 | G-09、G-10、G-11 | GUI PATH/基础刷新必需；登录项默认关闭 |
| F-011 | P1 | 后续任务 | 沿用 G-03/G-08 | US-07 通用 command/模板部分不在 P0 |
| F-012 | P2 | 后续任务 | 待扩展 | 依赖图/批量场景 |
| F-013 | P2 | 后续任务 | 待扩展 | Compose/Redis/Postgres |
| F-014 | P2 | 后续任务 | 待扩展 | 快捷键/通知/CLI |

## 原始核心用例（18 项）

| Case | 预期 | 责任任务 | Gate |
| --- | --- | --- | --- |
| T-COL-01 | 未安装 → NotInstalled | DP-04 | G-09 |
| T-COL-02 | 多 profiles 独立显示/操作 | DP-04 | G-02 |
| T-COL-03 | 非法 JSON → Unknown | DP-02、DP-04 | G-02 |
| T-COL-04 | start=0 但未运行不报 Running | DP-04 | G-02 |
| T-DSH-01 | 目录或 patch 缺失阻断 | DP-05 | G-09 |
| T-DSH-02 | session 有/port 无：宽限后失败 | DP-02、DP-05 | G-02 |
| T-DSH-03 | 外部占用不启动/接管/Kill | DP-05、DP-06 | G-04 |
| T-DSH-04 | 未知同名会话保留 | DP-05 | G-05 |
| T-DSH-05 | 10 次 Start 至多一实例 | DP-02、DP-05 | G-05 |
| T-DSH-06 | HTTP 500 → Unhealthy | DP-02、DP-05 | G-09 |
| T-DSH-07 | Quit 保留服务 | DP-05、DP-07 | G-10 |
| T-PORT-01 | IPv4/IPv6、同 PID 多端口 | DP-06 | G-06 |
| T-PORT-02 | PID reuse 拒绝信号 | DP-06 | G-06 |
| T-PORT-03 | TERM 后重生明确显示 | DP-06 | G-06 |
| T-PORT-04 | 其他 UID/系统对象拒绝 | DP-06 | G-07 |
| T-CONF-01 | 命令替换作为文本或拒绝 | DP-02、DP-03、DP-08 | G-03 |
| T-CONF-02 | 中断/无效 YAML 保留旧值 | DP-08 | G-08 |
| T-UX-01 | 多屏、边缘、明暗可达 | DP-07 | G-11 |

## 补充负向用例（20 项）

| Case | 预期 | 责任任务 | Gate |
| --- | --- | --- | --- |
| X-COL-01 | stop=0 但仍 running，不显示停止 | DP-04 | G-02 |
| X-OP-01 | start/stop/restart 交叉并发、取消、陈旧结果 | DP-02、DP-05 | G-05 |
| X-TMUX-01 | 精确 session 与前缀歧义、旧 owner、Runner 指纹变化 | DP-05 | G-05 |
| X-ARGV-01 | 恶意路径/参数经过 tmux/Runner 仍无 Shell 执行 | DP-03、DP-05 | G-03 |
| X-IO-01 | 双流大量输出、1 MiB 截断、超时回收无死锁 | DP-03 | G-09 |
| X-PORT-01 | lsof 畸形/部分结果、权限不足不冒充空列表 | DP-06 | G-07 |
| X-KILL-01 | TERM 后 PID reuse、取消 KILL、禁用 force、确认失效 | DP-06、DP-07 | G-06 |
| X-CONF-01 | 重复 YAML 键/serviceID、非法范围、未知 kind/version/字段 | DP-02、DP-08 | G-08 |
| X-CONF-02 | 符号链接/原子替换失败/外部编辑冲突 | DP-08 | G-08 |
| X-CONF-03 | 配置安全开关降级拒绝、热更新不自动执行/改变在途目标 | DP-08、DP-05 | G-08、G-10 |
| X-HTTP-01 | 404/500/timeout、非 loopback 重定向、DNS 变化、超大响应 | DP-05 | G-09 |
| X-LOG-01 | 合成 token/cookie/env/query 脱敏与导出预览 | DP-03、DP-09 | G-12 |
| X-REC-01 | 崩溃恢复只读协调、不重放启动 | DP-02、DP-05 | G-10 |
| X-UI-01 | 托管端口优先 Stop Service、VoiceOver/键盘、无同步 IO | DP-06、DP-07 | G-11 |
| X-ISO-01 | 测试只操作独立 socket/动态端口/自有进程 | DP-05、DP-06、DP-09 | G-04、G-07、G-12 |

| X-CONF-04 | 可移植导出无敏感/运行态材料；v1 基线与迁移备份/恢复合同 | DP-02、DP-08、DP-07 | G-08 |
| X-AUTH-01 | 一次性授权防重放、过期、配置替换、旧 App 实例拒绝 | DP-02、DP-05 | G-03、G-05 |
| X-OWN-01 | Running/Stop 必要证据区别；无 port 受管 Runner、脱离后代分别处理 | DP-05、DP-06 | G-02、G-05 |
| X-UI-02 | 受管 Running Open Web 正确 URL；非法/外部/不健康零 opener 调用 | DP-02、DP-07 | G-09、G-11 |
| X-PROTECT-01 | PID<=1/自身/不同 UID/系统路径/未知身份拒绝，普通测试 helper 可验证 | DP-06 | G-06、G-07 |

## P0 门禁（12 项）

命令列为计划入口摘要，完整 argv/工作目录由执行时保存；不能直接将摘要当执行证据。

| Gate | 需求 | 责任任务 | 方法 | 计划命令入口 |
| --- | --- | --- | --- | --- |
| G-01 | F-001 / 原生构建 | DP-01、DP-10 | Debug/Release × arm64/x86_64；Swift 6 并发 | xcodebuild build |
| G-02 | F-002..F-005 | DP-02、DP-04、DP-05 | Domain/Adapter fixtures；独立状态证据 | swift test --filter Domain / Colima / Tmux |
| G-03 | F-004、F-008 | DP-03、DP-05、DP-08 | 特殊字符、路径、变量与 tmux 边界负向 | swift test --filter ProcessExecutor；隔离 tmux suite |
| G-04 | F-005 | DP-05、DP-06 | fake 3080 + 动态端口外部替身存活 | verify.sh integration --suite tmux |
| G-05 | F-004 | DP-02、DP-05 | 单飞、外来 session、精确匹配、无 kill-server | swift test --filter Tmux；隔离 tmux suite |
| G-06 | F-007 | DP-06 | 变化指纹零信号、TERM/KILL 独立确认、respawn | swift test --filter SafeTerminator；隔离 ports suite |
| G-07 | F-006、F-007 | DP-06 | 当前 App/不同 UID/系统/无权限拒绝 | fake identity/signal tests + 源码检查 |
| G-08 | F-008 | DP-02、DP-08 | 坏 YAML、未知版本、缺失、备份、热更新 | swift test --filter ConfigSchema / ConfigRepository |
| G-09 | F-002..F-005、F-009 | DP-03、DP-04、DP-05 | 缺失 CLI/路径、非零/超时/404/500 | Core + Adapter + Integration fault suites |
| G-10 | US-08 / 生命周期 | DP-02、DP-05、DP-07 | Quit 保留、重启不启动；真实服务另行授权 | 隔离生命周期/UI；授权实机清单 |
| G-11 | F-001、F-006、F-007 | DP-07 | MainActor 无同步 CLI；操作态/键盘/VoiceOver | xcodebuild test UITests + Accessibility Inspector |
| G-12 | 全部 P0 | DP-00、DP-09 | 完整证据元数据与脱敏；无空 PASS | 证据索引审查 + 各命令真实退出码 |

## 平台与非功能覆盖

- macOS 14+、Swift 6、arm64/x86_64：DP-01/DP-09/DP-10；实际可运行系统/硬件不足则相应项 BLOCKED。
- 首屏 p95 <250ms：DP-07/09，XCUITest + os_signpost；从点击菜单栏到缓存可见，记录样本量与 p95。
- 100 listener 扫描 p95 <2s：DP-06/09，fixture 与目标机分别报告，不能互相替代。
- 空闲 CPU <2%、10min 稳态内存 <120MB：DP-09，记录硬件/OS、窗口可见性和采样方法。
- 日志有界、无误杀、配置恢复：DP-03/06/08/09，压力与负向测试；安全拒绝 signal 调用为零。
- 真实 Colima/dsh start/stop：DP-09 单列手工证据及授权；隔离通过不能冒充真实工作区验证。

## 实现路径归属

App/Views → DP-01/07；Core Domain/Contracts → DP-02；Infrastructure 执行/日志 → DP-03；Adapters/Colima → DP-04；Runner/Adapters/Tmux → DP-05；PortInspector/Security → DP-06；ConfigRepository → DP-08；Tests/evidence → 各任务及 DP-09；scripts/build/package/README → DP-10。
实际根为 `apps/mac-devpilot/`，本轮不存在这些实现文件，不提供虚构源码行号。
