# MacDevPilot 空闲 CPU 修复验证 — 2026-11-20

本轮无条件发布修复已通过本机 Release 空闲实测，包含菜单面板创建、显示、关闭后保留的状态。
整个 Trellis 任务仍为 **in_progress**：AC7 中受管服务原生 harness 有独立的端口扫描验收缺口，未将其标为通过。

## 实际运行结果

目标为新安装的通用 Release，PID 84456，macOS 26.6.2 / Apple Silicon。每段以累计进程 CPU 时间增量除以单调时钟间隔，约0.15秒分辨率；100%表示占用一个核心。ps CPU时间有10ms量化，短峰值应按这一精度理解。度量整个进程，因而可作为主线程成本上界。

| 状态 | 有效时长 | CPU平均 | CPU峰值 | RSS初始→最终 | RSS峰值 | ≥45%样本 |
| --- | --- | --- | --- | --- | --- | --- |
| 从未打开菜单 | 600.03s | 1.080% | 18.49% | 48.64→43.98 MiB | 54.22 MiB | 0 |
| 菜单已创建、显示并关闭 | 600.11s | 0.873% | 23.81% | 39.11→43.59 MiB | 61.61 MiB | 0 |

第二段只有一次≥20%的短峰，没有旧版约2.2秒的高峰模式。RSS有分配/回收波动，但没有持续单调增长；这两段十分钟不证明三天运行的内存行为。SmartBreak保持 enabled=true，workIntervalMinutes=60；未为测试改变其设置。正式两段均未附加调试器或运行构建。

窗口证据：release-unopened-windows.txt 只有 NSStatusBarWindow；release-menu-shown.txt 观察到面板 isVisible=true；release-menu-retained.txt / release-all-closed.txt 确认 MenuBarExtraWindow 保留且不可见，设置窗口也已隐藏。打开/关闭按用户委托选用交接中的 LLDB 方法，调试器分离并确认进程运行，等待超过60秒后开始第二段。

原 PID974 有效复现样本为60.13s，平均10.06%、峰值100.12%、≥20%上升沿间隔中位数2.22s。该短复现窗口没有单独控制或完整记录同机负载，也与正式验收时长不同，故不声明严格同条件benchmark；正式修复验收单独进行。baseline-clean/resumed以及附加调试器的baseline数据已标记无效，不能用于宣称低CPU。

## 修改与验证

- ServiceCatalogPreferences.swift：完整解码后，仅赋值发生变化的 values/revision/error。缺失载荷保持可写默认值；损坏/未来载荷保留并只读。
- ServiceCatalogModel.swift：无变化错误/信任集合不重发；visibleServices 捕获只读感知的偏好快照，排序比较器保持原样。revision变化的失效处理分支与修复前基线4a7ee26逐字一致，信任查询及async守卫保留。
- ServiceCatalogStorageTests.swift / ServiceCatalogModelTests.swift：零发布、完整map、损坏恢复/移除、顺序稳定、同revision信任变化、隔离目录中的真实两秒watcher外部编辑。

| 检查 | 结果 | 证据 |
| --- | --- | --- |
| 修复前回归 | 35 tests，14预期问题，exit1 | research/red-tests.txt |
| 修复后定向测试 | 35/35 PASS | research/green-tests.txt |
| Core完整测试，warnings-as-errors | 525/525、49 suites PASS | research/core-tests.txt |
| 独立全范围审查、严格Swift格式、SPM编译 | PASS | research/check-report.json |
| 通用Release构建、嵌入Runner和签名 | PASS | research/release-build.txt、research/delivery.json |
| 原生设置、Ports、SmartBreak harness | PASS | research/native-settings.json、native-ports.json、native-smart-break.json |
| 受管服务harness及一次重试 | FAIL，执行提交前拒绝 | research/native-managed-diagnosis.md |

Debug库首次重建的额外warnings-as-errors参数与Yams已有suppress-warnings参数冲突。按正常Xcode构建命令重建通过；本项目Core的SPM warnings-as-errors与四文件严格格式独立通过。未添加编译告警抑制或修改依赖。

## 独立缺口与状态边界

受管harness的实际断点字段为 scope=allVisible、isStale=false、status=partial、issues=[malformedRecord]；requireFreePorts因此拒绝，submitted=false、host exit1。确切记录/格式兼容问题尚未解决；扫描完整性守卫未放宽。该harness不创建本轮修改的catalog/preference类，相关driver/parser代码未改，不能归因于本轮修复，也不能标为基础设施PASS。AC7保留PARTIAL，任务不归档。

相邻审计在 research/independent-publisher-audit.md：LoginItem、PortsPreferences、旧dashboard没有发现隐藏菜单下的独立周期入口；SmartBreak有每秒发布，当前未扩大修复范围。ForEach排序变化不代表服务ID改变或行必然销毁，原交接中过强的因果措辞已在设计/spec中纠正。

## 安装与只读边界

旧App已保留私有回滚副本，路径与新旧二进制哈希见 research/delivery.json。新App与Runner为arm64/x86_64通用构建；本轮真实运行只覆盖Apple Silicon。重启前确认autoStart opt-in数量为0。未执行真实服务start/stop、修改信任、注册/变更登录项或写config.yaml；外部编辑测试仅使用临时夹具。

research/final-state.json 确认 config.yaml、service-trust.json、服务显示偏好哈希与安装前相同。只操作了明确目标App生命周期和测试自有资源。原始CPU CSV、统计JSON、窗口诊断、RED/GREEN、失败路径均保留，可重新核算。

源码/spec提交：`f1c771cd2074b3696515d25c0660927a50311e5f`。原始工具日志保留原始字节与SHA256；任务局部.gitattributes仅排除这些日志的行尾空白检查，源码和文档继续使用正常检查。
