# Research: Alfred 5 剪贴板历史与片段

- Query: 已安装 Alfred 5 的哪些交互可迁移到 DevPilot 剪贴板，哪些需要单独评估隐私或系统权限？
- Scope: mixed，读取本地 bundle 静态元数据和 Alfred 公开文档。
- Date: 2026-12-02（Asia/Shanghai）。

## Findings

### 本机证据

| 检查对象 | 观察结果 | 证明范围 |
| --- | --- | --- |
| `/Applications/Alfred 5.app/Contents/Info.plist` | `CFBundleName=Alfred`，`CFBundleIdentifier=com.runningwithcrayons.Alfred`，`CFBundleShortVersionString=5.5`，`CFBundleVersion=2257`，`LSMinimumSystemVersion=10.14`，`LSUIElement=true` | 文件声明的版本与运行形态。Alfred 官方变更日志将相同版本及 build 列为 2024-03-18。 |
| `file '/Applications/Alfred 5.app/Contents/MacOS/Alfred'` | Mach-O universal，arm64、x86_64 | 包内主程序的架构。 |
| `codesign -dv --verbose=2 '/Applications/Alfred 5.app'` | `Authority=TNT`、`TeamIdentifier=not set` | 签名展示信息。此安装包的发布者身份未由这次检查验证。 |
| `Contents/Frameworks/Alfred Framework.framework/Versions/A/Resources/` | 可见 `AlfredFeatureClipboard.nib`、`AlfredFeatureSnippets.nib`、`AlfredWorkflowOutputClipboard.nib`、`AlfredWorkflowTriggerSnippet.nib`、`Clipboard.alfredworkflow` 和 `Snippet Triggers.alfredworkflow` | 静态功能资源的存在。 |

[Alfred 5 官方变更日志](https://www.alfredapp.com/changelog/v5/)

### 公开行为和 DevPilot 取舍

| Alfred 公开行为 | DevPilot 设计输入 |
| --- | --- |
| Clipboard History 属于 Powerpack，默认关闭。开启时按文本、图片、文件链接类型选择，保留期提供 24 小时、7 天、1 个月、3 个月。 | 首次主动启用，首版可选纯文本和有限保留期。类型独立设计，图片和文件以后按保留、容量与安全约束扩展。 |
| 经自定义热键或关键词打开 Clipboard Viewer，输入原文词或短语实时过滤，滚动浏览。`⌘C` 复制选中项，Return 默认向前台应用粘贴，直接粘贴可关闭。 | 菜单项和可配置快捷键都可以进入独立面板。搜索框初始焦点，方向键选择，Escape 关闭。保持「复制」与「粘贴到上一应用」语义明确。首版可以让 Return 执行明确可见的复制，直接粘贴另作可选阶段。 |
| `clear` 支持清除最近 5 分钟、15 分钟或全部历史，`fn+⌫` 删除单条。 | 首版单条删除与全量清空参考同一操作层，按时间清除可以补充到后续。清空须清楚表达是否含用户主动收藏。 |
| 高级设置支持最大文本体积、忽略应用列表，默认忽略 macOS Passwords、1Password 和 Concealed 内容。 | 策略先检查有把握的来源和受保护类型，随后才读取可持久化正文。提供暂停捕获、可编辑应用排除和容量上限，说明来源判断和第三方标记只能降低风险。 |
| `⌘S` 可从选中历史创建长期片段，也可在设置中新建。Snippets 支持集合、纯文本、富文本、动态占位符和关键词浏览。 | 采用显式「收藏」或「另存为片段」。历史与主动收藏拥有独立生命周期。首版可只保留纯文本和标题，「访问时搜索/复制」已经覆盖常用语重用，集合和占位符可未来评估。 |
| 关键词自动展开另行打开，安全文本框中停止展开，提供应用例外。Snippet 可同步或导出，双击 `C` 合并文本也必须单独启用。 | 文本展开、跨设备同步、导出、自动合并各有不同的权限、泄露面和用户预期，适合作为独立后续议题。 |
| 权限指南将 Accessibility 用于展开与模拟按键，排障文档把 Accessibility 作为 Alfred Clipboard History 的使用前提。排障文档称历史使用本地数据库，Snippets 单独保存。 | DevPilot 的访问路径必须分别验证。避免由某个竞争产品的整体设置推导 AppKit 读写的系统授权要求。直接粘贴如需模拟按键，另设显式开关、可核对目标、权限拒绝和焦点变化时的复制退路。 |

[Clipboard History 使用](https://www.alfredapp.com/help/features/clipboard/#clipboard-history) · [剪贴板高级设置](https://www.alfredapp.com/help/features/clipboard/#advanced) · [剪贴板合并](https://www.alfredapp.com/help/features/clipboard/#merging) · [创建片段](https://www.alfredapp.com/help/features/snippets/#creating-snippets) · [片段自动展开](https://www.alfredapp.com/help/features/snippets/#expansion) · [权限指南](https://www.alfredapp.com/help/getting-started/permissions/) · [排障](https://www.alfredapp.com/help/troubleshooting/clipboard-history/)

### DevPilot 接入提示

- 已有 `MenuBarExtra(.window)` 和 `@MainActor` 应用级 coordinator，适合作为显式入口与 controller 持有点。服务面板可以只拥有打开剪贴板的意图，历史列表、轮询与持久化留在各自控制器或存储边界。无变化轮询遵从现有零发布原则。来源 `apps/mac-devpilot/Apps/MacDevPilot/MacDevPilotApp.swift:10`、`:83`、`.trellis/spec/mac-devpilot/native/service-catalog.md:55`。
- 核对已有 DevPilot 自写项。`PortsViewModel` 用 general pasteboard 写端口/PID，从历史再次复制时需要明确避免重新收录，现有业务复制则应有显式策略，不能简单对整个 DevPilot bundle ID 做不加区分的去重。来源 `apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift:514`。
- Settings 规范保持 accessory 形态和窗口复用，只在显式动作中激活。剪贴板面板要单独验证菜单转场、前台焦点与键盘导航。来源 `.trellis/spec/mac-devpilot/native/lifecycle-settings.md:34`、`.trellis/spec/mac-devpilot/native/contracts.md:10`、`:16`、`:53`。

## Caveats / Not Found

- Alfred 帮助页是调研日可访问的厂商公共文档，未标记为 5.5 build 2257 的固定快照。当前功能说明不能证明该本机 build 的逐项默认值或 UI。
- 本次访问局限于 bundle 声明、签名展示、资源文件名和公共文档。应用启动、授权、用户数据、实时剪贴板、Powerpack 状态、实际 UI 交互和实现内部均没有观察证据。
- 公开功能文档支持产品行为对比，系统权限、标记含义和 AppKit API 的可行性仍需依据平台文档及 DevPilot 的隔离实验验收。
