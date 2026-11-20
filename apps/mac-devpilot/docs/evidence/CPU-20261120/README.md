# MacDevPilot CPU 审计 · 2026-11-20

## 修复结果

本轮已完成审计中发现的五条可修复路径。

1. 配置监视器按已验证的配置字节缓存 YAML、执行摘要和信任 JSON 解析，外部替换仍会触发重新验证。50 条服务配置的隔离监视器平均 CPU 从 2.07–2.21% 降至 0.043%。
2. Smart Break 将普通系统通知合并到 100 ms 的可取消刷新窗口，显示器拓扑、睡眠和会话边界仍立即采样。
3. 菜单和设置窗口中的 Smart Break 倒计时只在实际窗口可见时订阅控制器发布，隐藏的保留视图不再每秒重绘。
4. `ProcessExecutor` 用 `Process.terminationHandler` 等待拒绝 SIGTERM 的子进程退出，移除原来的 50 ms 周期检查。
5. `lsof` 在 macOS 上将 IPv4 地址作为 IPv6 协议字段返回时，解析器现在接受经过数值校验的地址。受管运行时隔离验收恢复通过。

最终源码验证包括 Core 527/527、Smart Break 原生夹具、受管运行时隔离生命周期和 Release 构建。修复候选 App 的未打开菜单 10 分钟采样平均 CPU 为 0.05%，未出现 20% 以上上升沿。该样本先于最后的 lsof 兼容性修复和状态栏初值修正；最后构建的关闭菜单后 10 分钟采样因隔离 LLDB 驱动失败未形成有效 CSV，保留为未完成的运行验收项。

**历史安装版在本轮日常使用状态下平均占用单核 1.15%。** 审计随后在 50 条禁用 tmux 配方的隔离配置监视器中复现 2.07–2.21% 的后台成本并完成修复。产品空闲目标为平均 CPU <2%。[产品指标](../../../../../docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md)

## 当前进程与历史修复

macOS 26.6.2、arm64。运行进程 PID 84456 的可执行路径由 lsof 核对，安装文件 SHA-256 为 `64aded361df7c241575b4572040862fb2fe96f15d71f3f9e52790d57e2c084f2`，与源码修复 `f1c771c` 的安装交付记录一致。审计时仓库 HEAD 为 `f34ccd7`。CPU 按进程累计 CPU 时间增量除以单调时钟间隔计算，100% 代表一个核心。当前样本覆盖主进程；观察期间没有主动操作 App，也没有将窗口可见性设为实验变量。[安装记录](../../../../../.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/research/delivery.json)

| 样本 | 时长 | 平均 CPU | 短间隔峰值 |
| --- | ---: | ---: | ---: |
| 修复候选 Release，未打开菜单，50 条合成配置 | 600.04 秒 | 0.05% | 6.38% |
| 修复前安装版，971 个采样间隔 | 180.15 秒 | 1.15% | 13.26% |
| 同一修复版，此前控制为从未打开菜单 | 600.03 秒 | 1.08% | 18.49% |
| 同一修复版，此前控制为菜单显示后关闭、面板保留 | 600.11 秒 | 0.87% | 23.81% |
| 修复前有效复现窗口 | 60.13 秒 | 10.06% | 100.12% |

当前样本 p95 为 6.11%，没有达到 20% 的采样间隔。采样器每次休眠约 150 ms，系统 CPU 计时精度约 10 ms，短峰读数有量化误差。修复前样本约每 2.22 秒出现一次上升沿；两轮历史 10 分钟与本轮均未重现该模式。另行对当前进程采集的 5 秒调用栈观察到了 YAML 解码和配置读取，短栈样本只用于确认代码路径。[本轮 CSV](live.csv) · [本轮统计](live.json) · [历史受控实验](../../../../../.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/verification.md)

## 已复现 · 未变配置的后台解析

App 启动时创建独立的 watchConfiguration 任务。每轮休眠两秒后 reload，先调用 repository.load，对配置做读取、摘要、解码、构建快照和信任记录核对。随后 apply 为显示可信状态调用 trustedServiceIDs，后者经 requireCurrent 再次调用 load。正常可读配置因此在同一轮被完整解析两次。上次修复抑制了相同值引起的界面刷新，这两次解析仍会发生。[App 启动入口](../../../Apps/MacDevPilot/MacDevPilotApp.swift) · [监视器和 apply](../../../Packages/DevPilotCore/Sources/DevPilotCore/ServiceCatalogModel.swift) · [配置与信任读取](../../../Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift)

