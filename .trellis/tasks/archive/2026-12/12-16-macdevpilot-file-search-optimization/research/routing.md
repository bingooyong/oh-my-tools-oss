# 文件搜索入口与回车交互调研

## 当前实现证据

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/WorkflowContracts.swift:50-88` 的 `PanelRouter` 只注册 `/find `，而且只在输入位于共享面板起始位置时匹配。当前 `find `、`/find` 和普通文本中的 `find` 都不会进入文件搜索。
- `apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift:53-108` 只是把 `PanelRouter` 的结果映射为 App 层模式，因此在 UI 层重复补规则会造成路由分叉。
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/FileSearch.swift:38-76` 的 `FileSearchQuery.parse` 已经能识别 `find `、`open `、绝对或相对导航文本，但它只在已经进入文件模式后被调用，不能替代面板入口解析。
- `apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift:402-425` 在 `NSTextView` 的 `insertNewline` 中调用 `submit()`，并在 marked text 状态下返回 `false`。`submit()` 和路由入口都再次检查 marked text，保留这条防线是必要的。
- `apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:729-731` 在文件模式中把实时文本传入 `scheduleFileSearch`。因此“输入即搜索”和“回车提交当前结果”应由同一解析结果驱动，避免回车时重新解释前缀。

## 设计结论

新增 Core 级 `FileSearchCommandParser`，返回入口是否命中、去除后的查询、匹配形式和空查询状态。规则按优先级处理 `find `、`/find `、`/find` 后紧跟查询，以及只在字符串开头匹配。普通文本中出现 `find` 不触发。入口由 `PanelRouter` 解析，进入后 `FileSearchQuery.parse` 保留内层 find 的定位语义，保留旧 `/find ` 的文本兼容性。

回车沿用 `doCommandBy insertNewline`，文件模式下提交当前查询。marked text 时不提交，输入法确认后由下一次文本变化触发查询。空查询回车只显示目录选择或设置提示，不构造无边界扫描请求。

## 验收矩阵

| 输入或状态 | 预期 |
| --- | --- |
| `find `、`find report` | 进入文件模式，查询分别为空和 `report` |
| `/find `、`/find report`、`/findreport` | 前两种进入文件模式，第三种保持普通文本 |
| `please find report` | 保持当前模式，文本不被截断 |
| `find` 或 `/find` 按回车 | 仅进入文件模式 |
| 文件模式按回车 | 提交当前查询一次 |
| marked text 按回车 | 不提交，保留 marked text |
| 空查询按回车且没有授权根 | 显示授权目录入口，不启动索引 |
