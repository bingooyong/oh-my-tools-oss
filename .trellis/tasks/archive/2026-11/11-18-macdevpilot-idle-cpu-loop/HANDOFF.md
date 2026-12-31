# 交接文档 — MacDevPilot 空闲 CPU 循环排查

> 交接给 Codex 继续排查。任务目录：`.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/`
> 原始交接状态为 planning。**当前状态：in_progress，Core 修复与 Release 安装已完成，最新验证见 §10。** 相关 spec：`.trellis/spec/mac-devpilot/native/service-catalog.md` §3a。

---

## 1. 一句话结论

MacDevPilot 空闲时占用主线程 CPU，根因是**每 2 秒的配置轮询无条件重发布 `@Published` 状态**（含一个瞬时"空偏好"中间态），导致被 SwiftUI `MenuBarExtra` **保留**的面板每帧重新测量整棵视图树并重建观察依赖。

**同一二进制**的新实例在菜单面板从未打开过时完全空闲（CPU 0.0–1.6%，RSS 31 MB）；一旦菜单面板被创建过（哪怕已关闭），缺陷即刻武装。

---

## 2. 复现步骤（Codex 可直接执行）

```bash
# 1) 确认当前实例是否已"武装"（有 MenuBarExtraWindow = 面板曾被创建）
#    关键：MenuBarExtraWindow 存在且 isVisible=false，就是触发条件
# 2) 观察 CPU 突发
python3 - <<'PY'
import subprocess, time
PID = "<app-pid>"
def cpu_s(v):
    p=v.split(':'); return sum(float(x)*(60**i) for i,x in enumerate(reversed(p)))
prev=None; t0=time.time()
while time.time()-t0 < 60:
    r=subprocess.run(['/bin/ps','-p',PID,'-o','time='],capture_output=True,text=True).stdout.strip()
    n=time.time()
    if prev and r:
        print(f"{n-t0:7.2f} {(cpu_s(r)-prev[1])/(n-prev[0])*100:6.1f}")
    if r: prev=(n,cpu_s(r))
    time.sleep(0.15)
PY
```

**预期**：突发间隔中位数 **2.2 秒**（实测 2.22s），峰值 45–85%。

**关键验证点**：
- 突发周期 ≈ 2s ⇒ 指向 `ServiceCatalogModel.watchConfiguration()`
- 面板窗口存在 ⇒ 指向 retained `MenuBarExtra` 面板
- 若把 `watchConfiguration()` 的 sleep 改长，突发周期应变长 ⇒ 确认因果

---

## 3. 实测证据

### 3.1 缺陷实例 vs 正常实例（同一二进制）

| | 缺陷实例 | 正常实例 |
|---|---|---|
| PID | 33003（跑了 2d23h） | 86239 / 886 / 974（全新启动） |
| CPU | 90–99% 持续 | 0.0–1.6% |
| RSS | 235 MB（`MALLOC_SMALL` 391 MB） | 31 MB |
| `MenuBarExtraWindow` | **存在** | 974 存在（缺陷已武装）；从未开过菜单的实例不存在 |
| 累积 CPU | 1635 分钟 / 71 小时 | — |

### 3.2 主线程 profile（`sample 33003 8`）

4182 个主线程采样**全部**落在：

```
NSDisplayCycleObserverInvoke
  → __NSWindowGetDisplayCycleObserverForLayout_block_invoke
    → -[NSWindow layoutIfNeeded]
      → -[NSView _layoutSubtreeWithOldSize:]
        → +[NSAnimationContext runAnimationGroup:]
          → ViewGraphRootValueUpdater.render(interval:updateDisplayList:targetTimestamp:)
            → StaticBody.updateValue()
              → ObservationCenter.invalidate → ObservationGraphMutation.cancel()
                → ObservationTracking.cancel() → ObservationRegistrar.Context.cancel()
                  → Set<AnyKeyPath> remove → AnyKeyPath.hash   ← 191+113 采样
```

热点分布：

