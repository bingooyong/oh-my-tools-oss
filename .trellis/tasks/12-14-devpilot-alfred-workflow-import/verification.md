# Alfred 工作流导入验收

2026-12-14，macOS 27.3（26C5056a）arm64、Xcode 27.2（27B52）、Swift 6.4.2。工作树以 `c80a490` 为基线。

| 原始发布包 | 实测结果 |
| --- | --- |
| [Base64](research/alfred-packages.md) | 设置页导入真实包。编辑器替换两个 Shell 步骤，并将解码关键词改为 `decode text`。通过 `/wf` 编解码并用独立剪贴板逐字节比对带首尾空格和换行的文本。`encode term` 仍为最长完整匹配的待替换入口。 |
| UUID Generator | 设置页导入真实包。将 Script Filter 实现替换为原生 UUID 节点。核对回车复制的 UUID 与候选展示值一致。 |
| Password Generator | 设置页导入真实包。保留包内 16 位默认值，替换为原生密码节点，修改为 23 位纯数字。验证候选、瞬时和隐藏剪贴板标记与历史隔离。改为 31 位后旧授权失效，重新授权后生效。包内通知节点在预览可见。 |

三个包均用固定 SHA-256。AppKit 验收通过原生鼠标事件点击设置页的导入按钮，文件选取由测试注入原包 URL。节点替换使用可视化编辑器的同一状态和动作，`/wf` 使用原生工作台编辑控件和正式执行路径。保存后的数据由新协调器重新读取并检查授权归零。验收还覆盖重复草稿、未保存修改的保留与放弃、独立副本、来源版本更新撤销授权和布局变更保留授权。

| 检查 | 结果与证据 |
| --- | --- |
| `DEVPILOT_ALFRED_FIXTURE_DIR=/tmp swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel` | 693 项、62 套通过。日志 `/tmp/macdevpilot-workflow-import-verify-core.log`。 |
| `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py --output-dir /tmp/macdevpilot-workflow-import-acceptance --alfred-packages <Base64> <UUID> <Password>` | 编译出的原生验收程序复跑通过 111 项。两次首次启动均在内置 Base64 候选断言失败，同一二进制重跑通过。目录中的 `result.json` 和三张 `workflow-editor-*.png` 记录通过结果。 |
| `xcodebuild` Debug arm64 | 构建成功，独立 DerivedData，日志 `/tmp/macdevpilot-workflow-import-verify-build.log`。 |
| `xcrun swift-format lint --strict`、`git diff --check`、Trellis JSONL 校验 | 通过。 |
| 可视化编辑及进程重启 | 隔离 App 使用原生鼠标事件，在源自真实 UUID 包的图上点击节点、创建连线、拖动节点并保存。关闭进程后重新启动，读回的整份文档与保存结果一致。日志为 `/tmp/devpilot-workflow-ui.GMkjhp/graph.log` 与 `/tmp/devpilot-workflow-ui.GMkjhp/restart.log`。 |

独立复核发现的重复预览、未保存草稿被覆盖和来源版本授权问题均已有回归覆盖。独立复现程序重新编译后确认新版本保存撤销原授权，旧版本延迟回调被拒绝。证据为 `/tmp/devpilot-alfred-independent.VrZYr3/revision-check-fixed.log`。

系统文件选择器的打开已验证，实际选中文件并确认仍待人工验收。画布拖拽使用隔离 App 内的鼠标事件。实机鼠标、VoiceOver 和 Intel 运行尚未实测。验收使用隔离测试 App 与独立剪贴板，当前生产安装保留原版本。
