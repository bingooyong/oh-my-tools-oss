# Mac DevPilot 剪贴板 P0 验收

2026-12-16，基线 `c5673ed`，macOS 27.3 arm64，Swift 6.4.2，Xcode 27.2。隔离偏好、临时数据库、假板及具名板。本轮验证本地源码与 Debug。解锁后的前台复测已通过，使用原生窗口与具名剪贴板。

## 分阶段结果

1. 面板按 50 条增量显示，搜索及分类覆盖全库。SQLite 内存临时表合并会话和已保存记录，内存保留有界文本、元数据和最近一次筛选的有序 ID。原图通过 UUID 查询，验证摘要后复制。缩略图与预览分别使用 4 MiB 和 64 MiB 缓存成本限制。超预算图片预览长边限制为 2048 像素。
2. 默认 128 MiB，支持 16 至 1024 MiB 整数。90% 预警按数据库长度减可复用页计算。降额保留数据，支持重试。按来源及类型交集清理，默认排除固定项，确认后事务内复核，保留会话记录。
3. 独立审查、旧库迁移、故障恢复、规模和原生回归已执行。复现命令见 [测试指南](../../../../../apps/mac-devpilot/Tests/README.md) 和本地日志。源代码约束见 [剪贴板规范](../../../../spec/mac-devpilot/native/clipboard.md)。

## 结果与边界

- Swift Core 首轮 `core-final.log` 逐项计数为 65 项通过，1 项因未指定 `DEVPILOT_ALFRED_FIXTURE_DIR` 跳过。使用本地 Alfred 测试包目录 `apps/mac-devpilot/build/evidence/ui-v21-resume/alfred-fixtures` 重跑，`core-with-alfred.log` 记录 5 套 66 项通过、零跳过，包含 Password Generator 工作流剪贴板回归。采样 88 项、预览 39 项通过。严格格式检查与 arm64 Debug 构建退出 0。预览使用真实 PNG 验证跨页选择、降采样、缓存复用、原始字节恢复和删除后拒绝旧复制。容量用例以指定长度的合成 BLOB 直接建立临时库。
- 独立压力运行写入 49,979 条文本及 20 个共 160 MiB 的合成图片 BLOB，数据库长 183,160,832 字节。打开 1249.01 ms，100 条一页 P95 为 0.54 ms，尾部搜索 99.43 ms，单图 9.98 ms。高命中搜索跳至第 40,000 行耗时 109.17 ms，新增第 50,000 条耗时 308.83 ms，刷新 106.77 ms。第 50,001 条被拒绝。单次 Core 运行进程 RSS 开库前 151,109,632 字节，开库后 227,524,608，翻页后 228,933,632，刷新后 236,732,416。该用例测量存储与查询。整机交互时延另行测量。
- 使用生产图片解码器和缓存，分别以 8000 × 8000 的 8 位 PNG 与 10000 × 6400 的 16 位 PNG 交替预览，4 个独立进程的峰值 RSS 为 158.2–174.0 MiB，关闭预览 3 秒后为 76.5–91.4 MiB。两个预览长边均为 2048 像素，原始字节一致。各轮关闭后预览缓存均为空，预览对象释放。RSS 含系统图像解码与进程运行时的内存。测量使用离屏绘制，实际窗口合成、缩略图并行解码和长时间反复开关的内存走势仍待测量。
- 首轮四路 Orca 工作及两路补验在 `run_d5f2cef93aac` 下完成。独审发现的故障重试和损坏磁盘图片覆盖会话副本均有回归。页返回仓库版本，拒绝同条数跨版本拼接。刷新时单次取数限制为 500，深位置保留已读前缀。视觉夹具已改为异步读取。批量清理提示包含事务临时空间。外部写入使旧确认失效的回归通过。
- 在隔离进程中对生产 `cleanDisk` 使用的 SQLite 回滚日志和数据库主文件分别注入单次 `ENOSPC`，各测原实例和重开后重试，4 组均通过。故障后主文件 SHA-256 一致，完整性检查通过，原实例的 6 条落盘及 2 条会话记录完整。重试仅清理选中的两条落盘图文，保留固定项，增加 49,152 字节可复用页，主文件仍为 163,840 字节。另测 16 MiB 配额拒收，回收页后写入成功。两类故障均返回 `capacityExceeded`。持续写失败和真实卷耗尽仍待验证。
- 锁屏时设置窗口和 C06 均未取得焦点。2026-12-16 解锁后复测，`verify-ui-v21.py --group Clipboard` 退出 0。`visual-resume/provenance.json` 记录 11 个场景全部生成、尺寸正确、夹具零失败。C06 校验了搜索框编辑器焦点及查询内容。逐像素一致性另行评估。
- `verify-settings-window.py` 解锁后的前两次运行中，焦点跟踪记录了其他应用切到前台。随后单独运行 `settings-foreground.log` 退出 0，原有焦点断言保留。7 项剪贴板标记全部为真，覆盖组词期间的按键拦截、复制与关闭、同应用回焦、新采集保留选择、图片复制、连续切图及会话和重启后图片的预览与缩略图像素。
- `verify-clipboard-hotkey.py` 通过 48 项断言，覆盖 Carbon 独占注册、冲突及替换。回调由定向发送至应用的合成 Carbon 事件触发，跨应用物理按键仍待现场验收。

