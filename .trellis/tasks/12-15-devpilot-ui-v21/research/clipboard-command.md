# 剪贴板与快捷命令基线

基线为 main 379a639 上的 2026 年 12 月 15 日脏工作树。已读取 C01–C07、K01/K02/K06、S05 的 PNG/SVG 对及令牌、原型、Review。剪贴板采样、缓存、快捷窗口焦点及其测试已有未提交改动。基线证据在 /tmp/devpilot-panel-orca.ZFh6Er 的 preview-r2-final.log、sampler-r2.log、windows-check5.log、settings-final3.log 及 images-report.md、windows-report.md。前台测试由协调者串行执行。

| Review | 旧入口、状态与副作用 | V2.1 入口 | 回归及证据 |
|---|---|---|---|
| F-C01 | ClipboardSettingsView.captureSection/statusSection → ClipboardController 的启停、图片、暂停 15 分钟、恢复及系统权限。启用先确认，图片由 PNG 限额及原排除策略约束 | S05 历史采集、状态及暂停；C 面板原权限动作 | sampler-r2；关闭、权限拒绝、会话暂停、合成敏感样本 |
| F-C02 | storageSection/cleanupSection/perform → setStorageMode、setRetention、clear、resetDisk；落盘回会话、重置及清空先确认；固定项免期限；Session 固定项退出即失 | S05 保存与清理；C 底栏持久状态和更多菜单手动落盘 | sampler-r2、clipboard-core.log；确认取消、失败恢复、持久读回 |
| F-C03 | exclusionSection/newExclusion/addExclusion → normalizedExclusions 和 updateExclusions；上限 100，内置保护，来源仅按前台推断 | S05 隐私侧栏，展开默认项，加号展开原输入与添加，保留移除 | sampler-r2；重复、空值、非法 ID、默认 ID、自定义移除 |
| F-C04 | ClipboardHotKeyRecorder / setHotKey → Carbon 注册；仅成功或移除才更新偏好；失败时仍显示原登记 | S05 实际绑定摘要与管理入口；ClipboardShortcutSettingsRow 供 K03–K05；无跳转注入时仍内联 | sampler-r2、windows-check5；取消、冲突、回滚、仅恢复当前项 |
| F-C05 | ClipboardPanelController.show / controlTextDidChange / filteredEntries、ClipboardHistoryView.filterBar；查询按 searchableText，类型和固定求交集；最近复制排序 | C01–C07 顶栏筛选、数量、滚动列表、空结果重置；设置与快捷命令沿协调器动作 | settings-final3；窄窗、十余条滚动、查询、筛选交集 |
| F-C06 | rowMetadataSubtitle/previewFooter；时间来自 copiedAt，来源来自 sourceBundleID 的本地查找；尺寸、PNG 字节、文本 UTF-8 字节、字符和 CR/LF 行数、isPersisted | C01–C04 两列摘要，底栏详情 | 合成中英文、emoji、CRLF、PNG、来源为空 |
| F-C07 | actionRow → setPinned、delete、saveToDisk 及 copySelected；忙态屏蔽；图片预览结果独立于 pasteboard.restore | C01–C05 固定/删除直达及更多，C04 有界重试，仍走原始复制 | preview-r2-final；坏 PNG、缺字节、复制失败、手动保存 |
| F-C08 | textPreviewContent 使用原文本，copySelected → ClipboardController.copy；恢复还原字节和自写标记 | C01/C02/C07 排版与原文，普通文本亦可选，显示与复制独立 | 合成标题、引用、代码、长行、CRLF、网络链接清理、复制完整 UTF-8 |
| F-C09 | ClipboardHistoryPanel.sendEvent/performKeyEquivalent，quickCopy、moveSelection、PanelFocusTarget；上下键、回车、⌘C、⌘1–9、Esc；Carbon 消费对应本地键 | C 面板原监听和键帽，IME 候选与选中文本优先 | settings-final3、windows-check5；第九项、空结果、切窗、焦点 |
| F-K01 | QuickCommandPanelController.show、notifyLiveQuery、QuickCommandRouter、AlfredCommandCoordinator.updateLiveInput；默认 clipboardSearch 是自动路由并展示目录，锁定后仅剪贴板，普通查询交给历史；⌃Tab 和 ⌘K 锁定 | K01/K02/K06 分段，保留手动锁定输入和无前缀路径 | windows-check5；中文输入、前缀、无前缀、错误、切换、关闭 |
| F-K02 | PanelRouter 识别 /svc、/port、/tool、@bot；/find、/wf 各自启用才识别。AlfredCommandCoordinator 对 /svc、/port 仅导航；文件走授权根、目录导航与原 open/find/~ 查询；/pet 沿已有切换；网关与工作流沿既有策略 | K01/K06 真实候选与原 onExecutePrimary/onTargetSubmit | windows-check5；独立功能开关、文件授权目录和选择器、网关无配置、工作流诊断 |
| F-K03 | BuiltInToolsEngine 和 AlfredCommandCoordinator 提供 tr/yd、pwd/PIN、b64/b64d、url/urld、=/calc、json、ts、uuid、hash、jwt；候选和复制仍按原 secondaryAction、copyValue、isSecretTransient | K01/K06 候选、徽标、输出区，复用动作 | 流式、次级动作、密码跳过历史、转换异常、格式切换见原 harness/Core |
| F-K04 | QuickCommandPanelController.handleKey / NSTextViewDelegate、executePrimary/Secondary、copySelected；数字按可用索引，IME 和编辑区选区优先；流式 Esc 取消 | K 底栏动态键帽、结果选中和真实主按钮 | windows-check5；重复按键、Esc 取消、数字及次动作 |
| F-K05 | GlobalHotKeyRegistry、ClipboardPreferences、QuickCommandHotKeyPreferencesStore 及独立文件/休息入口；数字绑定为面板作用域，非编辑中的 Ctrl Tab 切换至剪贴板 | K03–K05 由协调者；S05 绑定摘要；K 底栏继承已注册剪贴板数字冲突 | sampler-r2、windows-check5；同域冲突、回滚、单项恢复、真实注册 |
| F-A02/F-X02/F-X03 | NSPanel 非激活，ClipboardPanelController/CmdController 窗口转交、失焦与文件选择器恢复；MacDevPilotApp.canShowPanel 仲裁 | 两个原控制器，精确主题和内容尺寸，复用跨面板回调 | windows-check5；外部 fixture、设置在后、原应用复原、选择器取消 |

