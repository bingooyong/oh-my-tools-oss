# Research: V2.1 视觉证据与快捷键复核

- Query: 核对继续验收前仍可处理的非端口差异、捕获状态与来源，以及已安装应用的快捷键证据。
- Scope: internal
- Date: 2026-12-15

## Findings

1. **C06 缺少真实焦点状态。** ZIP 中 `vectors/C06-Search.svg` 的搜索字段为 x20、y74、596 × 40 pt，外围另有 x18、y72、600 × 44 pt 描边。生产字段的约束在 `ClipboardPanel.swift:207–210`，真实打开会设键窗口和第一响应者（264–267）。而 `V21ClipboardFixtures.swift:49–64` 仅设搜索文字，`ClipboardPanel.swift:233–246、1525–1535` 将内容移入未成为键窗口的宿主。C06 应补采真实键窗口和 field editor，检查获得焦点、输入和 Esc。历史离屏差图只能说明已有截图缺该状态。
2. **55 条图号登记需要与复验批次对齐。** `screens.csv` 的 55 张实际截图和 55 张对照图均可打开，均链接 `ui-v21-continuation/final-acceptance/visual-r3`。与 `ui-v21-current-audit/visual` 逐张比较 RGB，C02、C04、S03 已变。后者有 55 条 `review-pending`、零夹具失败及三张补图，独立人工复核仍记录 53 个生产状态和 2 个预览存在偏差。当前验收报告引用两个历史批次，应将新复验的逐状态链接、人工判定和来源收据一起更新。
3. **手工输入清单无法证明新工作树的捕获来源。** 在本次继续修改前，`ui-v21-current-audit/provenance.json` 所列 39 个文件已有 10 个摘要变化。视觉脚本在 `verify-ui-v21.py:32–120` 实际复制素材、打包生成入口、暂存 Swift 文件并链接现有 Debug 静态库。手工清单没有绑定这些链接库、生成入口、完整资源及每张输出。新增的 `BundledToolbox.swift` 也已进入编译源码枚举。复捕时按暂存/链接输入、原设计与输出作来源绑定，独立保留真实窗口互动验收。
4. **11 项侧栏是 V2.1 设计基线。** 现行生产在 `MacDevPilotApp.swift:192–209` 注入内置工具箱，`SettingsWindowController.swift:453–468、755–761` 由此增加侧栏和外观跳转。 `V21SettingsFixtures.swift:33–44` 的普通设置夹具缺这项注入。应保留 11 项参考对照的基线说明，当前安装候选的新增状态可由独立工具箱证据补充。已记录的 M06 五项菜单会遮挡计时环左侧，`SmartBreakViews.swift:916–928、1489–1497` 处理显示和按键选择，Escape 后触发按钮回焦仍待前台验证。
5. **Command-Grave 的安装与注册已验，完整投递待验。** 只读检查 `/Applications/MacDevPilot.app` 为 0.1.7（8），观察到 PID 2264 和相同可执行映射，SHA-256 `1c1fded9996f487ee9bd2e62562f20cd048f68a9b55ee1bd84fa52a6f231f65d` 与 `clipboard-command-grave/installation.json` 一致。该收据保存的是安装时 PID 60990。`recorder-check.json` 验证窗口局部事件、真实 Carbon 注册及独立偏好重载。Carbon 两进程试验验证占用与释放，48 项脚本报告将回调标为应用目标定向合成事件。当前 `CGPreflightPostEventAccess()` 和 `AXIsProcessTrusted()` 均返回 false。
6. **直接文件键的跨应用顺序仍是独立缺口。** `NativeAlfredHarness.swift:440–454` 用替身回调覆盖模式切换，1146–1299 用前台应用验证剪贴板和命令面板的三层窗序。该窗序块未调用直接文件键，生产路由见 `MacDevPilotApp.swift:308–311`。可在同一隔离测试中添加真实文件模式的定向回调断言。相应结果仍需与实体组合键、系统菜单锚点和实际辅助功能验收分别登记。

## 继续实施后的复验

- C06 已改用真实生产键窗口和 field editor，捕获前断言焦点、查询及编辑器。最终图片仍有蓝色外描边差异。
- 直接文件快捷入口的跨应用窗序、空查询、编辑焦点、输入和 Esc 返回已加入原生 Alfred 回归，三个原始归档下共 199 条断言通过。
- S02/S12 已加入受扫描新鲜度、范围及过滤策略约束的监听事实和未核验归属显示。12 项 Ports 模型检查及 Settings 精确端口往返通过。
- S07/S08 已精修双栏及卡片，桌宠改用自有单一滚动容器。共享 gutter 定义迁入共用外观文件，独立 Pet Market、Settings 和 Visual 编译入口通过。
- 截图脚本持久化原始清单及来源收据。最终重拍 55 态与 3 补图，输入稳定、夹具失败和尺寸错误为 0。逐图登记已指向 `ui-v21-resume/visual-final`。
- 新增 Settings 焦点时序，三次串行诊断及最终源码复测通过。此前三次失败仍保留，根因尚未确认。代码与视觉复核及全部命令收据见任务验收报告和 `ui-v21-resume/final-review/report.md`。

## Caveats / Not Found

- 初始 Findings 为只读调查时的状态。上节记录后续实施及隔离前台复验。证据目录均相对于 `apps/mac-devpilot/build/evidence/`。显示平台和实体输入设备继续按任务验收报告登记待测状态。
- 依据为设计任务书 §5.1、§5.6、§5.8、§6.2，`.trellis/spec/mac-devpilot/native/index.md`、`alfred-assistant.md` 及当前工作树和存档。安装核对对象是本地候选，其打包来源记录为 `77d8024` 且 `sourceDirty=true`。
