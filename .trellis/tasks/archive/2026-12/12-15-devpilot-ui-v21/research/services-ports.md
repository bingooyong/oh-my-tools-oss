# 服务、端口与菜单基线

基线为 main `379a639` 和开工时共享工作树。核对了任务 JSONL、原生合同、任务书、审阅清单、令牌、HTML 交互映射，以及下列各画面的 PNG 和配对 SVG。原生视图引用既有目录、编辑器、扫描器及确认仲裁。三个源码文件分别承担菜单壳、服务管理和端口呈现。变更覆盖展示、绑定和选中状态，操作执行继续由原模型处理。运行与视觉验收由合成数据完成。

## 逐项源码对照

| F 项 | 旧入口、状态与副作用 | V2.1 入口 | 回归与证据 |
|---|---|---|---|
| F-A01 | `SettingsWindowController.showService` 深链选择保存 ID，`showSettings` 与 Cmd+,，`onOpenPorts` 进入端口偏好 | 菜单三页和管理深链接，端口偏好由扫描页入口进入 | NativeSettingsHarness 定向导航；窗口导航集成 |
| F-A02 | `ServiceMenuView.header` 各自调用 `onOpenQuickCommand`、`onOpenClipboard`、`onOpenSettings` | M 全套同三按钮及原标识 | 对照 App 注入和设置 Harness |
| F-A03 | `ServiceMenuView.petQuickBarRow` 可选嵌入桌宠；`footer` 刷新或休息提示，退出 Cmd+Q；暂停在 SmartBreak 子页 | 固定底栏保留原退出、桌宠、提示，异常返回服务仅在有真实异常时出现 | 检查可选 builder，退出仍调用 NSApplication terminate |
| F-A04 | `presentationSettings` 的 visible/favorite/autoStart/sortIndex 即时保存；全局设置由宿主处理 | S01 概览与偏好 | 服务自启与登录设置独立 |
| F-A05 | `ServiceMenuView` 固定 370/400，`PortsView` 固定 400 | 共用 menu 三档、语义主题、布局随屏幕限高 | M/T/W 同图构造，尺寸与滚动检查 |
| F-B01 | `ServicesSettingsEditor.add/duplicate/select/drafts/setPreference` 生成禁用草稿，名称/ID 搜索，全部/启用/收藏/类型，收藏与排序即时 | S01 左列搜索、筛选、加号，详情操作，偏好 | NativeSettingsHarness 配方、重复、筛选 |
| F-B02 | `ServicesSettingsView.trustTarget` 保存 ID/修订，显式确认后 `catalog.approve`，启用且已保存才可确认 | S01 概览原因、S11 底栏原信任按钮 | Harness 未信任/修改后的 Start 拒绝，信任本身零启动 |
| F-B03 | `ServiceEditorDescriptor.forKind` 与 `ServiceDescriptorField` 保留 Colima profile、tmux 全部字段、稳定 ID、敏感值显示切换、端口校验 | S11 纵向滚动配置，原描述符与校验 | 考察 Colima/tmux、DeepSeek 配方及未知服务 |
| F-B04 | `ServicesSettingsEditor.entries` 按 ID 保管基线与草稿；`canUseSavedService` 拒绝脏值；即时偏好单独写入 | 顶部与概览已保存模型，配置页草稿，底栏保存/恢复 | Harness 草稿、外部修订冲突以及旧目标保护 |
| F-B05 | `importFile/exportFile/catalog.reload` 使用文件窗口、导入确认和 revision CAS，保留错误、只读最后有效状态；基线配置菜单存在导入和脱敏导出 | 左栏配置文件菜单及重载，原文件流程 | 无效/取消保持原值；核对模型与原生文件弹窗 |
| F-B06 | `CatalogServiceObservation.statusTitle/detailMessage` 含未知、未安装、认证、访问受限、冲突等；`catalog.refresh`，未信任走 `onConfigureService` | 菜单主行原 Start/Stop/刷新，展开重查；管理状态区 | NativeSettingsHarness 浏览器状态、Colima 未信任路径 |
| F-B07 | `ServiceAccessInfo` 只从已保存配置解析端口与合法网址；`ServiceChromeButton/ServiceBrowserController` 修订、冲突、只读及缺 Chrome 检查 | 菜单主端口和额外数量，展开完整端口、地址、类型、最近检查，管理概览 | Harness 保持禁用站点仍可打开的既有条件、读错及陈旧拒绝 |
| F-B08 | 原 `showOccupants(of:)` 临时精确显示全部可见占用，单个进详情，多个选择；菜单此前在 tab 切到可见之前请求 | M04→M05 返回来源，管理 S12→S02；原 query/filter/滚动恢复 | NativePortsHarness 0/1/多记录，补充退回与非可见启动请求验证 |
| F-B09 | `prepareStop(owner:)`、`confirmStop(owner:proposalID:)`、`cancelStop(owner:)` 和共享槽，旧宿主保留兼容 | 菜单与 S13 同窗确认，使用保存的对象与原消息 | Harness Stop owner、取消、焦点、目标变更 |
| F-B10 | 菜单 `pollWhileVisible` 依真实 window visibility、选中页、修订；两秒配置 watcher 由 App 宿主拥有 | 固定服务工具条显示真实刷新周期，手动重查沿同接口 | 反复开关、选中休息、单次刷新；配置监视合同 |
| F-P01 | `PortListFilter` 仅 all/currentUser/associated/favorites，IPv6/回环等展示过滤由 `PortsPreferencesStore` 管理 | 菜单四筛选，管理同四筛选，设置入口保留偏好语义 | `PortsFiltering` 测交集；样例“仅本机”缺同义旧能力 |
| F-P02 | `PortRowKey` 以监听身份聚合，详情已有地址族、FD、UID、可执行/目录、遮罩参数 | 菜单端口/进程/PID/权限/收藏，展开细节，S02 表格和检查器 | NativePortsHarness 同端口多 PID、UID、地址族 |
| F-P03 | `toggleFavorite` 按端口，查询端口、进程、PID；`refresh` 绑定代次/快照，过期或失败另有说明 | 固定搜索、筛选、表头和可见范围提示 | NativePortsHarness 刷新、快照失效、消失、空状态 |
| F-P04 | `copyPort/copyPID/openDirectory/showArguments`，`canAct/prepare`，设置 `PortsSettingsDraft` 原保存/恢复；默认普通结束关闭 | 展开或检查器显式按钮，保护状态和设置入口 | NativePortsHarness 构造外部、受保护、授权、参数和目录 |
| F-P05 | `pendingConfirmation`、端口准备/确认/取消与服务确认、设置恢复共用仲裁；确认按钮无回车等价 | 以发起窗显示原按钮，维持取消焦点、Esc、确认动作 | NativePortsHarness 确认超时、双击、关闭与单槽 |
| F-C01 | 剪贴板设置与采样控制器 | S05 由剪贴板分工 | 菜单历史入口按 F-A02 |
| F-C02 | 剪贴板持久化偏好 | S05、C 系列由剪贴板分工 | 未改该入口 |
| F-C03 | 剪贴板排除设置 | S05 由剪贴板分工 | 未改该入口 |
| F-C04 | 主机快捷键注册 | S05/K03 由快捷键分工 | 未改该入口 |
| F-C05 | 剪贴板历史查询 | C 系列由剪贴板分工 | 菜单 history callback 按 F-A02 |
| F-C06 | 剪贴板元数据 | C 系列由剪贴板分工 | 未改该入口 |
| F-C07 | 剪贴板更多操作 | C 系列由剪贴板分工 | 未改该入口 |
| F-C08 | 原文、预览与复制表示 | C 系列由剪贴板分工 | 未改该入口 |
| F-C09 | 剪贴板按键与焦点 | C 系列由剪贴板分工 | 菜单打开走原宿主 |
| F-K01 | 命令模式与查询 | K 系列由快捷命令分工 | 菜单 Cmd 面板入口按 F-A02 |
| F-K02 | 命令注册及路由 | K 系列由快捷命令分工 | 端口原设置路径保留 |
| F-K03 | 本地工具与网关结果 | K/S04 由快捷命令、网关分工 | 未改该入口 |
| F-K04 | 命令底栏与次操作 | K 系列由快捷命令分工 | 未改该入口 |
| F-K05 | 快捷键注册和热键提示 | K03、M03 的局部提示由各模块分工 | 菜单壳保留 Settings Cmd+, |
| F-R01 | `SmartBreakMenuView` 原 controller | M03/M06/M07 由休息分工，菜单壳保留原传参 | 三主题及宽度共享壳，休息提示保留 |
| F-R02 | `SmartBreakMenuView` 内前台屏保 | M03 子页 | 原 controller 挂载条件不变 |
| F-R03 | `SmartBreakMenuView` 暂停，设置高级条件由休息分工 | M06 子页 | 原 controller 及 visibility |
| F-R04 | 覆盖层状态机由休息分工 | R 及 S16 | 未改该入口 |
| F-R05 | 休息显示偏好由休息分工 | R 及 S16 | 未改该入口 |
| F-W01 | 工作流列表与独立窗口 | S03 由工作流分工 | 未改该入口 |
| F-W02 | 工作流级操作 | S03 由工作流分工 | 未改该入口 |
| F-W03 | 工作流节点与画布 | S03 由工作流分工 | 未改该入口 |
| F-W04 | 关键词检查器 | S03 由工作流分工 | 未改该入口 |
| F-W05 | 兼容诊断与连接行为 | S03 由工作流分工 | 未改该入口 |
| F-W06 | 工作流试运行 | S03 由工作流分工 | 未改该入口 |
| F-G01 | 网关模型配置和测试 | S04 由网关分工 | 未改该入口 |
| F-G02 | 有道配置 | S04 由网关分工 | 未改该入口 |
| F-G03 | 网关与有道密钥生命周期 | S04 由网关分工 | 未改该入口 |
| F-G04 | 端口、服务视图基线无 AI 发送入口 | S14/S15 预览另行归属 | 检查服务与端口没有新增出站动作 |
| F-X01 | 桌宠 quick bar 由 App 可选注入 | 菜单固定区保留 builder，S06/S08 由其他分工 | 验证注入与无注入两种 |
| F-X02 | 菜单、端口、服务仅读目录状态、权限、错误、空态、加载和忙碌 | 各自主题视图 | 对照真实显示绑定与辅助标识 |
| F-X03 | `MenuWindowVisibility`、catalog owner UUID、共享 arbiter、原协调器 | 菜单和管理独立可见入口，复用同一扫描生命周期 | 实窗确认、关窗、失焦、重复激活验收 |