| 采样数 | 帧 | 含义 |
|---|---|---|
| 1703 | `MenuBarExtraLayout.sizeThatFits` | 菜单面板内容树每帧全量重测 |
| 1720 | `NSHostingView.updateConstraints` → `updateWindowContentSizeExtremaIfNecessary()` → `minSize()` | 每帧重算窗口内容尺寸极值 |
| 1175 | `ObservationCenter.invalidate` → `ObservationGraphMutation.cancel()` | 观察依赖被**重建**（不是重绘） |
| 191+113 | `AnyKeyPath.hash`（`Set<AnyKeyPath>` 移除） | 依赖集合规模大，重建代价高 |

**读法**：这是**视图图重建**，不是慢路径。SwiftUI 认为输入变了，于是重算 body、重建观察依赖。

### 3.3 排除项（隔离复现全部 0.0% CPU）

| 复现 | 结构 | CPU |
|---|---|---|
| A | 隐藏 `NSWindow` + `NSHostingView` 含 indeterminate `ProgressView` | 0.0% |
| B | 同上 + `MenuWindowVisibility` 式 occlusion 读取 + segmented `Picker` + `ScrollView`/`LazyVStack` | 0.0% |
| C | 真实 `NSStatusItem` 面板，`menuWillOpen` 建面板后 `orderOut` | 0.0% |

⇒ 转圈动画、occlusion 读取、保留面板**单独都不是**充分条件；必须叠加"模型发布了变化的状态"。

### 3.4 触发条件确证

在实例 974 上实测到 `MenuBarExtraWindow<AnyView> size=(370.0, 516.0) vis=false` ——
面板**曾被创建**并保留，与 `ServiceMenuView.swift:262-263` 注释一致：

> MenuBarExtra can retain its SwiftUI content after ordering its window out.

### 3.5 隐藏设置窗口无效

对可见的 800×712 设置窗口 `orderOut` 后 CPU 仍 ~75–80% ⇒ 排除设置窗口，锁定菜单面板。

---

## 4. 根因链（已逐环确证）

```
ServiceCatalogModel.watchConfiguration()            每 2 秒
  └─ reload()
       ├─ uiPreferences.reload()
       │    └─ values = [:]          ← ① 瞬时空偏好态被发布（订阅者可见）
       │    └─ values = envelope      ← ② 真实值再发布一次
       └─ apply(state)
            └─ errorMessage = ...     ← ③ 值未变也赋值 → objectWillChange
            └─ trustedServiceIDs = .. ← ④ 同上
```

**① 为何致命**：`ServiceCatalogModel.init` 把偏好变化转发给自身：

```swift
preferenceSubscription = preferences.objectWillChange.sink { [weak self] _ in
  self?.objectWillChange.send()
}
```

于是「空偏好」被模型转发给 SwiftUI。而 `visibleServices` 是计算属性，按偏好排序：

```swift
public var visibleServices: [ServiceDefinition] {
  services.filter { preference(for: $0.id).visible }.sorted { ... }
}
```

**② 顺序会翻转**（用户机器真实偏好实测）：

| 偏好状态 | `visibleServices` 顺序 |
|---|---|
| 真实偏好 | `[colima.default, mineru.webui, dsh.web]` |
| 瞬时 `[:]` | `[colima.default, dsh.web, mineru.webui]` |

`dsh.web` 真实 `sortIndex: 1`，瞬时态回落默认 `0` ⇒ 顺序变。

`ServiceMenuView.swift:145-153` 用 `ForEach(model.visibleServices)` 且 Divider 依赖 `model.visibleServices.last?.id`
⇒ `ForEach` 身份失配 ⇒ 行被销毁重建 ⇒ 尺寸变化 ⇒ `minSize()` 变化 ⇒
⇒ `updateWindowContentSizeExtremaIfNecessary` 再触发 ⇒ **每帧自持循环**。

**③④ 使无变化轮询也必然发布** ⇒ 每次轮询都点燃一轮重建。

