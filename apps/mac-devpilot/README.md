# Mac DevPilot

DevPilot 是 macOS 原生菜单栏应用，用于管理 Colima、本机开发服务和 TCP 监听端口。菜单栏提供服务、端口和智能休息入口。应用还提供剪贴板历史、授权目录文件搜索、Alfred 风格命令工作台与工作流、模型网关和桌宠。

从发布包使用时，请按[安装说明](docs/INSTALL.md)操作。功能、配置和数据存放位置见[产品与架构概览](docs/DEV-PILOT-OVERVIEW.zh-CN.md)。

## 内置工具箱

在设置侧栏选择「内置工具箱」，或点击 DevPilot 菜单底部的工具图标。「打开网页」会按需启动随应用打包的 ToolDock，并在默认浏览器打开。直接点「启动」只启动服务。默认地址为 `http://127.0.0.1:17653/`，端口在停止状态下可修改并保存。

工具箱默认停止，仅监听本机。点击「停止」或退出 DevPilot 后，网页服务停止。浏览器按浏览器配置文件和端口分别保存工具箱数据，切换端口后可切回原端口访问原数据。

内置工具箱的 2FA 账号仅在当前页面使用。离开或刷新页面后需要重新导入，导出备份仍需确认。

## 从源码构建

需要 macOS 14 或更新版本、支持 Swift 6 的完整 Xcode，以及用于脚本的 Python 3。第一次构建会解析仓库锁定的 Swift Package 依赖。打包内置工具箱还需要 Node.js 和 `apps/web/package.json` 固定的 pnpm 版本，或能运行该版本的 Corepack。Core 测试需要可发现的 tmux 和 Node.js。

在仓库根目录运行检查和构建。

```sh
apps/mac-devpilot/scripts/doctor.sh
apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local
```

应用输出到 `apps/mac-devpilot/build/MacDevPilot.app`，包含 arm64 和 x86_64，默认使用 ad-hoc 签名。旧的本地构建包会移到 `build/local-package.*/previous-MacDevPilot.app`。准备手动调试时可以运行 `open apps/mac-devpilot/build/MacDevPilot.app`。启动前确认本机保存的服务自启偏好，已获信任且启用自启的服务可能随应用启动。

用上述脚本构建包含 ToolDock 网页资源的 App。直接从 Xcode 启动的原生调试包会在工具箱设置中显示资源缺失提示。

## 开发与交付

| 路径 | 用途 |
| --- | --- |
| [Apps/MacDevPilot](Apps/MacDevPilot/) | SwiftUI 页面、AppKit 窗口和系统事件集成 |
| [DevPilotCore](Packages/DevPilotCore/) | 服务及进程规则、配置、剪贴板、文件搜索和工作流 |
| [DevPilotPetKit](Packages/DevPilotPetKit/) | 桌宠模型、资源与渲染 |
| [Tools/DevPilotRunner](Tools/DevPilotRunner/) | 通过私有 Unix socket 接收授权请求的内嵌 helper |
| [Tests](Tests/README.md) | Core、原生夹具、快捷键、视觉对照和安装验收 |
| [scripts](scripts/) | 构建、校验、证据记录及发布打包 |

修改源码前查阅[本目录 AGENTS.md](AGENTS.md)。打包、签名配置和 GitHub 标签流程见[发布说明](docs/RELEASE.md)。历史验收、设计及专项合同从[文档索引](../../docs/mac-devpilot/README.md)进入。
