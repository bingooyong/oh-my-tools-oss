# Alfred 命令协调器与工作流编辑

<cite>
**本文档引用的文件**
- [AlfredCommandCoordinator.swift](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift)
- [AlfredWorkflowEditorView.swift](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredWorkflowEditorView.swift)
- [QuickCommandPanel.swift](file://apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift)
- [AlfredSettingsViews.swift](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredSettingsViews.swift)
- [verify-alfred-assistant.py](file://apps/mac-devpilot/scripts/verify-alfred-assistant.py)
- [Info.plist](file://apps/mac-devpilot/Apps/MacDevPilot/Info.plist)
- [README.md（Mac DevPilot 文档索引）](file://docs/mac-devpilot/README.md)
- [Install.md（安装说明）](file://apps/mac-devpilot/docs/INSTALL.md)
- [alfred-assistant.md（原生合同）](file://.trellis/spec/mac-devpilot/native/alfred-assistant.md)
</cite>

## 目录
1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与可用性考量](#性能与可用性考量)
8. [质量门禁与验收](#质量门禁与验收)
9. [故障排查指南](#故障排查指南)
10. [结论](#结论)

## 简介
本文围绕 MacDevPilot 应用中的 Alfred 风格“快速命令”面板与其工作流编辑能力展开，重点说明：
- `startPanelControllers` 的优先级初始化逻辑（剪贴板默认快捷键与旧版自定义快捷键共存）；
- `commandFlags.fileSearchEnabled` / `workflowEnabled` 两个开关对热键注册、索引恢复与候选路由的影响；
- 快捷键录制从 `DevPilotShortcutSettings` 的 `QuickCommandShortcutRecorderRow` / `FileSearchShortcutRecorderRow` 下发到 `AlfredCommandCoordinator`；
- 快捷键冲突提示、Escape 取消、未登记 chord 显示、注册状态回写以及 `hotKeyErrorMessage` / `fileSearchHotKeyErrorMessage` 校验消息来源；
- 快捷输入经 `QuickCommandRoute` 映射到 `PanelMode` 的路由链路与候选执行流程；
- 候选队列、Built-in Micro-Tools、三层翻译（有道智云 + OpenAI 兼容网关）、确定型工作流（`WorkflowRuntime` / `WorkflowDocumentStore`）、OpenAI 兼容 `@bot` 网关，以及剪贴板/服务/端口/工具/Bot/文件/工作流七段路由；
- 工作流审批与撤销的生命周期，包括 `approvedWorkflowIDs` 与 `pendingDocumentApprovals`；
- 工作流编辑器在 `AlfredWorkflowEditorView.swift` 中的宿主契约、弹出窗口同步与瞬态测试输出；
- 安装版验证脚本 `verify-alfred-assistant.py` 的检查项；
- `Info.plist` 中 `CFBundleName` 等标识字段变更对已安装应用的影响；
- 用户入口迁移：`apps/mac-devpilot/README.md` 仍保留构建与源码索引，而 `apps/mac-devpilot/docs/INSTALL.md` 被纳入仓库索引并通过 `docs/mac-devpilot/README.md` 链接。

上述内容全部以 `.trellis/spec/mac-devpilot/native/alfred-assistant.md` 及对应 Swift 源实现为依据进行分析与验证。

## 项目结构
本节关注与 Alfred 命令协调器相关的 Swift 源文件与公共契约定义的位置关系。

```mermaid
graph TB
    subgraph "Mac 桌面应用"
        QCP["QuickCommandPanel.swift<br/>面板控制器与 QuickCommandRoute 映射"]
        ACC["AlfredCommandCoordinator.swift<br/>命令协调器"]
        AWE["AlfredWorkflowEditorView.swift<br/>工作流编辑器视图"]
        ASV["AlfredSettingsViews.swift<br/>快捷键记录行、文件搜索设置"]
    end

    subgraph "验证层"
        VAF["verify-alfred-assistant.py<br/>原生夹具编译与结果收集"]
        INF["Info.plist<br/>CFBundleName / CFBundleVersion"]
    end

    subgraph "文档与规范"
        SPEC["alfred-assistant.md<br/>原生接口与质量门禁"]
        DOCC["docs/mac-devpilot/README.md<br/>安装说明索引"]
        INST["apps/mac-devpilot/docs/INSTALL.md<br/>安装位置、权限与首次使用"]
    end

    QCP --> ACC
    ASV --> ACC
    AWE --> ACC
    ACC --> VAF
    ACC --> INF
    SPEC --> ACC
    DOCC --> INST
```

**图示来源**
- [AlfredCommandCoordinator.swift:1-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1-L200)
- [AlfredWorkflowEditorView.swift:1-120](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredWorkflowEditorView.swift#L1-L120)
- [AlfredSettingsViews.swift:1-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredSettingsViews.swift#L1-L200)
- [verify-alfred-assistant.py:1-175](file://apps/mac-devpilot/scripts/verify-alfred-assistant.py#L1-L175)
- [Info.plist:1-37](file://apps/mac-devpilot/Apps/MacDevPilot/Info.plist#L1-L37)
- [alfred-assistant.md:1-80](file://.trellis/spec/mac-devpilot/native/alfred-assistant.md#L1-L80)

**小节来源**
- [AlfredCommandCoordinator.swift:1-60](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1-L60)
- [AlfredWorkflowEditorView.swift:1-120](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredWorkflowEditorView.swift#L1-L120)

## 核心组件
`AlfredCommandCoordinator` 是统一的工作台中枢，负责接收来自 UI 层的快速命令输入，并根据当前模式、文本与系统开关计算候选结果、执行复制/插入、启动工作流、驱动流式网关对话，以及管理文件搜索索引。

主要职责归纳如下：
- **候选队列与选中项**：`candidates` 与 `selectedIndex` 作为 HUD 展示的数据源；
- **Built-in Micro-Tools**：通过 `BuiltInToolsEngine.evaluate(text)` 识别内置工具指令与翻译指令；
- **文件搜索**：基于 `FileSearchPreferencesStore`、`FileSearchRoot`、`FileSearchIndex`、`FileSearchMonitor` 维护多根目录的元数据索引与实时变更刷新；
- **确定型工作流**：持有 `WorkflowRuntime` 与 `WorkflowDocumentStore`，加载工作流文档并执行节点管线；
- **OpenAI 兼容网关**：维护会话密钥与私有网关策略，支持流式或非流式调用，并处理受保护密钥扫描；
- **翻译**：既可通过有道智云客户端执行，也可通过网关走 LLM 翻译路径；
- **快捷键生命周期**：`saveHotKeySettings(_:)` 与 `saveFileSearchHotKeySettings(_:)` 完成持久化、冲突回滚、错误回写与再注册；`setHotKeyRecording(_:)` / `setFileSearchHotKeyRecording(_:)` 在录制期间暂停两端注册；`syncPanelHotKeys()` 按最近一次占用方决定注册顺序；
- **快捷输入路由**：通过 `QuickCommandHUDState.onLiveQueryChange` 回调把 `QuickCommandMode` 与输入文本转发给协调器 `updateLiveInput`；
- **取消与会话清理**：`shutdown()` 与 `clearSession()` 释放热键、索引任务、工作流任务及已授权资源。

**小节来源**
- [AlfredCommandCoordinator.swift:1-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1-L200)
- [AlfredCommandCoordinator.swift:200-600](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L200-L600)
- [AlfredCommandCoordinator.swift:240-380](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L240-L380)

## 架构总览
下图展示快速命令从快捷键触发、路由解析、候选生成、用户选择到具体执行的完整链路。

```mermaid
sequenceDiagram
    participant HK as "全局热键/快捷键"
    participant QC as "QuickCommandPanelController"
    participant Route as "QuickCommandRouter"
    participant Mode as "PanelMode"
    participant Coord as "AlfredCommandCoordinator"
    participant Engine as "BuiltInToolsEngine"
    participant FSI as "FileSearchIndex / Monitor"
    participant WR as "WorkflowRuntime"
    participant GW as "OpenAI 兼容网关 / Youdao"
    participant V as "verify-alfred-assistant.py"

    HK->>QC: 触发面板
    QC->>QC: updateModeButton / notifyLiveQuery
    QC->>Route: route(submittedText, currentMode, featureFlags)
    Route->>Mode: panelMode(for:)
    Mode-->>Route: PanelRoutingResult
    Route-->>QC: QuickCommandRoute
    QC->>Coord: onLiveQueryChange(mode, text, locked)
    Coord->>Coord: updateLiveInput(mode, text, clipboardLocked)
    alt 剪贴板/工具/Bot/服务/端口
        Coord->>Engine: evaluate(text)
        Engine-->>Coord: candidates 或 translate
        Coord-->>QC: updated candidates
    else 文件搜索
        Coord->>FSI: scheduleFileSearch(queryText)
        FSI-->>Coord: searchResults
        Coord-->>QC: file-based candidates
    else 工作流
        Coord->>Coord: workflowRoutes()
        Coord-->>QC: wf.run.* / wf.document.* 候选
    end
    Note over Coord: executePrimary / executeSecondary / copySelected
    QC->>Coord: onExecutePrimary(index, mode, rawText)
    Coord->>WR: runWorkflowManifest(...)
    Coord->>GW: stream / complete
    Coord-->>QC: streamTitle / streamOutput / statusBanner
    V->>Coord: 编译夹具并断言行为
```

**图示来源**
- [QuickCommandPanel.swift:7-102](file://apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift#L7-L102)
- [AlfredCommandCoordinator.swift:330-600](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L330-L600)
- [verify-alfred-assistant.py:60-175](file://apps/mac-devpilot/scripts/verify-alfred-assistant.py#L60-L175)

## 详细组件分析

### startPanelControllers 的优先级初始化逻辑
`startPanelControllers(clipboard:commands:)` 用于在应用启动时按优先级激活剪贴板监听与命令协调器：
- 若当前剪贴板快捷键为 `.defaultClipboard`，则先启动 `commands.start()`，再启动 `clipboard.start()`，保证新的工作台快捷键拥有优先权；
- 否则先启动 `clipboard.start()`，再启动 `commands.start()`，避免覆盖已有自定义绑定。

这一顺序意味着：升级后若用户仍使用默认剪贴板快捷键，命令协调器的快捷键会抢占控制权；而自定义绑定时，剪贴板面板优先。

**小节来源**
- [AlfredCommandCoordinator.swift:1-18](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1-L18)

### 快捷键录制、冲突提示与错误回写
快捷键录制由设置视图中的 `QuickCommandShortcutRecorderRow` 与 `FileSearchShortcutRecorderRow` 发起，最终由 `AlfredCommandCoordinator.setHotKeyRecording(_:)` / `setFileSearchHotKeyRecording(_:)` 控制注册状态。关键行为如下：

- **录制期间暂停注册**：`isRecordingHotKey` / `isFileSearchHotKeyRecording` 进入 `shouldRegister*HotKey` 条件后都会跳过注册。`syncPanelHotKeys()` 还根据上一次的实际占用方切换 `registerFileSearchFirst`，保证录制完成后由当前活跃所有者优先重新登记冲突 chord。
- **保存与回滚**：`saveHotKeySettings(_:)` 先把更新值写入 store，然后尝试注册——注册失败时重新写出之前的 `hotKeySettings`，并把错误信息写入 `hotKeyErrorMessage`。`saveFileSearchHotKeySettings(_:)` 对 `fileSearchHotKeySettings` 与 `fileSearchHotKeyErrorMessage` 做同样的回滚。
- **注册失败消息**：`syncQuickCommandHotKey()` 和 `syncFileSearchHotKey()` 用 `hotKeyController.registrationError` 直接回填；如果配置损坏而非普通冲突，则显示“工作台快捷键配置损坏，已暂停注册（可点击恢复默认）”或对应的文件搜索消息。
- **Escape 取消**：原合同的录制焦点测试要求读取 recorder target 之后才停止录制，以便 Escape 或另一面板切换后恢复到正确的面板。录制目标失效时不应把文件快捷键误路由到通用工作台。
- **注册状态可见性**：`hotKeySettings.enabled`、`fileSearchHotKeySettings.enabled`、`hotKeyErrorMessage`、`fileSearchHotKeyErrorMessage`、`isHotKeyRegistered`、`isFileSearchHotKeyRegistered` 都暴露为 Published，供视图决定是否禁用记录行、是否显示警告标签与恢复按钮。

```mermaid
stateDiagram-v2
    [*] --> 空闲
    空闲 --> 录制中 : "setHotKeyRecording(true)"
    录制中 --> 空闲 : "record completion / Escape"
    空闲 --> 待注册 : "saveHotKeySettings(...)"
    待注册 --> 已注册 : "register 成功"
    待注册 --> 报错 : "register 失败"
    报错 --> 待注册 : "resetCorruptHotKeyStorage / 修改后重试"
    已注册 --> 注销 : "enabled=false / recording=true"
```

**小节来源**
- [AlfredCommandCoordinator.swift:247-380](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L247-L380)
- [alfred-assistant.md:64-82](file://.trellis/spec/mac-devpilot/native/alfred-assistant.md#L64-L82)

### commandFlags 开关对热键与索引的影响
`commandFlags` 来源于 `FileSearchPreferencesStore.commandFlags`，包含两个独立开关：
- `fileSearchEnabled`：控制文件搜索能力，影响 `syncFileSearchHotKey()` 是否允许注册、`restoreSavedRoots()` 是否恢复已保存的目录索引、`scheduleFileSearch(...)` 是否返回空候选集；
- `workflowEnabled`：控制工作流入口是否在界面中可用；当关闭时，`executeWorkflowCandidate` 直接返回 `nil`，并且 `closePanel()` / `setWorkflowEnabled(false)` 会取消运行中的工作流并清空面板结果。

热键注册条件分别定义为：
- `shouldRegisterQuickCommandHotKey`：要求未终止、存储可恢复、非录制状态、快捷键启用且 `hotKeyController` 不为空；
- `shouldRegisterFileSearchHotKey`：额外要求 `commandFlags.fileSearchEnabled == true` 以及 `fileSearchHotKeyController != nil`。

因此，关闭 `fileSearchEnabled` 不仅停止索引，还会取消文件搜索快捷键的注册；关闭 `workflowEnabled` 不会影响工作流热键本身，但会阻止工作流模式下的候选生成和最终执行。

**小节来源**
- [AlfredCommandCoordinator.swift:120-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L120-L200)
- [AlfredCommandCoordinator.swift:300-410](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L300-L410)
- [AlfredSettingsViews.swift:90-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredSettingsViews.swift#L90-L200)

### 快捷输入 QuickCommandRoute 到 PanelMode 的映射
`QuickCommandRouter.route(_:currentMode:featureFlags:hasMarkedText:clipboardSearchLocked:)` 把 `QuickCommandMode` 转换为 `PanelMode`，调用底层 `PanelRouter.route(...)` 得到 `PanelRoutingResult`，再把 `PanelMode` 还原为应用层 `QuickCommandMode`，同时保留原始输入作为 `remainder`。

映射规则如下表所示：

| 应用层模式 | PanelMode 目标 | 备注 |
| --- | --- | --- |
| `clipboardSearch` | `.clipboard` | 剪贴板历史与内置工具混合模式 |
| `service` | `.service` | 服务管理入口 |
| `port` | `.port` | 本机端口审计与管理入口 |
| `tool` | `.tool` | 工具目录过滤模式 |
| `bot` | `.bot` | `@bot` 网关查询入口 |
| `fileSearch` | `.fileSearch` | 文件元数据搜索入口 |
| `workflow` | `.workflow` | 工作流关键词入口 |

`QuickCommandHUDState` 通过 `onLiveQueryChange` 回调将 `(mode, text, locked)` 传递给协调器 `updateLiveInput`，形成“面板 → 协调器”的统一输入管道。

**小节来源**
- [QuickCommandPanel.swift:7-102](file://apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift#L7-L102)
- [QuickCommandPanel.swift:167-232](file://apps/mac-devpilot/Apps/MacDevPilot/QuickCommandPanel.swift#L167-L232)

### 七段路由候选队列与 Built-in Micro-Tools
`updateLiveInput` 根据 `QuickCommandMode` 分派不同候选来源：
- `clipboardSearch`：锁定时清空候选；空输入显示内置工具空态目录；匹配 `/pet` 进入桌宠市场过滤；命中 `BuiltInToolsEngine.evaluate(text)` 输出候选或翻译提示；否则返回一行剪贴板历史提示，建议输入 `/find / b64 / pwd / tr / = / @bot`；
- `tool`：空输入隐藏文件、工作流、Bot 三类目录；命中内置引擎则输出候选或翻译；否则按标题或副标题模糊过滤工具目录；
- `fileSearch`：交给 `scheduleFileSearch(queryText:)`，依据 `commandFlags.fileSearchEnabled`、已授权目录数量、`FileSearchQuery.parse` 校验结果决定是否返回候选或受限提示；
- `workflow`：要求 `commandFlags.workflowEnabled`；否则清空候选；正常进入 `updateWorkflowCandidates(queryText:)`；
- `bot`：未配置网关或未存储密钥则显示需配置入口；否则返回一条带网关地址与信任分类信息的发送入口；
- `service`：返回一个跳转到设置“服务”视图的入口；
- `port`：返回一个跳转到设置“端口”视图的入口。

所有候选项都通过 `CommandCandidateItem` 表达，其字段包含 `id`、`title`、`subtitle`、`badge`、`icon`、`copyValue`、`isSecretTransient`、`secondaryAction`、`fileResult` 与 `insertCommandText`。

**小节来源**
- [AlfredCommandCoordinator.swift:330-600](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L330-L600)

### 三层翻译：Youdao 与 OpenAI 兼容网关
协调器提供两条翻译通道：
- **有道智云翻译**：`runYoudaoTranslation(_:)` 从凭据管理器取出应用密钥与应用密钥标识，调用 `YoudaoTranslateClient.translate(appKey:appSecret:)`，并在流式区域中输出译文、可选音标以及解释列表；敏感凭据阻断会返回 `YoudaoTranslateError.blockedSensitiveContent`；
- **OpenAI 兼容网关翻译**：`runGatewayTranslation(_:)` 先把查询转换为语言检测所需的消息集合，再调用 `runGatewayChat(title:messages:)`，复用统一网关客户端与错误映射。

`saveGatewayConfiguration(updated:newAPIKey:youdaoAppKey:youdaoAppSecret:)` 同时处理会话密钥、有道应用密钥、代理信任分类与端点变更：端点变化时会清空旧密钥，新增模型列表会重置发现结果；`refreshCredentialIndicators()` 更新 `hasStoredGatewayKey` 与 `hasStoredYoudaoKeys`，驱动 UI 按钮状态。

**小节来源**
- [AlfredCommandCoordinator.swift:1001-1200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1001-L1200)
- [AlfredCommandCoordinator.swift:1680-1900](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1680-L1900)

### 确定型工作流：WorkflowRuntime 与 WorkflowDocumentStore
工作流能力由三部分组成：
1. **持久化契约层**：`WorkflowDocumentStore` 负责加载、导入、导出 Native 与 Alfred Workflow Archive 格式文档，并通过 `save(documents:)` 写回磁盘；
2. **运行时层**：`WorkflowRuntime` 负责批准、撤销与运行节点图，暴露 `approve(manifest:reviewedDigest:approvedNodeIDs:permissions:)`、`revoke(workflowID:)` 与 `run(manifest:input:origin:)`；
3. **候选与生命周期层**：`AlfredCommandCoordinator` 缓存 `workflowDocuments`、`workflowEntries`、`approvedDocumentEntries`、`approvedWorkflowIDs`、`pendingDocumentApprovals`，并提供 `workflowRoutes()`、`updateWorkflowCandidates`、`executeWorkflowCandidate`、`runWorkflowManifest`。

工作流候选分两类：
- 预设工作流，ID 前缀为 `wf.run.<presetId>`；
- 已导入工作流文档条目，ID 前缀为 `wf.document.<entryId>`。

当用户选择工作流候选时，协调器先用 `WorkflowLibrary.longestKeywordMatch(input, keywords:...)` 做精确关键词校验；未传入参数时自动返回 `/wf <keyword> ` 以便继续编辑。随后根据是否有 `manifest` 决定走正式运行还是原生候选生成。

**小节来源**
- [AlfredCommandCoordinator.swift:1200-1585](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1200-L1585)
- [AlfredCommandCoordinator.swift:1585-1979](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1585-L1979)

### 审批与撤销生命周期：approvedWorkflowIDs 与 pendingDocumentApprovals
工作流入口必须先被审阅并授权才能被执行。生命周期要点如下：

```mermaid
stateDiagram-v2
    [*] --> 待审阅
    待审阅 --> 审批进行中 : "approveWorkflowDocumentEntry"
    审批进行中 --> 已授权 : "runtime.approve 成功"
    审批进行中 --> 待审阅 : "会话中断或被撤销"
    已授权 --> 运行中 : "executeWorkflowCandidate / testWorkflowDocument"
    运行中 --> 已授权 : "完成或失败"
    已授权 --> 撤销中 : "revokeWorkflowDocumentEntry"
    撤销中 --> 待审阅 : "runtime.revoke 完成"
    撤销中 --> 运行中 : "重新授权"
```

关键实现行为：
- `isWorkflowDocumentEntryApproved(document, triggerID)` 先通过 `savedWorkflowEntry` 校验快照一致性，再检查 `approvedDocumentEntries` 是否包含该条目的 `behaviorSignature`；
- `approveWorkflowDocumentEntry(document, triggerID)` 分配 `ticket` 写入 `pendingDocumentApprovals[entry.id]`，等待上一个撤销任务完成，再通过 `workflowRuntime.approve(...)` 向运行时登记被批准的节点集合与权限；完成后才把 `behaviorSignature` 加入 `approvedDocumentEntries`。任何中间状态的会话 ID 不一致或 ticket 被覆盖，都会抛出 `needsSavedEntry`；
- `revokeDocumentEntry(entry)` 清除待审批标记、从已授权集合移除、取消正在运行的工作流、清理面板结果、删除测试结果，并异步执行 `workflowRuntime.revoke(workflowID: manifest.id)`；
- `clearSession()` 会遍历 `approvedWorkflowIDs` 调用 `revoke`、清空全部已授权条目、清空 `pendingDocumentApprovals`、重置测试状态和运行历史。

预设工作流的审批通过 `approveWorkflowPreset(_:)` 修改 `approvedWorkflowIDs`，撤销通过 `revokeWorkflowPreset(_:)` 删除对应 ID 并异步撤销运行时记录。

**小节来源**
- [AlfredCommandCoordinator.swift:1200-1585](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1200-L1585)
- [AlfredCommandCoordinator.swift:1585-1979](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1585-L1979)

### 工作流编辑器视图
`AlfredWorkflowEditorView` 是一个 SwiftUI 视图，封装工作流库、可视化节点图和选择检查器，并将大量宿主上下文以闭包形式注入：
- 基础状态：`documents`、`loadError`；
- 操作回调：`onImport`、`onSave`、`onDelete`、`onApprove`、`onRevoke`、`onExport`；
- 运行与预览：`onTest`、`testStatus`、`transientCandidate`、`isRunningTest`、`onCancelTest`；
- 窗口扩展：`importURLProvider`、`exportURLProvider`、`auxiliarySettings`；
- 内部状态：`store` 与 `popout`，支持内嵌编辑器与独立弹出窗口双向同步。

宿主上下文以私有 `WorkflowEditorHostContext` 结构传递，包含 `documents`、`loadError`、`isEntryApproved`、`onImport`、`onSave`、`onDelete`、`onApprove`、`onRevoke`、`onExport`、`onTest`、`testStatus`、`transientCandidate`、`onCopyCandidate`、`onClearTransientCandidate`、`isRunningTest`、`onCancelTest`、`importURLProvider`、`exportURLProvider` 等字段。视图中 `body` 负责在弹出模式下显示跳转按钮，或通过 `WorkflowEditorWorkspaceView` 承载真实工作区。

`WorkflowTestCandidate` 表示编辑器检视器中的临时试运行结果，其中 `isSecret` 用于区分普通文本与应安全传输的生成值。视图通过多个 `onChange` 在选择的文档、测试触发器或草稿变化时调用 `onClearTransientCandidate?()`，防止残留上一次的秘密值。

此外，`init(initialStore:)` 接受外部已有的 `WorkflowEditorStore`，使独立弹出窗口与原窗口的编辑器共享同一实例，从而保持未保存草稿的双向同步；`onAppear` 与 `onChange(of: documents)` 调用 `store.sync(documents:)`，`onChange(of: popout.isPresented)` 通过 `popout.update(context:)` 把主机上下文广播给弹出窗口。

**小节来源**
- [AlfredWorkflowEditorView.swift:1-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredWorkflowEditorView.swift#L1-L200)
- [AlfredWorkflowEditorView.swift:200-3486](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredWorkflowEditorView.swift#L200-L3486)

### 候选执行：主要、次要与复制动作
`executePrimary(at:index:rawText:)` 是按回车执行主动作的方法，其分支优先级为：
- `@bot` 模式：未配置网关时跳转设置并关闭面板；有提示词时调用 `askBot(prompt)`；
- `service` / `port` 模式：跳转对应设置，不返回命令行；
- 目录导航：仅发生在 `fileSearch` 模式下且校验目录属于当前 `navigationRootID` 与 `searchGeneration`；
- `insertCommandText`：对 `/find` 与 `/wf` 做开关前置校验，必要时跳转设置并关闭面板；
- 特殊 ID：桌宠市场、桌宠切换、添加搜索目录、翻译配置、LLM 与有道翻译入口；
- 工作流入口：仅允许 `mode == .workflow` 且 `workflowEnabled == true`；
- 文件结果：按解析后的模式决定 `open` 或 `reveal`；
- `copyValue`：写入剪贴板，可能开启“临时保密”模式；
- `secondaryAction.openSettings`：打开设置并关闭面板。

`executeSecondary(at:index:)` 对应 Command-Return：对文件结果支持“在 Finder 中显示”和“复制路径”，也支持复制替代值或跳转到设置。`copySelected(at:index:)` 则把文件路径、明文值或当前流式输出复制到剪贴板。

**小节来源**
- [AlfredCommandCoordinator.swift:500-700](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L500-L700)
- [AlfredCommandCoordinator.swift:700-800](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L700-L800)

## 依赖关系分析
协调器对外部子系统采用“委托 + 闭包”的方式降低耦合：
- 面板层通过 `QuickCommandPanelController` 的 `onLiveQueryChange`、`onExecutePrimary`、`onExecuteSecondary`、`onCopySelected`、`onCancelStream` 与协调器交互；
- 外部通过 `onOpenSettingsPane`、`onOpenServices`、`onOpenPorts`、`onCopyToast`、`onCommandActivity`、`onDismissPanel`、`onToggleQuickCommand`、`onToggleFileSearch` 与协调器进行窗口级控制；
- 凭据通过 `SessionGatewayCredentials` 读取，而不是直接在对象内存中长期持有；
- 文件搜索通过 `FileSearchPreferencesStore` 读写，并通过 `FileSearchRoot`、`FileSearchIndex`、`FileSearchMonitor` 组合成内存索引；
- 工作流通过私有 `WorkflowRuntime` 与注入的 `WorkflowDocumentStore` 解耦；
- 快捷键通过 `SmartBreakHotKeyControlling` 协议访问，并由 `GlobalHotKeyRegistry` 仲裁。

```mermaid
classDiagram
    class AlfredCommandCoordinator {
        +candidates
        +selectedIndex
        +workflowDocuments
        +approvedWorkflowIDs
        +pendingDocumentApprovals
        +gatewaySettings
        +hotKeySettings
        +fileSearchStore
        +gatewayStore
        +hotKeyStore
        +workflowRuntime
        +workflowDocumentStore
        +updateLiveInput()
        +executePrimary()
        +executeSecondary()
        +copySelected()
        +saveHotKeySettings()
        +saveFileSearchHotKeySettings()
        +importWorkflowDocument()
        +saveWorkflowDocument()
        +approveWorkflowDocumentEntry()
        +revokeWorkflowDocumentEntry()
    }

    class AlfredWorkflowEditorView {
        +hostContext
        +store
        +popout
        +WorkflowTestCandidate
    }

    class AlfredSettingsViews {
        +FileSearchSettingsView
        +FileSearchShortcutRecorderRow
    }

    class verify_alfred_assistant {
        +compile harness
        +run AlfredHarness.app
        +read result.json
    }

    AlfredWorkflowEditorView ..> AlfredCommandCoordinator : "onApprove / onRevoke / onTest"
    AlfredSettingsViews ..> AlfredCommandCoordinator : "快捷键设置与开关"
    AlfredCommandCoordinator ..> verify_al AlfredAssist
```

**图示来源**
- [AlfredCommandCoordinator.swift:1-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1-L200)
- [AlfredWorkflowEditorView.swift:1-120](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredWorkflowEditorView.swift#L1-L120)
- [AlfredSettingsViews.swift:1-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredSettingsViews.swift#L1-L200)
- [verify-alfred-assistant.py:60-175](file://apps/mac-devpilot/scripts/verify-alfred-assistant.py#L60-L175)

**小节来源**
- [AlfredCommandCoordinator.swift:1-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1-L200)

## 性能与可用性考量
- **文件搜索索引**：`startIndexing(rootID:rootID:index:)` 使用独立 `Task` 重建快照并按文件监控增量刷新；`publishIndex(snapshot:rootID:monitoring:)` 仅在状态真正变化时才更新 `rootStates`，减少 SwiftUI 重绘。根目录不可访问、身份变化或索引超限时分别降级为明确的状态消息。
- **查询去抖与版本隔离**：`invalidateSearch(clearResults:)` 递增 `searchGeneration` 并取消旧的 `searchTask`，搜索结果只在 `self.searchGeneration == gen` 时才会写回候选，避免竞态造成的老结果覆盖新结果。
- **流式响应**：`beginStream()` / `finishStream(activeStreamID)` 与 `streamTask` 配合，保证同一时间只有一条活动流；`askBot`、`runGatewayTranslation`、`runYoudaoTranslation` 与 `runWorkflowManifest` 共用统一的活跃流标志。
- **内存占用**：文件搜索只索引文件名与元数据，不读取文件内容；`stopIndexing()` 会显式关闭每个 `FileSearchIndex` 并清空内存中的根目录与索引表。
- **热键冲突保护**：`saveHotKeySettings(_:)` 与 `saveFileSearchHotKeySettings(_:)` 在注册失败时会回滚到之前的设置，并把错误信息写入 `hotKeyErrorMessage` / `fileSearchHotKeyErrorMessage`，避免用户配置丢失。`syncPanelHotKeys()` 保证录制结束后由实际占用方优先重新登记冲突 chord。
- **安全复制**：`copyToPasteboard(_:secretTransient:)` 通过 `SystemClipboardPasteboard.writeTransient(concealed:board:)` 支持不入历史的安全复制；`WorkflowTestCandidate.isSecret` 与命令行的 `isSecretTransient` 共同控制复制语义。
- **会话隔离**：`clearSession()` 同时清理流式状态、工作流任务、会话密钥、已授权条目、工作流历史记录和最近运行记录，确保退出后不会残留跨会话状态。

## 质量门禁与验收
`verify-alfred-assistant.py` 是本模块的安装版回归门禁，其行为如下：

1. **前置检查**：要求 `Packages/DevPilotCore/.build/out/Products/Debug/libDevPilotCore.a` 存在，否则会中止运行，提示先执行 `swift test`。
2. **动态组装原生夹具**：它把 `QuickCommandPanel.swift`、`AlfredCommandCoordinator.swift`、`FileSearchMonitor.swift`、`AlfredSettingsViews.swift`、`AlfredWorkflowEditorView.swift`、`SmartBreakController.swift`、`SmartBreakDetectors.swift`、`SmartBreakViews.swift`、`BreakOverlayCoordinator.swift`、`DevPilotAppearance.swift`、`ServiceMenuView.swift`、`ClipboardController.swift`、`ClipboardPreferences.swift`、`ClipboardPasteboard.swift`、`ClipboardHotKey.swift`、`ClipboardPanel.swift`、`ClipboardSettingsView.swift`、`ServiceBrowserController.swift`、`SettingsWindowController.swift`、`ServicesSettingsView.swift`、`PortsView.swift` 与 `Tests/NativeAlfredHarness/NativeAlfredHarness.swift` 一起用 `xcrun swiftc` 编译为 `AlfredHarness.app`，并以随机 UUID 命名临时 stage 目录以避免签名或状态污染。
3. **打包与信息清单**：生成的二进制带有独立的 `CFBundleIdentifier`、`CFBundleExecutable`、`CFBundleName = "DevPilot Alfred Verification"`、`CFBundlePackageType = APPL`、`LSUIElement = true`、`LSMinimumSystemVersion = 14.0`，并用 `codesign --force --sign - --timestamp=none` 自签。
4. **Focus Fixture 辅助程序**：它还复制出 `com.bingooyong.devpilot.alfred-focus-fixture`，用作焦点丢失与恢复测试的目标应用；`LSUIElement` 设为 `false`，使其能正常参与前台激活。
5. **运行与超时**：通过 `open -W -n --stdout --stderr -a ... --args <evidence> [--workflow-window-only] [packages...]` 拉起夹具，最大 120 秒。
6. **结果断言**：只有 `evidence/result.json` 存在且其 `result` 字段等于 `PASS` 才算通过，否则以非零退出码结束，并把证据目录中所有文件复制到 `--output-dir`（默认 `build/evidence/alfred-assistant`）。

本页面涉及的自动化与文档验收点还包括：

| 检查项 | 责任文件 | 验证方式 |
| --- | --- | --- |
| 快捷命令 HUD 布局与七段路由 | `AlfredCommandCoordinator.swift`、`QuickCommandPanel.swift` | 原生夹具断言 |
| 快捷键录制、冲突回滚与恢复默认 | `AlfredCommandCoordinator.swift`、`AlfredSettingsViews.swift` | 夹具 + 焦点 fixture |
| 文件搜索目录授权与回收 | `AlfredCommandCoordinator.swift`、`FileSearchMonitor.swift` | 合成根 + 变更事件 |
| 工作流审批、撤销与编辑弹窗 | `AlfredCommandCoordinator.swift`、`AlfredWorkflowEditorView.swift` | 夹具 + imported fixtures |
| 工作流窗口尺寸、全屏往返与草稿往返 | `AlfredWorkflowEditorView.swift` | `--workflow-window-only` 用例 |
| 工作流 ZIP 导入与 Base64 / UUID / Password 生成器 | `AlfredWorkflowArchiveTests`、`WorkflowDocumentTests` | 指定 `DEVPILOT_ALFRED_FIXTURE_DIR` 后传参运行 |
| Settings 窗口约束 | `AlfredSettingsViews.swift` | 固定宽高 + 手动缩放回归 |
| 应用标识字段 | `Info.plist` | 发布与签名产物核对 |
| 用户入口与安装说明 | `docs/mac-devpilot/README.md`、`apps/mac-devpilot/docs/INSTALL.md` | README 表项与实际路径对齐 |

**小节来源**
- [verify-alfred-assistant.py:1-175](file://apps/mac-devpilot/scripts/verify-alfred-assistant.py#L1-L175)
- [alfred-assistant.md:20-82](file://.trellis/spec/mac-devpilot/native/alfred-assistant.md#L20-L82)
- [Info.plist:1-37](file://apps/mac-devpilot/Apps/MacDevPilot/Info.plist#L1-L37)
- [README.md（Mac DevPilot 文档索引）:1-72](file://docs/mac-devpilot/README.md#L1-L72)

## 故障排查指南
常见问题与对应处理点如下：

| 现象 | 可能原因 | 定位与处理 |
| --- | --- | --- |
| 工作流关键词无候选 | `commandFlags.workflowEnabled == false` | 查看 `setWorkflowEnabled` 与 `executeWorkflowCandidate`，先在设置中启用工作流 |
| 工作流提示需要授权 | 入口不在 `approvedDocumentEntries` 中 | 调用 `approveWorkflowDocumentEntry`，注意 `pendingDocumentApprovals` 与 `sessionID` 必须一致 |
| 工作流提示输入不符合参数 | `entry.validateInput(input)` 失败 | 检查 JSON 输入长度与结构，确认 `WorkflowLibraryError.invalidInput` |
| `@bot` 提示未配置网关 | 未填充 `baseURL` 或缺少会话密钥 | 查看 `saveGatewayConfiguration` 与 `hasStoredGatewayKey` |
| 网关模型列表为空 | 网络超时、鉴权失败、速率限制或端点不可信 | 调用 `testGatewayAndRefreshModels()` 并注意 `GatewayChatError` 分支 |
| 有道翻译失败 | 密钥无效、网络异常或触发敏感内容拦截 | 查看 `runYoudaoTranslation` 的错误分支与 `streamError` |
| 文件搜索无法检索 | 无授权目录、目录不可访问或根身份已变更 | 检查 `chooseFileSearchRoot`、`authorizeFileSearchRoot`、`rootStates.status` 与 `expireroot` |
| 快捷键失效或报错 | 存储损坏、修饰键不完整、系统与自定义冲突 | 使用 `resetCorruptHotKeyStorage` 或 `resetCorruptFileSearchHotKeyStorage` |
| 快捷键变更后仍然冲突 | 未重新触发 `saveHotKeySettings` / `saveFileSearchHotKeySettings` | 确认 `syncPanelHotKeys()` 的注册顺序；录制完成后由实际占用方重新登记 |
| 流式响应长时间无结束 | 流缺失 done 标记或任务被取消 | 查看 `finishStream` 与 `GatewayChatError.streamMissingDone` |
| 独立编辑器空白或无同步 | 缺少 `initialStore`，导致弹出窗口与主窗口各持一份 store | 在 `AlfredWorkflowEditorView` 构造处传入相同的 `WorkflowEditorStore` |
| 工作流测试遗留秘密值 | 切换文档或触发器后没有清掉 `transientCandidate` | 确认 `onClearTransientCandidate?()` 在 `selectedDocumentID`、`selectedTestTriggerID`、`selectedDraft` 变化时被调用 |

**小节来源**
- [AlfredCommandCoordinator.swift:240-380](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L240-L380)
- [AlfredCommandCoordinator.swift:1200-1585](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift#L1200-L1585)
- [AlfredWorkflowEditorView.swift:1-200](file://apps/mac-devpilot/Apps/MacDevPilot/AlfredWorkflowEditorView.swift#L1-L200)

## 结论
`AlfredCommandCoordinator` 是 MacDevPilot 桌面助手的核心协调层。它把原本分散的剪贴板、工具目录、文件搜索、工作流、网关翻译与 `@bot` 查询统一到一条快速命令输入管道中，并以 `commandFlags` 精细控制两个重要能力开关，以 `CommandCandidateItem` 统一承载各类结果行，以 `WorkflowRuntime` 与 `WorkflowDocumentStore` 实现确定型、可批准、可撤销的工作流执行。

本次更新的三个关键点值得再次强调：

1. **快捷键录入闭环**：从 `QuickCommandShortcutRecorderRow` / `FileSearchShortcutRecorderRow` 发出的录制命令，经 `setHotKeyRecording(_:)` / `setFileSearchHotKeyRecording(_:)` 暂停注册，再由 `saveHotKeySettings(_:)` / `saveFileSearchHotKeySettings(_:)` 完成持久化、`syncQuickCommandHotKey()` / `syncFileSearchHotKey()` 再注册以及 `hotKeyErrorMessage` / `fileSearchHotKeyErrorMessage` 的回写；`syncPanelHotKeys()` 保证了录制结束后由实际占用方优先争夺冲突 chord。
2. **工作流编辑器宿主契约**：`AlfredWorkflowEditorView` 不再自行持有 store，而是通过 `hostContext` 接收导入、保存、批准、撤销、测试、导出与 URL provider 等全部宿主能力，并用 `initialStore` 共享同一实例；`WorkflowTestCandidate` 的 `isSecret` 与 `onChange` 清理事件共同保证瞬态调试输出不被泄漏。
3. **验收与用户入口对齐**：`verify-alfred-assistant.py` 以 `libDevPilotCore.a` 为前提，动态汇编应用源码并生成 `AlfredHarness.app`，最终以 `result.json == PASS` 作为验收结论；应用版本以 `apps/mac-devpilot/Apps/MacDevPilot/Info.plist` 的 `CFBundleShortVersionString`（0.1.3）与 `CFBundleVersion`（4）为准，而 Mac DevPilot 文档索引通过 `docs/mac-devpilot/README.md` 指向 `apps/mac-devpilot/docs/INSTALL.md`，引导读者回到应用 README 进入源码构建。

在实践中，最容易出问题的是：
- 误以为工作流入口总是可见——实际上受 `workflowEnabled` 与 `approvedDocumentEntries` 双重约束；
- 忽略 `pendingDocumentApprovals` 的 ticket 与 `sessionID` 隔离机制；
- 忘记文件搜索根目录需要单独授权，或索引处于 `indexing` / `failed` 状态时没有看到提示；
- 认为快捷键一定成功——需要关注 `registrationError`、配置损坏标记以及 `requiresRecovery`；
- 认为复制一定进入系统历史——需要关注 `isSecretTransient` 与 `concealed` 语义；
- 误以为 `CFBundleName` 变更会影响已安装包——已安装的 bundle identifier 才是系统识别主体，`CFBundleName` 主要用于显示名称，但验证夹具仍会使用自身的 `CFBundleName`。

只要按照本页面给出的生命周期、路由映射、质量门禁与故障排查表对照检查，即可快速定位问题并理解该模块的设计意图。