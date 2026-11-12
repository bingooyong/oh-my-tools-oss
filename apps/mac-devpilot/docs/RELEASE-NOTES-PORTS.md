# Mac DevPilot Ports 本地发布说明

日期：2026-11-11。**0.1.0（build 1）Release 通用版已完成本地打包、安装和启动**；[交付记录](evidence/Ports/delivery.json)结果为 PASS。

## 新增功能

- 菜单新增“服务 / 端口”切换，菜单栏继续只显示锤子图标。
- 查看当前权限可见的 TCP LISTEN，按端口、进程名称或 PID 搜索；支持详情、收藏和“全部 / 我的 / 关联 / 收藏”筛选。
- 普通进程结束默认关闭；在设置中开启并保存后，仍需逐次确认准确目标及全部影响端口。只发送一次正常结束请求，最多等待 5 秒并复查，不自动强杀。
- dsh 端口冲突可进入占用详情；已核验关联的 dsh 使用原有服务停止流程。现有 Colima/dsh 启停和自启配置保持独立。
- 端口设置支持扫描间隔、显示项、保护端口和本地操作记录保留期限。损坏或未知版本配置保留原值，恢复默认需明确确认并保留完整备份。

## 范围与验证

Core **393 tests / 38 suites**、Debug/Release × arm64/x86_64 编译、静态和 bundle/helper 检查通过。独立合成数据 App 的实际菜单、精确选择、冲突导航、键盘确认/取消及浅深色视觉验收通过；真实服务停止集成只使用私有 tmux 和自有动态端口夹具。详见[验收记录](ACCEPTANCE.md)与[机器证据](evidence/Ports/verification.json)。

只提供当前权限可见的 TCP LISTEN，不包含 UDP、容器归属或提权操作。参数值始终隐藏，操作记录不存原始参数、环境或业务日志。强制结束不可用；进程身份复核与信号发送之间仍存在时间窗口。Intel/macOS 14 实机运行尚未验证。

VoiceOver 是 macOS 面向需要听取界面内容的用户提供的屏幕阅读功能。本次用户选择暂缓实际播报验收，记录为 **G16b=DEFERRED-user**，不声称已通过；正常菜单和键盘交互 **G16a=PASS**。

## 本地交付

App 与 Runner 均为 arm64+x86_64 通用文件，采用本地 ad-hoc 签名；已通过安装包签名、双架构、bundle/helper、许可证及 ZIP 完整性检查。没有 Developer ID 签名、公证、上传或远端发布。

| 交付项 | 实际位置 / 结果 |
| --- | --- |
| 通用 ZIP | [MacDevPilot-0.1.0-macos-universal.zip](../build/Ports-20261111T020619Z/MacDevPilot-0.1.0-macos-universal.zip)，5,642,102 字节 |
| ZIP SHA-256 | `e9a10d512c0c6898d48924763065ee9079d1994ed396dbdb996125563830aa47` |
| 安装位置 | `/Applications/MacDevPilot.app` |
| 运行记录 | 2026-11-11T02:10:12.749991+00:00：PID 20050，已完成启动且未退出，accessory 模式；实际可执行文件 `/Applications/MacDevPilot.app/Contents/MacOS/MacDevPilot` |
| 旧包副本 | [rollback/MacDevPilot.app](../build/Ports-20261111T020619Z/rollback/MacDevPilot.app) |
| 原安装包 | [rollback/original-installed-MacDevPilot.app](../build/Ports-20261111T020619Z/rollback/original-installed-MacDevPilot.app) |
| 偏好备份 | [rollback/com.bingooyong.mac-devpilot.plist](../build/Ports-20261111T020619Z/rollback/com.bingooyong.mac-devpilot.plist)，文件权限 0600，所在回退目录权限 0700 |

以上产物与回退文件位于 `apps/mac-devpilot/build/Ports-20261111T020619Z/`。安装前无正在运行的旧 App 实例；启动后完整偏好比对一致，Colima/dsh 自启均为关闭，登录项注册没有改变。启动生产 App 仅为本次本地交付，未用它进行服务操作测试，也未启停真实业务服务。[交付证据](evidence/Ports/delivery.json)保存安装文件 hash 和实际检查命令，[构建证据](evidence/Ports/delivery-build.json)保存构建结果。

使用步骤见[维护说明](MAINTENANCE.md)。完整通用 Runner/IPC、任意 YAML 服务配置等原有任务不在本次 Ports 交付范围内。
