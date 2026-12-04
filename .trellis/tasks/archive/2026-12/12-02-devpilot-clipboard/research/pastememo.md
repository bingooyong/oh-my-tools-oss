# Research: PasteMemo 本机安装包与本地源码

- Query: PasteMemo 哪些剪贴板交互、隐私和生命周期机制值得 DevPilot 借鉴？
- Scope: mixed，安装包静态元数据、本地源码、DevPilot Trellis 约束
- Date: 2026-12-02

## Findings

### 来源与证据等级

- `/Applications/PasteMemo.app/Contents/Info.plist` 显示 `com.lifedever.pastememo`、`1.7.10`（build `1`）、最低 macOS `14.0`、`LSUIElement=true`。`file` 检查 `Contents/MacOS/PasteMemo` 和 `pastememo-mcp` 都是 arm64 Mach-O，`codesign --display` 显示主体为 ad-hoc 签名。主体 SHA-256 `18bac3a738d4ba08ee151670940c082f69f61bb8017c4fd426e17f467be062aa`。包内存在 MCP 可执行文件，仅可证明文件随包交付。
- 源码根为 `~/Code/01Code/github.com/bingooyong/PasteMemo-app`。读取 `.git/HEAD` 指向 `develop`，分支引用为 `1dbe34cbe23f7e3215405c4b80b59c4c8d85995d`。下面的行号指向当时读取的本地工作树。上游项目与许可证见 `README_zh.md:223`、`:225`、`LICENSE:1`。PasteMemo 的 Swift 6、macOS 14 起点见 `Package.swift:1`、`:8`，引入 `PermissionFlow` 并单设 `pastememo-mcp` 可执行目标见 `Package.swift:9`、`:28`。DevPilot 可按自己的抽象实现最小交互。源文件或资源复用属于单独的许可证归属审查。

### 可复用的产品行为

| 事实或声明 | 证据 | DevPilot 取舍建议 |
| --- | --- | --- |
| 历史支持全文搜索、固定、类型和来源筛选，快捷面板以搜索、方向键、回车和数字快捷动作组织 | `README_zh.md:58`、`:69`、`:114`，`Sources/Views/QuickPanel/QuickPanelView.swift:1097`（粘贴或复制） | 首版实现键盘可达的搜索、上下选择、回车执行明确标注的动作、Esc 退出和固定项。菜单始终可打开面板。另行定义可配置的全局热键和冲突状态。 |
| 定时器每 0.5 秒看 `changeCount`，开启时先建立基线，暂停移除定时器及切换观察者 | `Sources/Engine/ClipboardManager.swift:7`、`:80`、`:98`、`:132` | 将轮询收口到一个 App 控制器。按代际使旧回调失效。保持同一计数无正文读取、无存储、无 UI 发布；恢复时重建基线。轮询只看得到采样时的最新状态。 |
| 自写标记与计数共同防止重新采集。标记检查覆盖各 pasteboard item | `Sources/Engine/ClipboardManager.swift:132`、`:1270`，`Sources/Engine/NSPasteboard+PasteMemoMarker.swift:3`、`:28` | 自写数据使用 DevPilot 命名空间。竞争写入按变化 ID 判别，避免把别的应用紧随发生的复制误吞。用隔离 fixture 实测 Alfred/PasteMemo 同开时的互相采集，跨产品标记兼容另行确认。 |
| 先筛选 transient、concealed、auto-generated、部分密码管理器类型，并以推定来源匹配忽略应用。其余匹配敏感启发式的条目设置标志后仍可能写入持久化历史 | `Sources/Engine/ClipboardManager.swift:146`、`:171`、`:179`、`:224`、`:236`，`Sources/Engine/SensitiveDetector.swift:12`、`:26`，`README_zh.md:89` | 菜单清楚说明采集范围、启停、历史留存与删除，默认关闭采集。先按所有 item 的类型与候选应用排除，再读取有白名单的文本。识别出的敏感内容在建模、日志和存储之前丢弃。启发式有漏检和误判。前台 app 是采样线索，切换边界可将来源设为未知，排除策略应覆盖已知前后候选。 |
| 粘贴动作先写剪贴板，随后延时发送合成 ⌘V。应用保存打开面板前的前台应用，快捷面板支持只复制选中内容 | `Sources/Engine/ClipboardManager.swift:1075`、`:1547`、`:1588`，`Sources/Views/QuickPanel/QuickPanelWindowController.swift:156`、`:163`，`Sources/Views/QuickPanel/QuickPanelView.swift:99`、`:1858` | 复制回剪贴板可作为无需辅助功能授权的基础动作。若首版要求直贴，须由用户单独启用，在发送前验证原目标进程身份、激活状态、面板会话以及写入代际。失败保留可手动粘贴的提示。延时到账不等于目标已接收到输入。 |
| 快捷面板基于 AppKit `NSPanel`，设置跨 Space / fullscreen auxiliary。全局快捷键使用 `RegisterEventHotKey`，临时数字快捷键有注销清理 | `Sources/Views/QuickPanel/QuickPanelWindowController.swift:196`、`:283`、`:305`，`Sources/Engine/HotkeyManager.swift:228`、`:291`、`:303` | 借鉴功能入口，在 DevPilot 内验证菜单现有窗口、Smart Break、全屏与目标焦点。只登记单个用户配置快捷键，记录冲突时的 OS 返回状态，面板局部的导航按键由窗口处理。 |
| SwiftData 模型和物理 SQLite 派生索引相结合，搜索在 80ms 防抖后查询有限一页，按空白切词，按 `LIKE` 组合各字段。历史有去重、按时间过期，Pinned 和特定组例外 | `Sources/App/PasteMemoApp.swift:306`，`Sources/Engine/ClipItemStore.swift:25`、`:266`、`:372`，`Sources/Engine/ClipboardManager.swift:224`、`:928`，`Tests/CleanExpiredItemsTests.swift:16`，`Tests/SearchTokenizerTests.swift:29` | 首版先为数量、单条字节和总容量都有上限的存储设计单一所有者。固定项仍受硬上限约束。搜索对中文、路径、标点与大小写有明确语义。独立保存历史和设置，对存储故障显示降级状态。无需耦合 DevPilot 到 SwiftData 的物理表结构。 |
| 图片、文件、网页元数据、规则写回、接力、MCP 和备份将剪贴板扩展至其它 IO 和应用 | `README_zh.md:49`、`:76`、`:82`、`:95`，`Sources/App/AppDelegate.swift:97`、`:102`、`:106`，`Sources/Models/ClipItem.swift:129`、`:144`、`:165` | 可把文本、链接字面值、代码作为首版主体。图片/文件、自动执行、模拟回车、联网预览和 MCP 各自要先定义输入、目标与数据边界。 |