## 本地收据

`apps/mac-devpilot/build/evidence/clipboard-scale/` 下各日志记录 UTC、命令及退出码。独审报告对应修复前的源码，最终检查以同目录复跑日志为准。

| 文件 | SHA-256 |
| --- | --- |
| `core-final.log` | `0a105cacdd06eab1505cc4b8baef250309b7cbeb86c1df2b5ca2f5c0086fd529` |
| `pressure-final.log` | `7e5ffdcfa389f0946b9d063d48025f755c368d7dd0d6b79a955f3e026bdd9723` |
| `sampler-quota.log` | `1c0b74fd383b490e29c5ad874069919918f3adbbf1d9317cff4b5e4b324a3f4e` |
| `preview-final.log` | `a5b2e221ab1c2703cb54008fe7573eebfcd1e427c8ec501c6bc580686aa45359` |
| `lint-final.log` | `275c216cdee9436fa68c193f5802d1c24bc1b97903bf645c512cefd197e0cac1` |
| `debug-final.log` | `8befeb26c527b74bc4e966d9becfa219193cdf45de8e049acd7b34a2ebc87f4e` |
| `settings-final.log` | `d907096529e2bc10f14090cdf4d7e2e414c782798afa1e06bbb4c23582e3299f` |
| `visual-final.log` | `fbce2ec0cc2106b2e7fbba2c3ffa0a299bd01f2d0e843dbd60f09b4482541875` |
| `review.md` | `278e070f20388efbeab28be78859ea02ab4e6a59df4afd0b6c1b3be9471dc1c1` |
| `core-with-alfred.log` | `af73536d2bd375101736f6c135f8cde57d176d7e0a6bd7f1dfb1dee1c1814daf` |
| `settings-resume.log` | `4e91a107c57bad88abc23b63efe16d2f3076ffff79f40ea028aecf239f274384` |
| `settings-isolated.log` | `f9caeab9439387a3b9fdfa9d6700a19970471214389efda2688de0b9e15881f9` |
| `settings-foreground.log` | `739e2a7486535b075b3fc25cce7953960f9775ee22e50c5c0c8361ec9f050b7e` |
| `visual-resume.log` | `522ef3e59367201c0c0ff17bd80631f0596837fa3b27f11ab7e4c7e8549080dd` |
| `visual-resume/provenance.json` | `4d53b6072ba99720378f01a0edc9634c5ca4f71bf2e3d55628f4a260471001ad` |
| `p0-resume/memory/run-20261215T234358Z/summary.json` | `e1d48be0e3933821c79b45f8454a9f259367490ff570208c51b6de60c2196315` |
| `hotkey-resume.log` | `c22c2d9542cde541ed0b5983b85dd8870fd0e8b8bab8366874a3bf22619f486c` |
| `p0-resume/memory/REPORT.md` | `0824b5eabd3b79e5e18c10fd583412749cdda8b9636d2e7273101c54a79145c4` |
| `p0-resume/rollback/report.md` | `16b53da2df474c33a55028ddede406a4bb92057f6eeeaa29f7107a76aacc6778` |
| `p0-resume/rollback/run.log` | `e86fb9cdcf287c3fb956b5c5fa56dbe791d87de8e0877d6ea52be1394fa99bb6` |