> Swift 语义已实测确证：`@Published` 对**值相同**的赋值同样触发 `objectWillChange`；
> 且 `values = [:]` 期间订阅者能观察到空 map。

---

## 5. 待 Codex 做的事

### 5.1 先写失败测试（当前代码必须失败）

| 文件 | 断言 |
|---|---|
| `Packages/DevPilotCore/Tests/DevPilotCoreTests/ServiceCatalogStorageTests.swift` | 无变化 reload：完整 map **恰好发布一次**；订阅者**从未**观察到空 `values` |
| `Packages/DevPilotCore/Tests/DevPilotCoreTests/ServiceCatalogModelTests.swift` | 无变化 `apply`：模型 `objectWillChange` **零次** |
| 同上 | `visibleServices` 在无变化 reload 前后顺序一致；偏好瞬时缺失时顺序也不变 |
| 同上 | 外部改 `config.yaml` 后 `configuration`/`revision` 仍更新（防过度修复） |

测试夹具已确认隔离：`ServiceCatalogStorageTests` 用独立 `UserDefaults` suite；`ServiceCatalogModelTests` 用 `FileManager.default.temporaryDirectory`。**不得触碰真实 `~/Library/Application Support/MacDevPilot`。**

### 5.2 再改实现（三处，均在 `DevPilotCore`）

1. `ServiceCatalogPreferences.swift:67-86` `reload()` —— 先解码后赋值，**只发布一次完整 map**；
   空 map 仅保留给真正不可用路径（对象缺失 / 载荷损坏）。
2. `ServiceCatalogModel.swift:348-377` `apply(_:)` —— 对 `errorMessage`(367)、`trustedServiceIDs`(375) 加 `!=` 判断。
   `changed` 分支**一行都不要动**（revision 变化仍须清 `refreshes`/`observations`/`operationMessages`、
   仍须 `runtime.updateConfiguration(_:)`、仍须作废待确认停止提案）。
3. `ServiceCatalogModel.swift:52-61` `visibleServices` —— 每次求值**快照化**偏好 map，
   保证一次求值内不会看到两个不同的偏好 map；比较器语义不变
   （favorite → sortIndex → `localizedStandardCompare(name)` → `id` 兜底）。

设计细节见 `design.md` §2，步骤与验证命令见 `implement.md`。

### 5.3 必须做的实测验收（单元测试替代不了）

单元测试无法证明空闲 CPU 修复，因为**症状只在菜单面板被打开过一次后才出现**。

```bash
bash apps/mac-devpilot/scripts/build-app.sh --configuration Release
# 安装前先备份 /Applications/MacDevPilot.app（按 HANDOFF.md 既有回滚做法）
# 启动后静置 ≥10 分钟，记录 CPU 与 RSS 趋势
# 再：打开一次菜单面板 → 关闭 → 继续静置 ≥10 分钟，记录 CPU 与 RSS 趋势
# 同时确认：外部改 config.yaml 后菜单在一个轮询周期内更新
```

判定：两种状态下主线程 CPU 均应低且平稳；RSS 不应随时间增长。

> **只读约束**：整个验证过程不得 start/stop 任何服务、不得改信任、不得改登录项、不得写 `config.yaml`。

### 5.4 Codex 需要独立复核的判断

1. `apply(_:)` 的 `changed` 分支是否真的**必须**在每次 revision 变化时执行（我的判断：要）。
2. `visibleServices` 快照化是否会破坏 `ServiceMenuView` 中按 `.last?.id` 决定 Divider 的逻辑（我的判断：不会，顺序只会更稳定）。
3. 是否还存在**第三条**触发路径（例如 `ServiceDashboardModel` / `PortsViewModel` 也有无条件 `@Published` 赋值）。
   —— `grep -rn "@Published" Packages/DevPilotCore/Sources/DevPilotCore/` 可自行枚举；
   `LoginItemModel`、`PortsPreferences`、`MaintenancePreferences`、`ServiceDashboardModel` 都值得同样审一遍。
