# 实施与验收计划

1. 复核任务、源码和安装包来源，刷新当前 GUI/辅助功能/输入法能力，保存机器信息。
2. 运行与候选匹配的 Core 剪贴板测试、sampler 和 settings/panel harness，避免并发修改同一构建目录。
3. 在临时身份内验证 Carbon 注册、冲突保留、撤销释放，以及 AppKit marked text 等现有缺口。
4. 主会话通过当前可用的原生 GUI 工具执行菜单、焦点、搜索、Return/Escape、中文候选等实际路径。
5. 执行当前可用的权限与辅助功能检查，明确系统隐私、VoiceOver 听觉和物理设备要求。
6. 对精确安装实例采集短窗口 CPU/RSS 和可行的图片栈采样，记录输入及覆盖范围。
7. 对稳定失败进行分类，必要时由 Trellis 实现子智能体修复并运行对应回归。
8. 汇总 verification.md/json，由独立 Codex 检查证据、结论和未通过门禁。按实际结果更新 spec、日志及任务状态。

验证入口在仓库根执行。先构建 Core，再运行依赖其 Debug 产物的原生脚本。

```bash
swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter Clipboard
python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py
python3 apps/mac-devpilot/scripts/verify-settings-window.py --output-dir apps/mac-devpilot/build/evidence/clipboard-acceptance-20261212
git diff --check
```

任务创建与继续执行均已由用户授权。规划在启动前完成本地审阅，若环境阻塞则先完成独立可执行工作并保留实际门禁状态。
