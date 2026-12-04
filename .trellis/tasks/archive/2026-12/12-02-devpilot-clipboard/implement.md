# 剪贴板增强实施计划

本任务交付一个可以独立使用和验收的原生模块。按下表推进，依赖关系由阶段定义。执行结果和待验收项见 [验收记录](verification.md)。

| 阶段 | 依赖 | 交付与通过条件 | 对应需求 |
| --- | --- | --- | --- |
| WP0 平台验证 | 规划评审 | 准备独立 bundle ID、defaults、存储目录及具名 pasteboard。验证权限观察行为、热键冲突返回值、配套窗口焦点及大 payload 读取代价。确认哪些系统信号能覆盖会话暂停。仅在可控制的单独 GUI 会话验证真实系统剪贴板。 | CB-01、CB-02、CB-03、CB-06 |
| WP1 历史策略与本地存储 | WP0 的接口与权限验证结论 | 实现 Core 值类型、按字节去重、按 ID 选择、搜索、固定、保留和容量策略，注入时钟，验证存储事务与故障矩阵。冻结供 App 调用的窄接口。 | CB-02、CB-04、CB-05 |
| WP2 AppKit 采集与生命周期 | WP1 接口冻结 | 实现单一采样器、基线、权限状态、暂停／退出、类型过滤与竞争校验。完成复制回写和安全排除测试。关闭状态和无变化周期的调用计数达标。 | CB-01、CB-02、CB-05、CB-06 |
| WP3 面板、热键和设置 | WP1 接口冻结；核心交互联调依赖 WP2 | 接菜单、设置、搜索面板、键盘与鼠标、固定／删除／转存反馈。验证已有菜单确认和休息遮罩的优先级。一个实施者负责 Xcode 工程及所有原生脚本清单。 | CB-03、CB-04、CB-05、CB-06 |
| WP4 集成与交付 | WP2、WP3 | 运行定向、全量 Core、现有原生回归、构建矩阵、权限与 UI 实机验收和 CPU/RSS 对照。提供本地通用 Release 候选及验收报告。 | CB-01 至 CB-06 |

## WP0 通过标准

- 记录当前 SDK 和实机版本。验证默认关闭路径、`changeCount` 轮询、已允许、询问、禁止和撤销时各调用的实测行为。若权限状态不可判定，优先保留菜单读取已有历史与复制，只在用户显式继续时重试采集。持续出现系统提示或无法安全停止时，该平台采集标记为阻塞。
- 单独跑真实热键注册、冲突、取消和退出测试。若系统差异影响注册，菜单路径仍可操作，复核并记录各系统热键可用状态。验证 Escape、搜索焦点、中文输入法候选期间的 Return，以及关闭面板后的焦点状态。
- 用受控样本验证 type 枚举是否会请求内容、单次超大返回的代价、睡眠／会话信号及时性。超大数据的获取若无法安全约束，回到设计复核读取策略。实测与 PRD 承诺冲突时，先修订相应规划并复审。

## 验收矩阵

| 验收项 | 夹具、或实机步骤 | 通过结果 |
| --- | --- | --- |
| CB-01 | 假板初始含文本。执行关闭启动、启用、暂停、同时写入、恢复、唤醒、退出。分别记录类型与正文调用次数。 | 关闭、暂停和基线不读正文，恢复仅收录后续变化，旧任务回调和重启无多余写入。 |
| CB-02 | 合成受保护标记、前台排除、本机路径、图文／多项、Unicode 及超长文本。读取中途换计数。模拟 DevPilot 自写紧跟外部写入。 | 不合资格的数据无正文读或无上层持久化，依过滤阶段而定。无跨版本拼接、自回写重复或后继外部写入误吞。纯文本按原字节复制。 |
| CB-03 | 原生菜单、真实热键启动和模拟冲突。用两组中文、英文及代码符号样本访问，验证键盘和鼠标；两个自有窗口分别作为原前台和竞争者。 | 稳定选择、焦点、系统剪贴板回写和反馈符合交互契约。Escape 保持板版本不变，复制失败留在面板，VoiceOver 可识别搜索框、条目和操作。 |
| CB-04 | 注入 UTC 时钟，验证 24h／7d／30d 边界，500／50／8 MiB／64 KiB 边界、先内存后磁盘、显式转存、重复及重启。 | 清理、固定、驱逐和两个模式的可见集合确定，磁盘体积受设计限额约束，未授权的内存数据未被迁移。 |
| CB-05 | 临时目录注入只读、所有者不符、符号链接、损坏、未知版本、异常终止和事务失败。验证单删、清理普通历史、清空全部、模式切换。 | 成功结果在重启后保持，失败状态不会误报删除完成，需保留的文件可在显式重置前复核。工件只用合成数据和状态标识。 |
| CB-06 | 同机同 Release 测试启用和关闭，分别在菜单和历史面板均未打开、各打开一次后关闭的状态下测 600 秒。另测贴板每秒更新、反复开关、退出和休息遮罩。 | 达到 PRD 的 CPU/RSS、闲置调用次数指标。无反复高峰指无连续三次接近轮询周期的单核占用 ≥45% 样本簇，剔除外部干扰须留下原数据与判定依据。压力测试后可正常退出，既有配置和休息流程通过回归。 |

自动化使用唯一命名剪贴板或可注入适配器、临时根目录、临时偏好、测试进程。真实系统剪贴板和跨 App 热键的验收需要装有测试 App 的独立 GUI 会话，内容全用合成样本。每个证据注明 commit、App build、系统版本和处理器、命令、起止时间、退出码、结果与环境限制。缺可用 GUI、macOS 14 或某个架构时逐项标记未运行，构建证据仅覆盖编译。发布评审时保留这些限制。

## 命令和交付

下列命令在仓库根执行。剪贴板原生专用 harness 随 WP2/WP3 加入，Core 过滤名与实际 suite 对齐。先运行构建，再运行使用 Debug Core 产物的原生测试。Ports 的输出写入 build 目录，便于保留已提交的历史工件。

```bash
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter Clipboard
apps/mac-devpilot/scripts/verify.sh unit
apps/mac-devpilot/scripts/verify.sh build
python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py
python3 apps/mac-devpilot/scripts/verify-settings-window.py
python3 apps/mac-devpilot/scripts/verify-ports-ui.py --output-dir apps/mac-devpilot/build/evidence/clipboard-ports-native
python3 apps/mac-devpilot/scripts/verify-smart-break.py
apps/mac-devpilot/scripts/verify.sh bundle
apps/mac-devpilot/scripts/build-app.sh --configuration Release --local
python3 .trellis/tasks/11-18-macdevpilot-idle-cpu-loop/research/measure-idle.py "$OWNED_FIXTURE_PID" "$CLIPBOARD_IDLE_CSV" --seconds 600
```

另外检查新增 Swift 文件和 Xcode 构建清单、Swift 6 strict concurrency、改动文件格式与 `git diff --check`。验收 CPU 时避免附加调试器，比对过程只用测试进程并标明可执行路径。预先记录本地候选的可执行摘要和构建产物路径。仓库现有 `verify.sh all` 仍会因其他 DP 套件报告阻塞，本任务以明确列出的检查和验收项为准。

发布前的独立评审核对功能默认关闭、敏感数据拦截、旧配置兼容、故障恢复、数据残留语义和软件签名。需要撤回功能时，先停采并关闭热键与面板，再按用户选择保留或清理剪贴板数据，可独立回退本任务的 App 改动。安装到 `/Applications` 或发布属于后续交付动作。
