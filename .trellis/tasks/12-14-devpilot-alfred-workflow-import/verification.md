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

上述验收使用隔离测试 App 与独立剪贴板。画布拖拽使用隔离 App 内的鼠标事件。VoiceOver 和 Intel 运行待验证。

## DMG 安装与安装版实测

2026-12-14 在 macOS 27.3（26C5056a）arm64 安装了 `main` 提交 `64dc472512fe298b000dca87e88bf9404f024627` 构建的 MacDevPilot 0.1.1（2）。DMG 只读挂载和发布清单校验通过，应用和 Runner 均含 arm64 与 x86_64。应用使用 ad-hoc 签名。旧应用已备份，新进程从 `/Applications/MacDevPilot.app` 启动，已有 tmux 会话保留。

- DMG SHA-256 为 `f73bd54669e4327c773def253e381f8636e61d4d4180354d471cd19f13847aa9`。
- 安装后的主程序和 Runner SHA-256 分别为 `99fa5090964a68fa605d329c89e3652f5b6280344df112cdd3081a195c4ab0f3` 和 `fd40f82a3c94ec8bb77503256ef923368915ce65e0134681d02b17511ce54f09`。安装后再次通过严格签名校验。
- 本地发布目录为 `apps/mac-devpilot/build/WorkflowImport-64dc472/`。安装记录位于同级 `WorkflowImport-64dc472-evidence/install-64dc472.json`，旧版备份位于 `rollback-20261214T143716Z/`。

在安装版设置页通过系统文件选择器打开三个 SHA-256 固定的原始发布包，检查默认停用的导入预览，在画布上选择节点并用检查器替换。三个工作流均保存、启用、完成会话授权，并通过设置页的「试运行」执行。

| 工作流 | 安装版实测结果 |
| --- | --- |
| Base64 | 分别将两个 Shell 节点替换为原生编码和解码，将解码关键词改为 `decode text`。编码输出等于预期值。解码后实际剪贴板逐字节比对通过，保留首尾空格和换行。`encode term` 与 `decode term` 在诊断区显示待修复，授权按钮禁用。 |
| UUID Generator | 将 Script Filter 替换为原生 UUID 节点。独立剪贴板检查确认复制文本是 UUID v4，与界面显示的候选完全一致。 |
| Password Generator | 替换为原生密码节点，读回原包默认 16 位，再保存为 23 位纯数字。预览遮蔽实际值。独立剪贴板检查确认长度、字符集、瞬时、隐藏和内部恢复标记。测试密码未写入本报告。 |

三个原生改编工作流及 `/wf` 开关保留在本机，便于复测。安装版桌面自动化无法稳定选中浮动命令面板，安装版的全局快捷键和 `/wf` 键盘路径仍待验证。上方隔离 App 已覆盖工作台执行路径。
