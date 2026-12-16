# 分阶段执行

- [x] 控制器与面板接入定向粘贴、队列和手动降级。演练失效、目标变化、写入失败、睡眠及连续调用。
- [x] Core 变换和预览联调，测试边界、中文、多行、错误与原文保护。
- [x] 工作流和 Bot 草稿联调，验证拒绝越权、取消、执行与内容隔离。
- [x] 运行 swift test 的剪贴板及工作流子集，verify-clipboard-sampler.py、预览、快捷键和 Alfred 相关回归，执行 Debug 构建、swift-format lint --strict、git diff --check，核查独立审查结果并更新规范与验收。逐阶段可撤回相关入口，无存储回滚。

窗口回归执行结果、实机条件与复查范围见[验收记录](acceptance.md)。