4. 面板**保留**是否应改为显式释放（超出本任务范围，spec 已记为 out-of-scope；若 Codex 认为该修，请拆独立子任务）。

---

## 6. 关键文件与行号

| 文件 | 行 | 内容 |
|---|---|---|
| `Packages/DevPilotCore/.../ServiceCatalogPreferences.swift` | 67-86 | `reload()` —— `values = [:]`(70)、`values = envelope`(80) |
| 同上 | 42-44 | `values` / `revision` / `error` 三个 `@Published` |
| 同上 | 62-65 | `preference(for:)` —— `values[serviceID] ?? 默认` |
| `Packages/DevPilotCore/.../ServiceCatalogModel.swift` | 110-116 | `watchConfiguration()` —— 2 秒轮询 |
| 同上 | 99-107 | `reload()` |
| 同上 | 348-377 | `apply(_:)` —— `errorMessage`(367)、`trustedServiceIDs`(375) |
| 同上 | 52-61 | `visibleServices` —— 排序计算属性 |
| 同上 | 47-49 | `preferenceSubscription` —— 转发偏好变化 |
| `Apps/MacDevPilot/ServiceMenuView.swift` | 145-153 | `ForEach(model.visibleServices)` + Divider 依赖 `.last?.id` |
| 同上 | 262-263 | MenuBarExtra 保留内容的注释 |
| 同上 | 264-317 | `MenuWindowVisibility` |

---

## 7. 复现/诊断工具箱（本次实测有效）

```bash
# 主线程采样（看子树，不看叶子）
sample <pid> 8

# 读取运行时窗口列表（判断面板是否已创建）
lldb -p <pid> -b \
  -o "expr -l swift -- import AppKit" \
  -o "expr -l swift -- { var l: [String] = []; for w in NSApp.windows { l.append(\"\\(type(of: w)) size=\\(w.frame.size) vis=\\(w.isVisible)\") }; try? l.joined(separator: \"\\n\").write(toFile: \"/tmp/win.txt\", atomically: true, encoding: .utf8) }()" \
  -o "detach" -o "quit"
# → 读 /tmp/win.txt

# 频率测量（lldb 断点 + ignore count）
lldb -p <pid> -b \
  -o "br set -n '<mangled>' -i 60" \
  -o "script import time; t0=time.time()" \
  -o "continue" \
  -o "script print('ELAPSED', time.time()-t0)" \
  -o "detach" -o "quit"
```

**lldb 使用注意**（本次踩过的坑）：
- `expr -l swift --` 每次求值**不保留** `let` 绑定；需要跨表达式时改用 `script` 里的 `tb.EvaluateExpression(...)`，或写成单表达式。
- `expr -l objc++ --` 需显式强转 `(id)`；`[(id)x method]` 形式最稳。
- Swift `String` 结果用 `GetSummary()` 取不到，要写文件或用 `GetValue()`。
- `Mirror` 反射拿到的 `@Published` 存的是 `Published<...>` 包装，取真值要再下钻 `subject`/`value`。

---

## 8. 现状说明（交接时实测）

- 应用当前实例 **PID 974**（启动于 Fri Nov 20 08:40:23，运行 2h01m，累积 CPU 7m18s，RSS 35 MB）。
  - **已稳定复现**：CPU 突发间隔中位数 **2.31s**（实测 20 次 rise edge，间隔 2.08–2.46s），峰值 **84.6%**；
    `ps %cpu` 均值 0.6–10.6%（取决于采样窗口是否覆盖突发）。
  - 窗口列表：`NSStatusBarWindow(34,30) vis=true` + **`MenuBarExtraWindow<AnyView>(370,516) vis=false`**
    —— 面板**被创建过并保留**，即缺陷已武装。
  - RSS 33→35 MB 基本稳定，说明本实例的内存增长远慢于跑了 3 天的 PID 33003（235 MB）。
