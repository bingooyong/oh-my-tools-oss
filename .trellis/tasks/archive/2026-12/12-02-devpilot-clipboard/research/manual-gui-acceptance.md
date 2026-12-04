# DevPilot 剪贴板真机验收

状态为待运行。2026-12-03 的只读核对显示当前进程在日常 Aqua 会话，与唯一控制台用户同 UID。Lima 的 Linux 实例和 Colima Docker 环境无法提供这个验收所需的独立 macOS 桌面。已有程序化结果见 [主验收记录](../verification.md) · [平台补充验收](platform-followup.md)。

## 准备

使用独立 macOS 测试账户或关闭主客机剪贴板共享的 macOS 来宾。用 Finder 从测试目录打开通用 Release 候选 `apps/mac-devpilot/build/MacDevPilot.app`。首次权限验证使用从未运行过此候选的测试账户。记录候选可执行文件 SHA-256、系统版本和架构。使用 TextEdit 的两个未保存纯文本窗口 A 与 B，以及 Terminal 作为独立焦点目标。样本仅用下表的合成文本。每次复制后在来源窗口停留约 2 秒，再打开面板核对。

| 样本 | 文本 |
| --- | --- |
| 启用前 | `DP-GUI-01 baseline` |
| 首次采集、允许后配置验证 | `DP-GUI-02 允许 中文`、`DP-GUI-03 followup` |
| 拒绝、撤销、恢复 | `DP-GUI-04 denied`、`DP-GUI-05 revoked`、`DP-GUI-06 resumed` |
| 手动暂停、会话恢复 | `DP-GUI-07 paused`、`DP-GUI-08 active`、`DP-GUI-09 session` |
| 焦点和候选 | `DP-GUI-10 焦点`、`DP-GUI-11 target` |

## 真实操作与通过条件

| 验收 | 操作和通过条件 |
| --- | --- |
| G1 默认关闭与首次允许 | 在 A 复制 01，从 DevPilot 菜单条图标打开菜单，点击顶栏「剪贴板历史」。新会话中列表为空且没有系统弹窗。由面板进入「剪贴板设置」，开启「记录之后复制的文本」并先取消一次，核对开关仍关闭。再开启并确认，回到 A 复制 02。如果系统询问，记下触发动作及选项，允许测试候选访问。必要时在系统设置将候选设为始终允许，再按「重试」，复制 03。通过条件为 01 始终不出现，明确允许并完成重新采样后，03 可搜索及复制。若系统提供一次性允许，记录 02 是否收录和采集状态。 |
| G2 首次拒绝和撤销 | 在另一全新测试账户选择拒绝首次询问，建议用 04 触发。观察候选显示「系统未允许读取剪贴板」或「暂时无法确认剪贴板读取状态」，再次复制合成文本，等两次轮询，确认没有重复弹窗和新增记录。回到 G1 的已允许账户，手动打开系统设置的剪贴板隐私页面，撤销候选访问，再复制 05。观察采集停止、05 不可搜索、已有历史仍可访问。此时点 DevPilot 的「打开系统设置」，确认到达对应隐私页面或看到系统设置回退入口。重新允许后先保持 05 在板上，在「剪贴板设置」按「重试」，再复制 06。通过条件是 05 不因恢复重新收录，06 可搜索。系统确实没有提供某个分支时记为未运行，并记录实际权限选项。 |
| G3 菜单、全局热键和焦点 | 正常允许状态下从 A 复制 10，从 B 复制 11。在「剪贴板设置」的「录入快捷键」录入闲置组合（示例 `⌃⌥⇧⌘H`）。让 Terminal 前置，按组合。历史面板应成为可输入的窗口，搜索框直接接收键盘。搜索「焦点」、按 Return，约半秒后面板关闭，原 Terminal 恢复焦点。只观察焦点，切回 TextEdit 的 B 再按系统 ⌘V，粘贴应恰为 10。再从 B 打开，按 Esc 应恢复 B。随后粘贴仍得到 10，证明取消保留板内容。另在 TextEdit 前置时点击 DevPilot 菜单里的「剪贴板历史」，核对搜索焦点。 |
| G4 热键竞争与退出释放 | 保持 `⌃⌥⇧⌘H` 生效，由独立夹具先独占注册 `⌃⌥⇧⌘J`，候选尝试改为 J，应提示占用，H 和菜单仍能打开。夹具结束后重录 J，J 应可触发、H 应失效。正常退出候选，再由夹具注册 J 应成功。若首次夹具注册失败，先改用第二个未占用组合并记录 OSStatus。夹具见下方。 |
| G5 输入法与 VoiceOver | 加入中文拼音输入法，打开面板并在搜索框键入 `jiaodian`，看到候选列表后用 ↑↓ 选候选，Return 提交「焦点」。第一次 Return 应只提交词组，面板保持打开。第二次 Return 才能执行历史复制。启用 VoiceOver，用导航命令遍历搜索框、至少一个历史项和操作按钮，再实际执行一次复制。记录可听见的名称、顺序及「已复制」反馈。 |
| G6 手动暂停、锁屏与休眠 | 从设置按「暂停采集 15 分钟」，复制 07，确认列表保持原状。按「恢复采集」并保持 07 在板上，核对仍未收录，再复制 08，应收录。另在测试桌面的 Terminal 中启动下方命令，立即锁屏并至少等待 12 秒。解锁后先在 B 粘贴，核对 09 确实在板上，再看历史，09 不应补录。单独让测试 Mac 睡眠再唤醒，确认唤醒前 08 保留且无重复，唤醒后第一个明确发生的复制可被采集。锁屏命令未能改写测试板、时机无法判断或来宾不支持真实睡眠时，对应分支记为未运行。 |

G6 的锁屏命令可直接在测试会话执行。

```bash
sleep 8 && printf '%s' 'DP-GUI-09 session' | pbcopy
```

G4 的临时夹具在测试会话内保存为 `hold-shortcut.swift`。先确认候选使用 H，然后运行夹具等待 `OSStatus=0`。它只占用 J，75 秒后自动释放，也可在候选已经记录冲突时用 Control-C 提前结束。

```swift
import AppKit
import Carbon.HIToolbox

_ = NSApplication.shared
var reference: EventHotKeyRef?
let modifiers = UInt32(controlKey | optionKey | shiftKey | cmdKey)
let eventID = EventHotKeyID(signature: 0x44504734, id: 1)
let status = RegisterEventHotKey(
    UInt32(kVK_ANSI_J), modifiers, eventID, GetApplicationEventTarget(),
    UInt32(kEventHotKeyExclusive), &reference
)
print("OSStatus=\(status)")
guard status == noErr, let reference else { exit(EXIT_FAILURE) }
RunLoop.current.run(until: Date(timeIntervalSinceNow: 75))
exit(UnregisterEventHotKey(reference) == noErr ? EXIT_SUCCESS : EXIT_FAILURE)
```

运行方式为 `swift hold-shortcut.swift`。本页片段已用 Swift 6 对 macOS 14 arm64 部署目标做严格类型检查，热键注册本身须在独立会话实测。

按 macOS 14 和当前目标系统分别记录 G1–G6 的「通过／失败／未运行」、样本 ID、触发步骤、系统选项和实际结果。缺测试架构时保留该架构的未运行标记。结束时通过候选菜单退出，关闭测试文档并回收测试会话。四组完整候选空闲与压力检查的环境差异见 [空闲验收记录](idle-followup.md)。
