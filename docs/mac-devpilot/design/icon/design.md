# DevPilot 菜单栏图标：D 形控制台

状态：**已接入并安装（2026-11-11）**。生产使用18pt黑色1×/2×模板资源；本目录评审图仍为原设计模拟图。实际构建/安装证据见`apps/mac-devpilot/docs/evidence/MenuBarIcon/verification.json`。

推荐使用 `devpilot-menubar.svg`。以右侧圆弧构成 D，内置简洁的 `>_` 终端提示符，对应 DevPilot 的本机服务、端口与命令控制。没有可见名称、额外底板或状态角标；轮廓本身就是图形。比通用终端窗口多一点辨识度，保留小尺寸下容易识别的外形。

- 主版本：18 × 18 pt，1.5 pt 圆头圆角描边，视觉范围约 15 × 13 pt，居中留白。
- 小版本：`devpilot-menubar-16.svg`，16 × 16 pt；维持 1.5 pt 笔画，单独调整提示符间距，避免机械缩小后过细。
- 透明单色模板：黑色为原始 alpha 模板。落地时由 AppKit/SwiftUI 的 template 渲染适配白色、黑色及系统状态；设计图中的蓝色、灰色底仅用于预览，不属于图标。
- 已提供黑/白 18 pt 与 16 pt 的 1×、2× PNG（18/36 px、16/32 px）。SVG 是可编辑母版。
- 取舍：D 形更有自身特征；`>_` 在 16 pt 的 1×屏幕上是辅助识别，主要靠外轮廓辨识。不加电源点、端口连线或第二种状态符号，避免菜单栏尺寸拥挤。

评审图：`devpilot-icon-review.png`。包含大图、三种背景上的 4×观察图与 1×原始尺寸，以及用户截图局部的模拟替换。`context-simulated.png` 仅将截图高亮处的锤子替换为新图形，周边图标保留；它不是运行截图。原始截图裁片为 `context-before.png`，仅保留相邻图标的小区域。

复现：在仓库根目录运行 `python3 docs/mac-devpilot/design/icon/render.py`。使用本机已安装的 Pillow、`rsvg-convert` 和 Arial 字体；不下载依赖。已检查 SVG 可渲染、导出尺寸和透明 alpha，并人工查看评审图；设计生成阶段未构建App；后续图标任务已完成生产资源接线、Release universal构建与本地安装。