## 合成回归与截图

- 10 项无前台窗口的端口模型检查通过。新增断言覆盖管理窗与菜单切换时的确认取消和过滤恢复，以及按 PID 二次扫描后原列表记录保持选中。详情继续显示二次核验结果，原记录 ID 只用于当前列表的展开状态；刷新和关闭时一并清除。
- `V21ServicesFixtures.capture(_:scratch:)` 使用 `0700` 的独立配置目录、独立偏好及合成运行时。无前台窗口的单独运行生成了 M01/M02/M04/M05/M08、T11/T12/T21/T22/T31/T32、两种宽度下的服务与端口、S01/S02/S11/S12/S13 共 20 张 PNG，尺寸与 `screens.csv` 一致。对照图存于 `/tmp/devpilot-v21-service-capture/comparison`。复查 M05 与 M08 已展开，S02 已填充检查器，S13 已显示可取消的受管停止提案。S02 仅在带 `DEV_PILOT_UI_FIXTURES` 的无窗口截图中由夹具接管可见性。
- 与设置宿主一并暂存后，无前台窗口的截图确认 S01 只有一行服务路径工具栏，S13 覆盖设置侧栏并居中于整个窗口。暂存结果在 `/tmp/devpilot-v21-service-host-capture/actual`，这个独立进程未加载正式资源包。生产宿主由协调者整合 `ManagedServiceStopPresentation` 与 `ServicesSettingsView` 的 `presentsStopConfirmation`，合并后的图集与真实窗口焦点验收仍需在整体验证中执行。