### 相关 DevPilot 规范与高价值实验

- `.trellis/spec/mac-devpilot/native/index.md` 和 `contracts.md:11` 规定 Swift 6/macOS 14 以及 Views 与 IO 分离。沿用 App 层拥有 AppKit、Core 层拥有去重、过滤、保留等可纯测策略的分工。
- 现有 `smart-break.md` 对同步关闭窗口、取消任务和卸载订阅有契约。剪贴板模块以同样的生存期纪律纳入协调器，并测试前后台和实际进程退出。`service-catalog.md:55` 给出 idle 发布去重先例，剪贴板需要独立的空闲轮询、无 Disk IO、无发布和 CPU 增量实测。
- Apple API 参考 [NSPasteboard.changeCount](https://developer.apple.com/documentation/appkit/nspasteboard/changecount)、[preflight access](https://developer.apple.com/documentation/coregraphics/cgpreflightposteventaccess()) 和 [NSWorkspace 前台应用](https://developer.apple.com/documentation/appkit/nsworkspace/frontmostapplication)。采集策略的关键实验是待验证的 pasteboard 访问授权与权限断点、轮询中的读前读后代际竞争、面板关闭后焦点、剪贴板管理器共存和睡眠恢复。

## Caveats / Not Found

- 安装包未运行，未读取任何真实剪贴板、历史、应用偏好、用户资料及辅助功能授权状态。没有证据把安装包与本地 `develop` 引用识别为同一构建。工作树未做清洁性验证。
- `README_zh.md` 描述产品功能，源码锚点证明当前工作树中的路径。面板外语文案、权限提示、远程桌面及 Finder 目标的行为仍需在 DevPilot 的受控夹具验收。0.5 秒和 30ms 为参考产品参数。
- 来源启发式的实现会在激活观察回调里更新 `appBeforeSwitch`。因此仅凭变量名和注释无法证明它可靠地把切换时的板内容归因给上一个进程。DevPilot 的采样与排除契约应以真实边界测试为准。
