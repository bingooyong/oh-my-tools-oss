# PORT-07 原生端口页与确认交互

## 目标

交付原生服务/端口切换、可搜索列表、详情与同面板确认，保持现有菜单风格。

## 范围与前置

源需求和版本裁决以父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md` 为准。前置：PORT-04, PORT-05, PORT-06, PORT-08；父子关系不负责依赖调度。阶段ID与同名用户故事ID不同，映射在父dag.json。

## 验收

- [x] 源码与合成预览核验：icon-only标签和350pt服务卡片保持；400pt端口页有限高度、懒列表、筛选/搜索/空态/partial均可达。
- [x] 真实菜单面板中取消/确认可点击，键盘/焦点/AX隔离正确；关闭或切Tab不误触发。
- [x] 接线与模型回归核验：全部设置可见并即时反映持久化状态；未明确HTTP协议无Open Web，危险操作有精确影响和拒绝理由。

对应门禁：PORT-G03, PORT-G04, PORT-G08, PORT-G11, PORT-G12, PORT-G16a；PORT-G16b按用户决定DEFERRED-user。证据要求见父acceptance.md。

## 边界

不扩大到UDP/容器映射/root/通用Runner，不操作用户真实服务或读取真实业务秘密。保留现有dirty work。本任务当前范围验收completed；最终聚合已独立核对，尚未归档；源码/模型/合成预览不替代G16a真实菜单和键盘验收。G16b VoiceOver按用户2026-11-11“暂时不需要”决定延期，不记PASS。

## 当前证据

实现：PortsView/PortsViewModel、ServiceMenuView全菜单同面板确认、PortsSettingsDraft/SettingsWindowController、App共享runtime。`PortsViewModelChecks`实际通过9组行为检查，`NativePortsHarness`含原生按钮/焦点和9张浅深/空态/partial/详情/长列表/长名称预览。证据：`apps/mac-devpilot/docs/evidence/Ports/native-ui.json`及`native/`；当前Core全量393 tests / 38 suites通过。G08真实router→Dashboard→controller→私有tmux整链已PASS，见同目录 `service-stop-integration.json`。G03/G04实际菜单选择与冲突导航、G16a菜单/键盘/视觉均已形成实际证据，见同目录native-interaction.md；G16b VoiceOver按用户决定DEFERRED-user。完整结果已由PORT-09聚合并独立核对；本任务completed，尚未归档。PORT-10本地打包/安装已完成，见apps/mac-devpilot/docs/evidence/Ports/delivery.json。
