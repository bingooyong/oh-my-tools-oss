# 内置 ToolDock 验收

2026-12-15 UTC，macOS 27.3 arm64，Xcode 27.2。以 `0b25a24` 为原生界面与服务行为基线。

外观主题预览中的「打开网页」原本是静态标签。现在通过「打开内置工具箱设置」进入真实设置页，菜单栏工具图标和设置侧栏也可直达。工具箱默认停止，保存的端口下次启动仍可使用。打开网页先启动只监听 IPv4 本机地址的服务，监听就绪后委托默认浏览器。服务由 App 管理，停止或退出会释放监听。

独立审计发现浏览器会拒绝部分可绑定端口，且其他本地服务可以取得已释放端口对应的浏览器存储来源。已加入标准端口限制，内置版 2FA 改为仅在页面内存中保存账号，离开或刷新清除。托管版 2FA 继续使用版本化浏览器存储，导出仍需确认。

| 检查 | 结果与本地证据 |
| --- | --- |
| Swift Core 串行全量回归 | 699 项通过，含六项本地 HTTP 回归。初跑的两个旧 tmux 集成测试超时，定向和全量复跑均通过。见 `apps/mac-devpilot/build/evidence/bundled-toolbox-regression/full-core-rerun.json`。 |
| Settings 原生隔离夹具 | 校验端口保存、端口限制、占用错误、成功监听后浏览器回调、停服和重启。设置页复用现有窗口。见 `apps/mac-devpilot/build/evidence/bundled-toolbox-settings-final/settings-window-result.json`。 |
| 2FA Web 单元测试 | `cd apps/web && node node_modules/vitest/vitest.mjs run src/tools/2fa --threads false`，34 项通过。 |
| 本地通用 Release | `apps/mac-devpilot/scripts/build-app.sh --configuration Release --local`，应用与 Runner 均含 arm64 和 x86_64，严格签名与网页资源校验通过。日志为 `apps/mac-devpilot/build/evidence/local-Release*.json`。 |
| 浏览器端到端 | 隔离 Chrome 完成 Base64 往返，隔离 Chromium 加载最终打包的工具资源、2FA 和 CPA 深链、样式与脚本，缺失资源返回 404。合成 2FA 账号刷新后消失，浏览器存储无密钥，相关请求未传送密钥。见 `apps/mac-devpilot/build/evidence/bundled-toolbox-browser/`。 |

浏览器启动动作在夹具内使用记录回调，浏览器页面另以隔离配置验证。物理菜单点击、默认浏览器前台接管和安装后退出尚未现场验证。验收使用测试进程和隔离端口。
