# 实施计划

1. WP0：工程审计；Apple API/SDK 与三个参考项目研究，记录实际能力与限制。
2. WP1：本 PRD/SDD、共享接口、UI 规范与验收矩阵；用户本轮已授权从审计到实现，不再索取过程性许可。先审阅规划产物再开发。
3. WP2：独立 Core 配置/存储/调度/历史，确定性时间、状态竞争和迁移测试。
4. WP3：App 公开 API 检测、Smart Pause 和生命周期控制；不访问服务 runtime。WP2/3 接口冻结后并行。
5. WP4/5：overlay、设置/菜单、coordinator wiring；Xcode project 和旧 harness source list 由集成负责人统一修改。
6. WP6：独立 review/fix；核心全量、Swift6 strict、Debug/Release universal、bundle 检查、隔离原生窗口+真实传感器 probe、CUA 交互；硬件未知记待验证。
7. docs/SMART-BREAK.md、测试/缺口报告、候选构建产物（不安装/发布），更新 spec/HANDOFF；任务状态反映验收缺口。

## 验证

- swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel --filter SmartBreak，然后完整 Core。
- apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local 和 Release；负责人串行 build，避免共享缓存竞争。
- 新 verify-smart-break.py 构建隔离原生 harness，读真实传感器并验证窗口、关闭、重启、按键、退出；严格时限、自身 cleanup。
- swift-format lint --strict、Python Ruff、git diff --check；payload 无新用户路径/运行态数据。
- camera-active、mirror-on、外接布局、sleep/wake、AX granted 需现场条件；未观察则 NOT RUN。不更改宿主显示/会议/锁定状态来强造验收。