**隔离测量。** 探针链接本机当前构建目录的 Release DevPilotCore、Yams、CYaml，使用唯一临时目录和偏好域，调用生产 ConfigRepository 和 ServiceCatalogModel。所有服务均禁用，运行时使用模型默认的模拟不可用实现。先初始化配置并预热，再运行实际 watchConfiguration 约 40 秒，取消并等到任务结束，按探针整个进程的 CPU 时间计算。期间没有服务探测、窗口或用户输入。

| 静态配置 | 墙钟秒 | CPU 秒 | 平均 CPU |
| --- | ---: | ---: | ---: |
| 2 条简单 Colima 定义 | 40.02 | 0.0629 | 0.16% |
| 200 条简单 Colima 定义 | 40.18 | 0.7938 | 1.98% |
| 50 条产品 tmux 配方，第一次 | 41.53 | 0.9184 | 2.21% |
| 50 条产品 tmux 配方，独立重跑 | 40.63 | 0.8423 | 2.07% |

另以静态 Colima 配置连续调用完整 model.reload，两组独立重复测得 2 条定义每轮 2.49–2.73 ms CPU、50 条为 13.46–13.79 ms、200 条为 47.77–48.52 ms。每组的重复数分别为 30、30、15。这是进程 CPU 时间，随配置规模和复杂度变化。安装版与隔离进程的数据不能直接相加。

复验 50 条的步骤为：生成 50 个独立 ID，通过 ServiceCatalogRecipes.tmux(id:workingDirectory:) 建立产品默认配方；用 initializeIfMissing 写入新的测试目录；创建指向该目录的模型，执行 load、reload；记录 clock() 和 systemUptime，启动 watchConfiguration，40 秒后取消、等待退出，再读两项计数。全程确认模型可读、服务数为 50。

配置重复解析已修复。回归覆盖配置不动、外部原子替换、配置损坏、授权文件单独撤销以及操作前的重新核验。缓存只复用已验证字节对应的结果，外部变更和信任撤销仍会重新读取并生效。

## 其余周期工作与边界

| 路径 | 审查结论 |
| --- | --- |
| 服务菜单、设置、Ports 页 | 服务菜单只在可见且位于服务页时探测，每批最多 4 项。Ports 页的定时刷新间隔为 5–60 秒，隐藏时取消。受管服务在主动探测时也可能检查监听端口。可见菜单中每项完成后仍会发布观察结果；大量活跃服务时的界面及子进程成本尚未压测。[服务菜单](../../../Apps/MacDevPilot/ServiceMenuView.swift) · [Ports 页](../../../Apps/MacDevPilot/PortsView.swift) |
| Smart Break 和原生浮窗 | 启用时每秒更新计时，状态栏图标对相同暂停状态去重。普通系统通知进入 100 ms 合并窗口，显示器拓扑、睡眠和会话状态仍立即刷新。菜单和设置的保留视图只在可见时订阅倒计时。禁用会取消计时并移除监听。[控制器](../../../Apps/MacDevPilot/SmartBreakController.swift) · [系统观察器](../../../Apps/MacDevPilot/SmartBreakDetectors.swift) · [视图订阅](../../../Apps/MacDevPilot/SmartBreakViews.swift) |
| 进程执行、Runner 和管道 | 标准输出走 DispatchIO；Runner 用有截止时间的阻塞 poll。进程拒绝 SIGTERM 并超过宽限期后，监督任务等待 `Process.terminationHandler`，不再每 50 ms 轮询。Runner 通信仍受截止时间和取消约束。[进程清理](../../../Packages/DevPilotCore/Sources/DevPilotCore/ProcessExecutor.swift) · [Runner 通信](../../../Packages/DevPilotCore/Sources/DevPilotCore/ManagedRunnerTransport.swift) |

本轮运行目录、存储、端口、执行器和 Smart Break 定向测试，6 个套件、85 项通过。受管服务夹具的 IPv4-mapped IPv6 `lsof` 解析缺陷已修复，完整隔离生命周期现已通过。审计没有修改用户服务配置。本轮未在 Intel Mac、睡眠唤醒、多显示器热插拔或长时间保持服务菜单可见时做整机 CPU 验收；主进程采样也不包含 lsof、tmux 等短命子进程 CPU。