- 曾观测到缺陷实例 **PID 886**（运行 17h59m，累积 CPU 118 分钟，RSS 峰值 144 MB）——期间我曾用 lldb 打开/关闭菜单面板做对照实验，很可能是它触发了缺陷。
- 早前的 **PID 33003**：运行 2d23h，CPU 持续 90–99%，RSS 235 MB。
- 三个隔离复现程序（spinner / occlusion / 保留面板）均已删除，不留残留。

**Codex 开始前建议**：
1. 先在 PID 974 上记录基线（窗口列表 + 2.3s 周期突发 + RSS 趋势），确认缺陷仍武装。
2. 若要更干净的对照：另起一个**从未打开过菜单面板**的实例，应观察到 CPU ~0%，以此反证"面板被创建过"是武装条件。
3. 修复后必须回到**面板曾被创建过**的状态验证 —— 这正是单元测试覆盖不到的部分。

---

## 9. 相关产物

| 文件 | 内容 |
|---|---|
| `.trellis/tasks/11-18-macdevpilot-idle-cpu-loop/prd.md` | 需求 R1–R7、验收标准 AC1–AC7 |
| `.../design.md` | 三处修复的技术设计、取舍、回滚 |
| `.../implement.md` | 实施清单、验证命令、风险点 |
| `.../research/cpu-loop-evidence.md` | 完整实测证据（含负结果） |
| `.../implement.jsonl` / `check.jsonl` | 子代理上下文清单 |
| `.trellis/spec/mac-devpilot/native/service-catalog.md` §3a | **已写入**空闲发布契约（7 段式） |
| `.trellis/spec/guides/cross-layer-thinking-guide.md` | 已加"可观察发布者"与"空闲 CPU 诊断"两份清单 |


## 10. Codex continuation — 2026-11-20 (runtime acceptance in progress)

The original nine sections remain historical source evidence. Reviewed design/implement supersede
“unchanged map exactly once” with zero notifications from all observable fields, and do not infer
ForEach identity loss from reorder. Tests use $values.dropFirst for emitted maps.

Two Core product files plus their focused tests are implemented. RED: 35 tests, 14 issues, exit 1.
GREEN: 35 tests/2 suites; full Core: 525 tests/49 suites, warnings-as-errors, exit 0.
Independent check and scoped strict formatting pass; revision-changed apply branch unchanged.
Universal Release and signature validation pass, installed with private rollback recorded in
research/delivery.json. auto-start opt-ins=0; config/trust/service preference hashes unchanged.
Native settings, Ports and SmartBreak harnesses pass. Managed runtime harness and one retry fail
before execution submission with start-fixture.python-queryFailed; cause not confirmed and
not classified as infrastructure PASS or a CPU-fix regression.

Valid old-PID running baseline: 60.13s, CPU mean 10.06%, peak 100.12%, rise median 2.22s.
Earlier baseline-clean was invalid because target remained T after LLDB detach; baseline-resumed
started while paused; baseline-974 overlapped debugger instrumentation. Their JSONs are marked
invalid_for_idle_acceptance. The current sampler rejects stopped targets.

New PID 84456 has only NSStatusBarWindow before menu creation. Two ≥600s windows are required.
Do not claim retained-panel acceptance until opening/closing that real menu and recording CPU/RSS.
SmartBreak enabled=True/workIntervalMinutes=60; it remains a separate periodic publisher.
User delegated tool choice after CUA twice refused even authorized access. Use the discussed LLDB
method only to invoke the existing status-bar button/open/close menu; no service/trust/login/config
actions. Detach, verify running state, settle, then sample without debugger/builds.


### §10 最终补充

两段600秒Release实测已通过：CPU平均1.080%（未开菜单）与0.873%（保留面板关闭），没有≥45%样本。配置/信任/服务偏好哈希全程相同。完整结果见 verification.md 与 research/acceptance.json。AC1–AC6 PASS；AC7因全局端口扫描partial/malformedRecord仍PARTIAL，任务保持in_progress，不归档。三天内存增长没有被这20分钟试验覆盖。
