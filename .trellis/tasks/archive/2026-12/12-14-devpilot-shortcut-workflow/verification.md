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

## 本机安装与跨应用验收

2026-12-14 09:25 UTC 安装了提交 `ab49486bb5d6a8a867d76591457e3b25a0318c81` 的本地签名 Release，版本 0.1.1（2）。`build-app.sh --configuration Release --local`、`package-release.py`、`shasum -a 256 -c SHA256SUMS.txt` 和安装检查均退出 0。构建时工作树干净。`build/ShortcutRelease-ab49486/` 存放通用 DMG 和 `release-provenance.json`。

- 应用与 Runner 都包含 arm64 和 x86_64。`codesign --verify --deep --strict` 通过。已核对安装路径 `/Applications/MacDevPilot.app`、两个可执行文件及备份的摘要。主程序 SHA-256 为 `42d2086d48c7c350695b19a48889dedeb1326d436eacf5b7c923ede29ab76de5`，Runner 为 `10b465a20f4bada0183baf50b89bb8025f4e34da67e84581aa308cc91bbabe04`。
- 旧程序位于 `build/rollback-20261214T092532Z/MacDevPilot.app`。`install-ab49486.json` 记录了正常退出、原子交换、重新启动和 tmux 会话检查。单独复查时两个组合键在程序退出后均可注册，重新启动后均由应用独占，最后仅一个安装实例运行。
- 安装版使用 XCUITest 从独立窗口发送合成按键，通过核对安装进程、前台应用、面板尺寸和目标输入框检查分流。最初测试受窗口失焦和 XCTest 事件目标失效影响。改用当前面板的输入框定位后，同一轮 11 个检查点全部通过，退出 0。包括独立唤起、两边 Esc 返回原应用、重复 ⇧⌘Space 关闭、剪贴板与工作台双向切换。日志为 `XCTestProbe/run-1797244915253447000.log`，`XCTestProbe/result-1797244915253432000.xcresult` 显示 1 项测试、0 失败。
- `focus-activated/result.json` 共 10 项通过。独立 AppKit 测试通过 LaunchServices 模拟激活，使用专用剪贴板验证切换后重复 ⌘1 复制合成内容并返回外部窗口。安装版验收只检查唤起、切换、关闭与焦点。实体键盘、真实输入法候选和手动粘贴留作人工体验项。
- 本机文件搜索与工作流开关均关闭。启用后的 `/find `、`/wf ` 路由及文件快捷键在独立原生测试中验证。
