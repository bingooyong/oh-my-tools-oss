# 实施与验收

1. 并行以独占文件实施 Core 存储、ClipboardPanel 与 ClipboardSettingsView，协调者负责偏好、控制器、清理及原生测试。以隔离数据库、具名剪贴板验收。确认页边界、混合记录、搜索与重启加载。
2. 集成后检验上限持久化和警告、事务清理、陈旧确认、退出与重启。运行 swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --filter Clipboard，再运行采集、预览和设置窗口验证脚本。对照合成压力数据记录时延及内存。
3. 独立检查、修复、严格格式及 Xcode Debug 构建，更新通用规范和验收记录。异常回滚使用代码基线和隔离备份，保留真实存储和工作区。
