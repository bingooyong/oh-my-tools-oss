# 工作流、网关与文件设置基线

源为 main `379a639` 和开工时共享工作树，两个分配的 Swift 文件开工前均无差异。已打开 S03、S04、S06、S14、S15 五张 PNG，并解析配对 SVG 的尺寸、布局和文本。使用 V2.1 令牌与 HTML 复核视图层级。S03 内容尺寸 1472×860，S04/S06 为 1280×800，诊断提案为 1600×880。所有坐标都以业务窗口内容为准，外层阴影及交通灯由宿主处理。

| 核对项 | 旧入口、状态与副作用 | 新入口 | 回归与证据 |
| --- | --- | --- | --- |
| F-A01 | `MacDevPilotApp` 用 `WorkflowSettingsView`、`GatewaySettingsView`、`FileSearchSettingsView` 进入三个设置页 | 同名入口，工作流占满右侧布局 | 设置导航、深链接和现有根 AX ID |
| F-K02 | `AlfredCommandCoordinator` 独立检查 `workflowEnabled`、`fileSearchEnabled`，长关键词匹配和文件允许列表仍由协调器控制 | 工作流工具菜单和文件页主开关 | NativeAlfredHarness 的命令路由、目录与生命周期 |
| F-K03 | `WorkflowSettingsView` 的微工具说明、预设试运行和 `GatewaySettingsView` 的翻译配置分别调用已有工作台 | 工具菜单展开现有说明与预设，网关第二页签配置 `yd` | 内置工具和翻译测试及原生合成输入 |
| F-K05 | 两个 RecorderRow 负责录制、Esc、失焦、默认值、冲突展示和损坏配置恢复 | 工作流工具和文件页继续可达，根负责全局汇总 | 记录原 AX ID，检查重复注册、取消及恢复 |
| F-W01 | `WorkflowEditorWorkspaceView.librarySidebar` 调用 `createBlank`、`cloneBuiltIn`、`importWorkflowFile`、`exportSelectedWorkflow`，查询使用工作流名称、关键词和来源。独立窗口与内嵌共享 `WorkflowEditorStore` | 244 pt 左栏含三档筛选与底部动作 | NativeAlfredHarness 原归档导入，切窗检查每 ID 草稿与选中项 |
| F-W02 | `documentHeader` 绑定名称和启用，`duplicateSelected` 保持新身份，`showingDeleteConfirm` 触发删除和撤销会话授权。导入元数据由模型保持 | 54 pt 标题栏、信息弹层和工作流更多菜单 | ID、源版本、作者、主页、完整 SHA-256、计数、删除确认 |
| F-W03 | `WorkflowNodeInspectorView` 以 `store.selectedNode` 绑定节点类型、来源和版本、关键词、参数要求、空格分隔、候选标题与说明。密码、UUID、通知另有既有说明与字段 | 310 pt 独立滚动检查器，窄窗可恢复覆盖层 | 关键词和未兼容节点双状态，参数保存重开、检查选中节点与 AX ID |
| F-W04 | `WorkflowGraphCanvasView` 通过 `selectNode`、`moveNode`、`addNode`、`toggleConnectMode`、`autoLayoutSelected` 和检查器调用 `connect`、`normalizeEdge`、`removeEdge`、`deleteSelectedNode`，工程基线无画布撤销管理 | 画布、端口、工具条及检查器动作，缩放仅影响显示 | 原 3 节点 2 连线样例，验证两端、重连、条件边、保存后的拓扑 |
| F-W05 | `compiledEntries` 和 `validateForPublish` 区分入口、输出、安全与兼容问题，旧检查器通过 `mutateSelectedNode` 更换支持类型 | 未兼容选中态、兼容诊断、定位和替换菜单 | 导入后显示原始来源与边，验证不兼容入口不能授权或运行 |
| F-W06 | `saveSelected` 和 `discardSelected` 管理脏值；试运行要求保存、启用、入口可运行且空闲，原 `requestTest` 和授权确认负责本次会话。结果和复制由原回调维护 | 标题栏放弃和保存，底部测试条、诊断展开及结果 | NativeAlfredHarness 试运行、密码候选、取消、撤销、导入冲突和持久化 |
| F-G01 | `GatewaySettingsView.saveAll` 经 `saveGatewayConfiguration` 校验 HTTPS 等配置，再按显式刷新意图调用 `testGatewayAndRefreshModels`。模型选择、私网 IP、SSE、清空对话及密钥清理均有真实绑定 | S04 模型连接页、连接状态和会话动作，底栏保存 | NativeAlfredHarness 合成密钥，空地址、信任分类、端点切换及保存不联网 |
| F-G02 | 两组字段共享原 `saveAll`，调用时同时传配置与已有凭据输入。原 Youdao 启用、AppKey、AppSecret 通过该入口持久化允许的配置元信息并写入会话内存凭据 | 有道翻译页保留同一提交与清理动作；换页保持草稿 | 合成密钥与两页切换，双 Provider 配置和清理语义 |
| F-G03 | `SessionGatewayCredentials.values` 持有网关及有道凭据。 `clearGatewayCredentials` 取消模型查询、清空对话、移除全体凭据及候选模型并广播草稿清理。系统休眠、屏幕休眠、用户会话失活由 `MacDevPilotApp` 触发 `clearSession`；退出终止内存寿命。 `clearBotConversation` 不清除密钥 | 页签共享会话文案，凭据保持 SecureField，顶层离开页面和广播照旧清理草稿 | 原生合成会话生命周期断言，检查偏好只写元信息 |
| F-G04 | 生产调用点仅有原手工 @bot、模型发现及翻译。服务与端口维护视图没有结构化诊断请求、附带信息筛选、人工发送或建议路由 | S14/S15 由根负责隔离预览 | 静态调用点审计；生产视图没有 S14/S15 路由与执行链 |
| F-X01 | `FileSearchSettingsView` 的真实操作是授权目录打开面板、重建、撤销、损坏恢复和系统权限跳转，`rootStates` 提供目录与扫描状态。索引递归由模型约束，不提供独立 Include Subfolders 偏好 | S06 搜索范围与右侧本机搜索说明，展示真实根和状态 | 临时目录验证重建、监控、撤销、权限负路径、快捷键、配置恢复 |
| F-X02 | 状态、空白、错误、警告与操作反馈来自 draft、编译结果、文件状态和网关协调器 | 三页均使用真实模型，设计提案字样与样例根目录不进入生产 | 搜索样例值与伪操作，检查 SwiftUI AX ID 和合成模型 |
| F-X03 | `WorkflowEditorPopoutController` 调用原 AppKit 窗口，`onDisappear` 关闭独立编辑器并清除候选，原授权与网关操作生命周期在协调器中 | 原窗口入口与共享 Store，独立滚动区域 | 独立窗口关闭、关闭设置和草稿切换回归 |