设计内容尺寸为 C01–C07 1100×740，列表 375、行 62，K01/K02/K06 854×698，行 63，S05 1280×800 管理宿主。C03/C04 对应图片已载入和不可预览两态。C05/C06 分别由固定和实际查询产生，C07/K06 由晴空主题产生。S05 使用当前持久状态、真实快捷键和当前采集权限。图中的示例记录、假排序、示例快捷值和演示字样仅属参考。

## 验证记录

- Swift 6 macOS 14 arm64 使用 complete strict concurrency 和 warnings-as-errors 编译三个视图与合成夹具。离屏运行退出码 0，写出 11 张同逻辑尺寸的 PNG。离屏测试将相同的原生内容视图挂入无标题栏的测试容器，实际面板的 AppKit 层级、输入法和焦点由综合测试覆盖。
- `verify-clipboard-preview.py` 退出码 0，32 个断言通过。检查了两层缓存、颜色和透明度、并发等待与取消。日志在 `/tmp/devpilot-clipboard-command.c1W7fS/preview-harness-final/clipboard-preview-result.json`。
- `verify-clipboard-sampler.py` 退出码 0，56 个断言通过，日志在 `/tmp/devpilot-clipboard-command.c1W7fS/sampler.log`。
- 离屏截图位于 `/tmp/devpilot-v21-clipboard-fix/actual/`。夹具核对持久状态、损坏 PNG 解码失败且仍可复制其原始字节、Markdown 的脚本和外部资源边界、原文 UTF-8 复制及 K01/K02 的候选数量。C03 必须从编译后的资源目录载入 1586×992 的 `DevPilotNightFlight`，注册文件和设计包的 Night-Flight.png SHA-256 一致。
- 旧版 C01–C07、K01/K02/K06 的 PNG 顶部 64 像素透明，对应 AppKit 标题栏的 32 pt 安全区。新版 `NSHostingView.safeAreaRegions = []` 让视图覆盖完整面板。使用同一 2× 位图实现捕获现有标题栏窗口与无标题栏夹具，两者顶部中心均不透明。只替换这十张截图和对比图，夹具现在检查顶部中心像素。将旧版面板源码放入隔离测试时，夹具在 C01 报出标题区缺失并返回退出码 1。
- 综合设置窗口测试通过合成剪贴板的输入法、回车复制、原窗口焦点恢复、快速选图与类型过滤。双击手势仍使用原来的 SwiftUI `TapGesture(count: 2)` 路径，前台鼠标双击未单独重测。
- Swift 格式严格检查及 `git diff --check` 通过。按基线源文件提取了 40 个可达性标识，当前源码均保留。工作台初始目录实际有 14 项。原历史模型没有图片文件名，列表按原有尺寸和字节信息展示图片。
- 全应用新一轮构建、品牌资源截图、前台焦点与快捷键由协调者串行执行。S05 打开历史及 K02 按精确历史条目落位依赖设置和应用协调器注入；已有带查询打开历史的路径仍可用。

| 图号 | 离屏尺寸 | 状态与差异 |
|---|---:|---|
| C01 | 2200×1480 px | 排版长文、8 项；使用真实原文、复制和元数据菜单 |
| C02 | 2200×1480 px | 选中原文，原样字节另用命名剪贴板核对 |
| C03 | 2200×1480 px | 图片筛选、PNG 详情和真实本机保存状态 |
| C04 | 2200×1480 px | 仅有 PNG 头的合成历史；显示失败和重试，同时保留复制和更多 |
| C05 | 2200×1480 px | 两条真实固定记录 |
| C06 | 2200×1480 px | 真实查询只匹配一条；前台编辑焦点环待联合验收 |
| C07 | 2200×1480 px | 晴空配色及同一真实历史 |
| K01 | 1708×1396 px | 默认命令目录 14 项并首屏展示 8 行 |
| K02 | 1708×1396 px | 剪贴板模式展示 8 条真实合成历史 |
| K06 | 1708×1396 px | 晴空配色及同一命令目录 |
| S05 | 2560×1600 px | 真实采集、磁盘、固定期限提示、排除规则及快捷键注册摘要；打开历史需宿主传入动作 |
