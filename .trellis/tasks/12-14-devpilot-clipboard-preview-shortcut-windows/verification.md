# 验收记录

- `verify-settings-window.py` 通过，生成 28 张合成预览。命名剪贴板采集两张不同颜色的图片，验证行缩略图与选中大图的实际像素。使用上下键快速切换。关闭写入方后用全新控制器从临时 SQLite 读回，验证两个条目的像素、切换结果及重开。复制立即关闭、输入法组合保护、同应用焦点交还通过。
- `verify-clipboard-preview.py` 通过 32 项断言。涵盖 sRGB、Display P3、带透明度及 16 位预览、64 像素缩略图、缓存命中与独立等待取消。暂停解码期间关闭并立即重开同一条目，验证旧结果无法写回缓存，新请求成功完成。
- `verify-alfred-assistant.py` 通过 127 项断言，包括三个上游工作流。专用前台应用将设置窗口压到后方，分别打开剪贴板和工作台，验证键盘输入、切换窗口、实际目录选择器取消、Escape 和焦点交还。两个独立对照构建分别恢复对应面板旧的应用级激活逻辑，均在窗口层级断言处失败。
- 剪贴板采集原生测试通过 56 项断言。DevPilotCore 全套报告 693 项测试、62 个套件通过。全套跳过 3 个 opt-in 用例，另行开启真实包夹具后通过 2 项工作流测试。Swift 严格格式、Ruff lint 和格式检查、Trellis 上下文、`git diff --check`、arm64 Debug 构建通过。arm64/x86_64 Release 本地包通过严格签名和包结构验证。
- 原始图片一直空白的现象未能用合成数据复现。原实现可以复现加载中误报失败。本轮使用隔离测试 App、合成事件和临时数据，未验证已安装 App 的键盘物理输入或原图。

Orca 使用 Gemini Neon 进行了两轮独立审查。首轮指出缓存取消和目录选择器回焦问题，第二轮通过。失败提示有解码层断言，SwiftUI 中损坏数据的提示尚无独立渲染断言。

原始报告位于本机 `/tmp/devpilot-panel-orca.ZFh6Er/`，对应 `settings-final/settings-window-result.json`、`preview-r2-final/clipboard-preview-result.json`、`windows-settled-fixed/result.json`、`windows-mutations/` 、`core-full-r2.log` 和 `critic-r2-report.md`。
