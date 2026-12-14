# 文件搜索与快捷键验收 · 2026-12-14

## 安装版

在 macOS 27.3 arm64 上验收 `/Applications/MacDevPilot.app`。Universal 0.1.1（2）由干净提交 `161009e80a8c89d65217c53f0e04732e996148d5` 构建，采用 ad-hoc 签名。arm64 和 x86_64 的 Debug、Release 构建均通过。只读挂载验证、`SHA256SUMS.txt`、`codesign --verify --deep --strict` 和已安装的两份可执行文件摘要均通过。验收时仅一个安装实例在运行。

| 文件 | SHA-256 |
| --- | --- |
| MacDevPilot | `09ef71e21f91a971258a46ef7f7206a143d72681bc77985f2fb6e1db0c7abefa` |
| DevPilotRunner | `1d5ceb29990f88c96759b492dc53aa9b94770e5b33ba9f38859594003a6943c3` |
| MacDevPilot-0.1.1-macos-universal.dmg | `3e80dcbf025e37e74e4f3f9b041473c6a5ad46f94ffe7b903a6d4ba014489d54` |

## 使用真实目录和安装版界面

XCUITest 操作已运行的安装版。通过“设置 → 文件”开启搜索，用系统目录选择器添加用户主目录下新建的临时目录。宿主脚本只在这个目录中创建合成文件。所有按键由自动化发送。

- 另一个测试应用位于前台时，按 Option 加反引号（ANSI 50，无 Shift）使 DevPilot 到前台并聚焦空白文件搜索框。直接输入查询词后，在子目录中依次新增、改名、删除文件。每步都核对文件模式、查询词、可见结果及旧结果消失，按 Esc 关闭。
- 在文件设置中点击“录制快捷键”，按 `⌃⌥F`，再次按该组合直接进入文件搜索。点击“恢复默认”后显示 Option 加反引号。工作台仍为 `⌥Space`。本机工作台设置提示组合键已被其他应用占用，通过“设置 → 工作流 → 立即唤起工作台”输入 `/find ` 加测试文件名，成功切换到文件模式并显示匹配项。
- 点击“打开‘完全磁盘访问’设置”进入“隐私与安全”，再点“完全磁盘访问权限”进入详情。新旧两种系统设置链接实测均停在上一级。系统权限开关保持原状态。搜索范围取自应用目录列表。
- 早期运行中其他应用的浮窗遮挡了撤销按钮。核对唯一目录属于本次测试后，通过界面撤销。最终整轮测试通过，临时目录已删除，文件搜索恢复关闭，根目录和两份快捷键偏好恢复到测试前状态，输入法已还原。

| 安装版结果可见延时 | 新增 | 改名 | 删除 |
| --- | ---: | ---: | ---: |
| 应用在前台，首次测量 | 236 ms | 296 ms | 401 ms |
| 跨应用唤起，整轮通过 | 354 ms | 308 ms | 384 ms |

上述小目录单次测量从测试发出宿主操作指令起算，包含日志传递、文件操作、事件合并、查询和界面轮询。原生 Harness 同进程一轮分别为 84、127、118 ms。

## 索引和查询

每次启动根据已保存目录重建内存元数据索引。文件事件由 FSEvents 合并，常规变化按路径更新，丢失事件时执行有界重建。关闭功能或移除目录会停止对应监听。

`FileSearchPerformanceTests.syntheticMetadataSearch` 在同一提交的原始 Core 源码和独立 Release 测试目标上运行。10 万个叶条目和 1,024 个目录中，索引收录 93,024 项，跳过 8,000 项，容量未截断。单次建索引 3.376 秒。取前 20 项和继续输入的查询各 30 次，最近秩 P95 分别为 20.26 ms 和 19.95 ms。100 ms 主线程心跳最大间隔为 110.13 ms。此项仅测 Core。30 次独立冷启动、10 万条目下的应用首屏、实体键盘、macOS 14 和 Intel 设备仍待实测。

## Release 回归

Swift 6.4.2 编译整个测试目标时，在剪贴板用例 `resetInterruptedBeforePreparationKeepsLiveHistory` 的 LLVM `CoroSplitPass` 处崩溃。将抛错的临时目录和数据库准备步骤提取为禁止内联的同步辅助函数后，标准 Release 编译通过。测试提交 `6ece154` 保留了 `pending` 的两种输入和原有断言。Debug 与 Release 串行回归均为 661 项测试、60 个套件通过。

随后使用完整包执行 `DEVPILOT_FILE_SEARCH_BENCHMARK=1 swift test --package-path Packages/DevPilotCore -c release -Xswiftc -warnings-as-errors --no-parallel --filter FileSearchPerformanceTests`。同一夹具收录 93,024 项、跳过 8,000 项，建索引 3.369 秒，两类查询各 30 次，P95 分别为 21.37 ms 和 21.16 ms。

## 本机证据

以下路径相对于 `apps/mac-devpilot/build/`。日志、截图、二进制和临时测试工程由本机保留。

- `FileSearchRelease-161009e/release-provenance.json` 和 `file-search-hotkey-runtime-20261213/install-161009e.json` 记录安装来源及摘要。
- `evidence/unit.txt` 记录 Swift 6 串行运行 661 项测试、60 个套件通过。`file-search-hotkey-runtime-20261213/native-final2/result.json` 中 61 项原生断言通过。12 个 Swift 文件通过严格格式检查，工程 `plutil -lint` 和 `git diff --check` 通过。
- `file-search-hotkey-runtime-20261213/XCTestProbe/` 下 `run-1797219937101940000.log` 记录跨应用整轮通过，`run-1797219593072007000.log` 记录单独复测录制和 `/find`，`run-1797217897786371000.log` 记录初次延时与磁盘访问二次导航，`run-1797218853794206000.log` 记录该次目录清理，`run-1797212648867259000.log` 记录两种设置链接的落点。
- `evidence/FileSearch/performance.json` 记录完整包的原始样本，SHA-256 为 `a1bf9f2f7d9a0bc1987da0767580107c53263e93367ef69aa805e99d6db72dcc`。`file-search-hotkey-runtime-20261213/isolated-performance.json` 记录独立目标的原始样本，SHA-256 为 `9895ad176504a727a27aa1721d356bb760b115f0fcc6005431bf48e23af654db`。
- `file-search-hotkey-runtime-20261213/` 下 `debug-core-final.log` 和 `release-core-final.log` 为最终全量测试记录，`release-regression-helper.log` 包含剪贴板两种输入的结果，`benchmark-release-final.log` 为完整包性能测试记录。
