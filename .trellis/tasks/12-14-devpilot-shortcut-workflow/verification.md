# 快捷键分离验收

2026-12-14，macOS 27.3 arm64、Swift 6.4.2、Xcode 27.2。执行目录为 `langouste`，本机日志和模拟数据存放在 `apps/mac-devpilot/build/shortcut-workflow-20261214/`。下表每项最终退出码均为 0。

| 检查 | 结果与证据 |
| --- | --- |
| `swift test --package-path apps/mac-devpilot/Packages/DevPilotCore -Xswiftc -warnings-as-errors --no-parallel` | 14 项 `BuiltInToolsAndTranslationTests` 专项通过，全量 664 项、60 个套件通过，见 `core.log`。覆盖旧默认值一次性迁移、主动改回、禁用、自定义键与损坏配置。 |
| `verify-alfred-assistant.py` | `alfred/result.json` 共 79 项通过。新增测试先在 `alfred-regression/result.json` 复现取消录制转移快捷键归属，修复后两个方向的冲突、焦点传递、失焦、文件搜索和工作流均通过。 |
| `verify-clipboard-hotkey.py`、`verify-clipboard-sampler.py` | `carbon/clipboard-hotkey-result.json` 48 项通过，实际 Carbon 注册、合成回调。`clipboard-sampler.log` 56 项通过。 |
| `verify-settings-window.py` | 早期运行因窗口失焦中断。等待桌面输入空闲后用原脚本和相同断言通过，`settings-idle/` 有 28 张合成预览。专用剪贴板覆盖输入法组合、回车复制、全局 ⌘1 复制首个匹配项和同应用焦点恢复。 |
| `verify-smart-break.py`、`verify-pet-companion.py`、`verify-ports-ui.py` | 分别为 69 项、12 项、端口自动化检查通过。端口交互验收另计。 |
| arm64 Debug `xcodebuild` | `-scheme MacDevPilot -destination 'generic/platform=macOS' ARCHS=arm64 CODE_SIGNING_ALLOWED=NO` 退出 0，产物在 `/tmp/macdevpilot-shortcut-final-20261214`。 |
| 静态检查 | 15 个 Swift 文件通过 `xcrun swift-format lint --strict`，快捷键脚本通过 Ruff，`git diff --check`、7 个 Trellis 上下文引用通过。 |

Orca Codex 完成旧版偏好迁移，Antigravity Gemini 4 Neon 对初版 16 个文件的改动给出 APPROVE。后续独立复核发现并确认关闭升级默认值抢占、录制取消后所有权变化和焦点目标过期问题。
