# 实施计划

1. 读取spec与现有Core，接口按design冻结；先做相应Core负向/行为测试，完成状态服务。
2. UI负责人实现两个功能卡片、Settings/启动配方与可测试dashboard model，复用已实现Core；不过度扩展DP05生命周期。
3. 串行跑Swift测试，修复编译/并发/状态问题；独立trellis-check复核。
4. Debug/Release×arm64/x86_64构建、独立universal包与bundle校验；不替换运行中App。
5. 更新验收/traceability/spec/handoff；两个任务分别验收，--no-commit归档。

范围：约3个Core实现文件+dashboard model和App界面及其测试，按两个任务的文件所有权并行。无新依赖、无Shell执行、无日志token/profile读取、无真实服务变更、无commit/push。

用户追加视觉验收：参考 CC Switch 整理原生列表与设置，重新做 App/UITests 编译、浅/深色离屏截图检查，再更新通用包。Core 全量 144 tests 通过；纯 View 修改不无故重跑无关测试。
