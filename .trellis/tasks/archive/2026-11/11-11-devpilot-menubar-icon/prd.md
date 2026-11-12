# DevPilot 菜单栏 D 图标接入

用户在查看`docs/mac-devpilot/design/icon/devpilot-icon-review.png`后要求“继续”，并选择“创建小任务并继续”；授权接入、验证及本地安装。轻量资源/UI接线任务，采用现有已审阅设计。

## 边界与方案

当前生产MenuBarExtra使用hammer系统符号。仅替换为已设计D形控制台模板图标，使用18pt黑色透明1×/2×PNG资源和macOS Asset Catalog template渲染；不在Swift中重绘图形。保持DevPilot可访问名称、statusItem identifier及纯图标无文字。

所有产品编辑仅限`Apps/MacDevPilot/MacDevPilotApp.swift`的label、同目录新增`Assets.xcassets`和`MacDevPilot.xcodeproj/project.pbxproj`资源登记；路径均相对于`apps/mac-devpilot/`。其余Ports/服务/设置行为与现有dirty work保留。复用现有build-app.sh和bundle-only smoke，主会话串行构建。

## 验收

- [x] 图像源与设计稿一致，18pt透明模板含1×/2×，浅深系统外观自动反色；菜单栏无新增可见文字。
- [x] Release universal App/Runner构建、签名、资源加载/尺寸/template与helper拒绝检查通过；修改的Swift格式与pbx plist通过。纯资源变化不新增镜像单元测试。
- [x] 本地安装前核验精确运行实例和既有自启设置，私有备份旧包与完整设置；正常退出旧实例并启动新版，路径/存活/accessory/安装hash可证，设置保持。
- [x] 独立小范围review通过，交付记录及HANDOFF/设计状态更新，归档无commit/push。

## 执行和回退

1. 实现代理仅改上述3处；root构建与bundle资源原生加载核验。
2. 检查代理复核仅本任务diff与资源，root保留原App和设置后替换安装。
3. 失败恢复旧包；不启停用户服务、不更改登录或自启配置、不补做已明确延期的VoiceOver验收。

## 交付

2026-11-11已安装新图标Release universal包，PID45787运行于`/Applications/MacDevPilot.app`；18pt模板、1×/2×、签名、helper、包/安装hash及完整设置保留核验PASS。独立review PASS。实际CUA观察新版设置窗口；未采集实时菜单栏glyph截图，不将设计模拟图当实测。证据`apps/mac-devpilot/docs/evidence/MenuBarIcon/verification.json`。
