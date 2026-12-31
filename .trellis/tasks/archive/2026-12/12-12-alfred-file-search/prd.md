# Alfred 文件搜索复刻规划

## 目标
在 Mac DevPilot 中规划 Alfred 风格的本地文件搜索、目录导航、预览与文件动作能力，参考 `morluto/rea` 的证据驱动逆向流程和 Alfred 公开行为文档。

## 当前已确认
- Alfred 文件搜索覆盖关键词搜索、`/` 根目录导航、`~` 用户目录导航、`*` 通配、文件内容搜索、文件类型与搜索范围配置、排序、预览、文件缓冲区、最近文档、打开与 Finder 中显示。
- 现有 ClipboardPanel 提供输入法、焦点和面板生命周期参考。Workflow 任务 W0 负责新建统一入口。
- REA 适合记录目标行为、证据、限制和重建测试，不等于直接复制其代码或许可证内容。
- MacDevPilot 当前无 App Sandbox entitlements，文件搜索不能依赖 security-scoped bookmark，也不能为文件搜索开启沙箱。
- A′ 单面板和全局热键合同尚未在源码实现，因此文件搜索先作为统一 QuickCommand mode 的契约，不启动第二个全局热键或独立常驻面板。

## 交付范围
- P0 在统一面板内按名字、相对路径、类型查找，导航、排序、查看元数据、打开、定位和复制路径。P1 增加主动正文预览和 Workflow 只读调用。
- P2 在所选目录内用 Spotlight 支持 `in ` 内容搜索与标签，验收覆盖索引缺失和撤权。文件缓冲区、最近文档和批量操作另立任务，届时覆盖多选部分失败与确认流程。
- `/` 和 `~` 是虚拟导航令牌。全盘和整个主目录超出首版范围。
- MVP 采用内存索引快照，不持久化用户文件索引。新增本地文件访问信任面登记为 `Outbound=0`、`Inbound=0`、`Subprocess=0`，但属于新增本地读取能力，必须在实现任务验收中单独记录。

## 规划验收
- 形成 `design.md`、`implement.md`、`implement.jsonl`、`check.jsonl`。
- 明确索引生命周期、查询契约、权限/排除目录、性能预算、键盘交互和失败矩阵。
- 异构复核记录见 `../12-12-alfred-audit/rounds/`。权限越界、数据泄漏、无法执行的冲突为 High，须清零。Medium 指派阶段及验证，缺审计通道记 NOT_RUN。

## 门禁
文件搜索的统一入口依赖 W0 QuickCommandPanel/GlobalHotKeyRegistry 和设置导航交付。P0 不读取正文，不启用全盘访问，不创建第二热键。规划通过不代表本地索引或真实 GUI 已实现。

两任务入口、授权、来源、DTO 和累计预算统一见 [W0 合同](../12-12-alfred-workflows-openai-gateway/research/local-bot-plan-summary.md)。
