# 文件搜索实施计划

## 阶段 1 契约与核心
1. W0 通过后实现 FileSearchRoot、FileSearchQuery、FileSearchResult、FileSearchProvider 和 FileActionExecutor，按共享合同核验来源与身份。
2. 实现纯查询解析、路径规范化、匹配评分、排序、截断和 generation 过滤。
3. 实现 synthetic root 的有界异步枚举、取消、权限/符号链接/文件身份校验。
4. 增加 Core 单测和性能夹具，不接真实用户目录。

## 阶段 2 原生接入
1. 在组合根注入独立 `FileSearchModel` 与统一 QuickCommand `find` mode。入口依赖 Q-01 的 A′ 面板/热键合同，在 shell 与 `GlobalHotKeyRegistry` 交付前保持 BLOCKED，不添加第二个快捷键。
2. 在 W0 提供的设置侧栏挂载根目录选择、排除规则、索引状态和重建操作。P1 将同一 provider 接到 W0 的 FileSearchReading，正文预览只接入本任务的 FilePreviewReading。
3. 实现导航、键盘与 IME、元数据卡片、复制路径及焦点恢复。
4. 接入打开和 Finder 显示，动作前二次校验。

## 阶段 3 验收
从 apps/mac-devpilot 运行 `swift test --package-path Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter FileSearch`、`bash scripts/verify.sh unit`、`bash scripts/verify.sh build`、`git diff --check`。新增 FileSearchPerformanceTests 按设计输出 performance.json，并新增 security-matrix.json，按 docs/oh-my-tools-v2/RESOURCE-ACCEPTANCE.md R-01..07 记录资源，路径安全使用 FS-SEC-01..12 独立命名空间。运行前检查 `swift-format`，工具缺失时在证据中标记 NOT_RUN。逐测未授权零读取、前缀碰撞、链接环、多硬链接、跨卷、换根、撤权、预览中替换、关闭后迟到结果、超限及空格 IME。真实授权、Finder、VoiceOver、macOS 14、Intel 单独留证。

## 依赖与禁止
实现依赖当前剪贴板任务的面板生命周期经验和 Phase 0 隐私规范。Workflow 任务必须先冻结共享 `ActionOrigin`、确认仲裁和本地文件搜索调用协议，文件搜索实现不得反向修改 Workflow runtime。不要修改剪贴板 repository、服务 catalog 合同、用户真实文件或未授权系统设置。

## 预览与路径验收
MVP 只展示元数据。正文预览属于 P1，必须复用同一身份快照和敏感硬排除，单次读取 <=4 MiB，文本片段 <=256 KiB，脱敏失败不显示正文。性能证据写入 `apps/mac-devpilot/build/evidence/FileSearch/`。

## 分阶段验收证据
- 入口证据引用 W0 的 `QuickCommandPanel`、`GlobalHotKeyRegistry`、`ConfirmationArbiter` 单元测试，文件搜索提交不得改动设置窗口或注册热键。
- P1 单测 FilePreviewReading 前后身份复核、读取中替换、脱敏失败与零正文展示。
- build/evidence/FileSearch/ 下 performance.json 与 security-matrix.json 按架构分组，记录 commit SHA、OS、CPU、架构、拓扑、缓存状态、样本数、原始值、失败、phys_footprint、心跳、状态与原因。缺硬件记 NOT_RUN，交叉编译不能替代实机。

运行 `xcrun --find swift-format` 后对变更 Swift 文件执行 `xcrun swift-format lint --strict`，缺工具记录 NOT_RUN 及原因。资源证据按 R-01..07 分项记录同配置基线、实测、差值和状态。

按 [W0 总预算与命令表](../12-12-alfred-workflows-openai-gateway/research/local-bot-plan-summary.md) 验收，1a 两类、1b 起三类确认面，同时单槽。文件模式提交必须把普通文本、`find ` 和 `open ` 都交给文件搜索处理，禁止回落剪贴板。默认剪贴板回落只允许发生在未锁定的默认剪贴板模式。范围批准前禁用 `/find ` 和 `/wf `，流程无独立热键。仅进入文件模式后解析 `find ` 定位子命令。

按 W0 字段表编译验证两个 Sendable DTO 及 FileSearchReading，断言内嵌 DTO 投影相等。P1 独立 Sendable 协议 FilePreviewReading 仅提供 `preview(_ result: FileSearchResultDTO) async throws -> String`，返回已脱敏文本。