Review 的其余 F 行属于其他工作分配。合并后的窗口、主题、图像和运行证据由根协调者收口。

## 实现与验收

- SwiftUI 的工作流列表、画布、检查器与试运行区复用单一 `WorkflowEditorStore`。嵌入和独立窗口共享所选工作流、草稿、节点和测试入口。缩放和小地图只读布局坐标。窄窗可收回库与检查器。授权和兼容性详情可在底部展开，工作台、预设、内置微工具和历史在左栏底部工具菜单。
- S04 页签共享表单草稿及原有 `saveAll`。退出页面和协调器密钥清理事件继续清除输入中的密钥。模型测试和选用列表保持原调用。清理反馈使用实际协调器状态。
- S06 使用两个独立分区，目录来自实际授权和索引状态。路径布局可截断并提供完整路径帮助。项目没有单独的子目录开关。目录授权、重建、撤销、系统权限和快捷键恢复仍调用现有操作。
- S14 和 S15 的图片来自 `Tests/VisualV21Harness/V21WorkflowFixtures.swift` 的测试视图，使用虚构网关和服务。样例问题、脱敏字段与说明均为静态文本。
- macOS 27.3（26C5056a）、Xcode 27.2（27B52）、arm64，目标 macOS 14.0。两份生产源和 Fixture 源的 `xcrun swift-format lint --strict` 及生产源 `git diff --check` 通过。
- 独立临时源快照以 `xcrun swiftc -swift-version 6 -warnings-as-errors -parse-as-library -target arm64-apple-macos14.0` 编译和链接现有 DevPilotCore 测试产物，通过隔离快照入口创建七张 2× PNG。Swift 检查和截图只使用临时目录、随机偏好套件、命名剪贴板和测试视图。
- `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore --skip-build --no-parallel --filter 'WorkflowDocumentTests|WorkflowGatewayTests|BuiltInToolsAndTranslationTests|FileSearchTests'` 退出 0。4 套件报告 63 项，其中 1 项上游 Alfred 归档用例因未提供归档环境变量跳过。首次并行执行的文件搜索套件报告 3 个问题，串行复跑无失败。日志为 `/tmp/devpilot-ui-v21.G1MoBr/workflow-core-test.log`。
- 离屏截图目录为 `/tmp/devpilot-workflow-check.MFbdN3/captures/`。这些图由独立 SwiftUI/AppKit 渲染器生成，用于逐状态校验，手动窗口与键盘交互由协调者串行执行。

| 图号 | 离屏结果 | 和原图的已知差异 |
| --- | --- | --- |
| S03 | 工作流库、选中未兼容节点、两条连线、诊断、替换菜单与禁用试运行已渲染 | 实际兼容错误、更多导入信息及断开入口保留，画布撤销无历史实现，使用原生符号。独立离屏快照的设置宿主尚显示外层工具栏和脚注 |
| S03-keyword | 同一图切换至关键词检查器，渲染节点类型、ID、来源、三种参数要求、空格分隔、候选标题与说明 | V2.1 无配对关键词图 |
| S04 | 模型连接、信任分类、示例地址提示、凭据、SSE、模型列表和会话动作已渲染 | 合成默认连接为未配置，显示真实缺省状态而无示例模型值。仍可按原行为点连接测试并显示校验失败 |
| S04-youdao | 第二页签的启用、AppKey、AppSecret、协议和会话动作已渲染 | V2.1 无配对的有道表单图 |
| S06 | 两个合成目录完成索引，搜索范围与本机搜索分栏已渲染 | 使用真实目录状态、权限说明和快捷键，设计示例的包含子目录开关无独立能力 |
| S14、S15 | 两种隔离静态预览已渲染 | 采用合成服务、网关与状态说明，预览无发送、执行和设定变更操作。可见布局与稿仍有差异 |

待验收为真实设置窗尺寸、焦点、键盘与 AX 交互，包含现有 NativeAlfredHarness 的固定导入点击坐标更新，以及统一外观资源加载后的图层和对齐复核。
