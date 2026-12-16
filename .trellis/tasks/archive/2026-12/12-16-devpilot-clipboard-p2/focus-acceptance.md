# 剪贴板 P2 回焦补验

2026-12-16，基线 `61ebd2e`，修复提交 `957cab9`。macOS 27.3（26C60）arm64、Swift 6.4.2、Xcode 27.2（27B52）。沿用[原任务](prd.md)和[首轮验收](acceptance.md)，Orca 独审和设备探针分别由 `task_f4e909165009`、`task_25b35e449be5` 完成。窗口夹具使用隔离偏好、临时库、合成内容和具名板。

## 回焦与操作

- Settings 和 Alfred 两个完整脚本在最终源码上均退出 0。Settings 通过 28 条脚本断言，覆盖组字期间的拦截、剪贴板独占快捷键回调与本地操作、复制队首、Esc 回焦、图像切换及关闭。剪贴板自身注册的 ⌥⌘A 和 ⌥⌘C 在面板聚焦时执行面板动作，其他全局注册者仍按各自的绑定响应。
- Alfred 通过 241 项。保留设置窗口，验证剪贴板与工作台相互切换、目录选择取消、文件搜索和外部窗口顺序。用 ⌥⌘C 手动复制队首，另一个进程的 NSTextView 持有焦点后从专用具名板读取带恢复标记的文本，回执与原始 UTF-8 字节相同。随后连续 10 轮验证面板取得键盘焦点，关闭后外部文档仍在前台。
- 早期失败保存在 `Settings-baseline/`、`Alfred-baseline/`、`Settings-final8/` 和 `alfred3/` 等目录。轨迹记录到面板仍是键窗口时前台应用已改变。显式关闭时先让同应用原窗口接管键盘，再隐藏面板。第三方已接管前台时尊重其选择。失活通知同步关闭当次面板，失去键盘焦点立即取消在途图片复制。保留原窗口顺序和回焦断言。复现见[原生验证指南](../../../../../apps/mac-devpilot/Tests/README.md)。

## 回归结果

| 检查 | 结果 |
| --- | --- |
| Core、采样、预览、Carbon | 分别通过 167、129、39、48 项 |
| 工作流与 Bot 独立交接 | 35 项通过，覆盖注入模型和模拟网关 |
| 面板竞态 | 39 项通过，覆盖短暂失焦、过期通知、重开、延迟读取、确认和重试 |
| 组字与辅助功能 | 48 项通过，含 13 项控件检查。独立探针使用透明且不接收鼠标的 AppKit 窗口，在进程内读取辅助功能节点。实测容器标识会覆盖子控件，改用分组后可按标识及标签定位。菜单值同时包含操作名称和队列数量，返回按钮标签含 Esc |
| 构建与检查 | arm64 Debug、Swift 6 严格类型检查、swift-format 严格检查、Python 语法通过 |

## 现场条件

当前探针的辅助功能信任和事件投递权限预检均为 false，VoiceOver 关闭，Apple 本机模型返回 `deviceNotEligible`。真实安装版权限、系统 ⌘V 投递并由目标应用接收、实体键盘与输入法候选、VoiceOver 朗读、端侧模型推理、Intel 和 macOS 14 真机仍待对应环境实测。生产网关缺少本机身份与禁止转发证明时保留草稿，模拟网关覆盖允许与拒绝两条路径。

## 本地收据

命令、UTC 和退出码保存在 `apps/mac-devpilot/build/evidence/clipboard-p2-focus/`。`races/` 与 `ax/` 是本机补验驱动。表中摘要绑定各次运行的原始文件。

| 文件 | SHA-256 |
| --- | --- |
| `settings-final.log` | `5b85aef5b3b3bd44fc6be36d33fee870fe64168ad36f9fb618fa17e799fa4847` |
| `alfred-final.log` | `76090c93dfa2eb20d6ee4525bd171afcb2566db170f733d40fffcf37256f6be5` |
| `handoff-final.log` | `874160e278139b80a428121d0ccd9892bfec479207b0545ac7434a8b58e6ded1` |
| `debug-final.log` | `88001344691f5dc581e190178642f368b1a5fa84b3d7052cd3c7c8f333f93167` |
| `core.log` | `c07edf328cad2f9084baf28b19fd8ac89e36115a914fec7d818c1d4a4eb6ed99` |
| `sampler.log` | `416dcb8aa38f19d05fe314c1ce15ae3d4ab9efc7542e5c204fd73ba945750e75` |
| `preview-final.log` | `50dba46b832d17be836d0ebdf49ce5c8b93c0fd2c6da96fcabb1bf9e706dd08a` |
| `hotkey.log` | `80ef2516e84ea1f8fd1217ebc8f88c202e7269058a27c908213038a5b6670a90` |
| `races-final.log` | `e4bcf210857bd79a7a6642f84ec7924083ec5fe7624ae698fb6e5b05439c1f2f` |
| `ax4.log` | `b3c877f01069600fc5e9f18e735d29f882e47a268ca392e80036368f08edc48d` |
| `lint-final.log` | `5a282498f804b063cf44fe0bae14b070eb9636648fb6ccbb53341cd6b0d990fb` |
| `settings-final/settings-window-result.json` | `fa02e113e258619a3737f8f1572350ef51b8bdb80788a761efce742699335a52` |
| `settings-final/clipboard-focus.txt` | `ac4245bbf3d5268a000dfb8cb9ddf2eaf3a729bfe67802b1700adb20d5347232` |
| `alfred-final/result.json` | `a8bf26de0759ef6141f49e36b326e82dd1288cf5fed1a5fd06ff232fba2c6dd1` |
| `alfred-final/clipboard-focus.txt` | `b3dede12c86cf35a53d87ef65056cc2db2c5c7fa207eb0dde123288b754f7dd3` |
| `handoff-final/result.json` | `399ef83ab58b420fc6029e00fdb53783e5b38adc18aa21843ad2035335dfdd05` |
| `devices/device.log` | `68046fedb515181c8b927154d7ed206199aa3ab429ec21b42f917fe59dc86e87` |
| `focus-review.md` | `2e06d7d8850b3d9bf302a9f9789975b7cbf1fb710ca3def1711519136a6af12b` |
