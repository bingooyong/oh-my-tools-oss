# W0 共享合同 v1 与范围审批表

两任务唯一共用定义。上游 `docs/mac-devpilot/DESKTOP-ASSISTANT-LOCAL-BOT-PLAN.md` 第 145–158、265–267 行及 Q-02 优先。下列新增范围待项目负责人 lvyong 审阅，以其明确回复及日期为证，当前 PENDING。审计只评估设计，真实目录读取与新增命令启用前须记录范围批准。开发测试使用合成目录和假凭据。

## 总预算（按阶段累计）

|交付|出站|入站|新增子进程种类|确认面种类上限|新增本地能力|
|---|---|---|---|---|---|
|W0 与本地 DAG、文件 P0（1a 扩展）|0|0|0|2|逐根授权元数据、用户显式打开、定位、复制路径|
|W1（1b）|1 个 HTTPS|0|0|3|凭据引用和只读问答|
|1c 与 P1|沿用 W1|0|0|3|显式文本预览、按根授权的只读工作流查询|

全局同时可见确认最多一个。W0 属 Workflows 任务，App 集成负责人独占工程文件、QuickCommandPanel、SettingsWindowController 滚动侧栏及 ConfirmationArbiter。文件和工作流分别提供子视图。GlobalHotKeyRegistry 先验证偏好冲突，再解除 ClipboardHotKey 和 SmartBreakDetectors 各自 Carbon handler，统一注册和按 ID 分派，保留 Smart Break 独立功能。失败撤销新注册并恢复旧映射，恢复失败显示禁用原因。退出释放。面板只沿用 ClipboardPreferences 热键，默认 nil，沿用 isValid 拒绝系统冲突。菜单始终可达。每个流程只经菜单或面板启动。

默认剪贴板。仅已提交文本开头精确 `/svc `、`/port `、`/tool `、`@bot ` 切换，提议按同规则扩展 `/find `、`/wf `。未完成前缀按字面检索。消费一次前缀及一个空格，余串只交给对应模式。⌃Tab、⌘K、Mode Chip 均可切回纯检索并禁用前缀识别。Tab 循环焦点，组合输入期间按键交还 IME。已有服务、端口、恢复确认或 Smart Break 时沿用 CombineLatest4 优先级，拒绝新展示。仲裁单槽绑定 owner、proposal，400ms 冷却，危险动作禁止 Return。失焦只隐藏，流式会话按 Esc 后经二次确认才取消并释放，锁屏和退出撤销审批、清会话并取消任务。

## 跨任务只读接口

W0 定义 Sendable 值类型，P0 文件模式内部查询，P1 经用户逐根授权才接入 `FileSearchReading.search(_ query: FileSearchQueryDTO) async throws -> [FileSearchResultDTO]`。工作流无预览或动作句柄。

- FileSearchQueryDTO 包含 rootID UUID、generation UInt64、relativePath String、query String、limit Int（1…100）和根的 snapshot FileIdentitySnapshot。
- FileSearchResultDTO 包含 id UUID、rootID UUID、generation UInt64、relativePath String、displayName String、kind FileKind 和目标的 snapshot FileIdentitySnapshot。FileKind 为目录或普通文件。
- 两者均由本地构造器固定 origin 为 ActionOrigin.fileSearch、sensitiveClass 为 strict、localOnly 为 true。FileIdentitySnapshot 记录设备、inode、大小、纳秒 mtime、权限和 owner。每次调用重验授权、根身份、代次及排除规则，失效即拒绝并清除结果。
- 文件来源及衍生值全程留在进程内，所有网关含 onDevice 均拒绝，提案无豁免。其它敏感来源仅限已证明的 onDevice。来源跨轮、跨节点取并集，未知拒绝。网关请求上限 `GatewayLimits.maxRequestBytes = 16_384`，仅 GET /v1/models 瞬时 5xx 可重试一次。详见 Workflows 设计。

## W0 路由验收表

测试中的 `␠` 表示一个 ASCII 空格。路由先判断 marked text、纯检索锁定和当前模式，再判断默认模式前缀。当前模式是目标模式时，所有输入都留在该模式，不执行剪贴板回落。只有 `currentMode == clipboard` 且未锁定纯检索时，才允许命中默认前缀或回落剪贴板。切换模式仅分派输入，执行动作仍需遵守对应模式的交互规则。

|条件或输入|预期结果|
|---|---|
|输入法存在 marked text|交由输入法处理，等待提交再判定|
|纯检索锁定，任意输入（含 `/svc␠demo`）|按完整原文搜索剪贴板|
|已在文件模式，输入 `find␠demo` 或 `open␠demo`|分别选择 Finder 定位或打开，等待 Return 并重验身份|
|已选任一目标模式（含文件），其余全部输入，包括空文本及带全局前缀的文本|原文留在当前模式，禁止二次全局路由|
|默认模式 `/svc␠`、`/port␠`、`/tool␠`、`@bot␠`|依次进入服务、端口、工具、Bot 模式|
|默认模式 `/find␠`、`/wf␠`，扩展已批准并启用|分别进入文件、工作流模式。`/find␠␠demo` 保留第二个空格供文件模式解析|
|当前模式为默认剪贴板且纯检索未锁定，扩展关闭时的两条新增命令、`find␠demo`、`/find`、`/etc/hosts`、`@gmail` 及其余输入|保留完整文本检索剪贴板|

W0 验收在 Workflows 任务的 `verification.md` 统一记录上述输入、实际模式、余串和副作用计数。按阶段记录确认面类别及同时可见峰值，文件任务引用同一份记录。使用合成文本，记录中不得出现真实剪贴板内容。
