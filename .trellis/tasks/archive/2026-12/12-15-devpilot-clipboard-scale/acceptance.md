# Mac DevPilot 剪贴板 P0 验收

2026-12-16，基线 `c5673ed`，macOS 27.3 arm64，Swift 6.4.2，Xcode 27.2。隔离偏好、临时数据库、假板及具名板。本轮验证本地源码与 Debug。前台焦点检查等待解锁会话。

## 分阶段结果

1. 面板按 50 条增量显示，搜索及分类覆盖全库。SQLite 内存临时表合并会话和已保存记录，内存保留有界文本、元数据和最近一次筛选的有序 ID。原图通过 UUID 查询，验证摘要后复制。缩略图与预览分别使用 4 MiB 和 64 MiB 缓存成本限制。超预算图片预览长边限制为 2048 像素。
2. 默认 128 MiB，支持 16 至 1024 MiB 整数。90% 预警按数据库长度减可复用页计算。降额保留数据，支持重试。按来源及类型交集清理，默认排除固定项，确认后事务内复核，保留会话记录。
3. 独立审查、旧库迁移、故障恢复、规模和原生回归已执行。复现命令见 [测试指南](../../../../../apps/mac-devpilot/Tests/README.md) 和本地日志。源代码约束见 [剪贴板规范](../../../../spec/mac-devpilot/native/clipboard.md)。

## 结果与边界

- Swift Core 首轮 `core-final.log` 逐项计数为 65 项通过，1 项因未指定 `DEVPILOT_ALFRED_FIXTURE_DIR` 跳过。使用本地 Alfred 测试包目录 `apps/mac-devpilot/build/evidence/ui-v21-resume/alfred-fixtures` 重跑，`core-with-alfred.log` 记录 5 套 66 项通过、零跳过，包含 Password Generator 工作流剪贴板回归。采样 88 项、预览 39 项通过。严格格式检查与 arm64 Debug 构建退出 0。预览使用真实 PNG 验证跨页选择、降采样、缓存复用、原始字节恢复和删除后拒绝旧复制。容量用例以指定长度的合成 BLOB 直接建立临时库。
- 独立压力运行写入 49,979 条文本及 20 个共 160 MiB 的合成图片 BLOB，数据库长 183,160,832 字节。打开 1249.01 ms，100 条一页 P95 为 0.54 ms，尾部搜索 99.43 ms，单图 9.98 ms。高命中搜索跳至第 40,000 行耗时 109.17 ms，新增第 50,000 条耗时 308.83 ms，刷新 106.77 ms。第 50,001 条被拒绝。单次 Core 运行进程 RSS 开库前 151,109,632 字节，开库后 227,524,608，翻页后 228,933,632，刷新后 236,732,416。该用例测量存储与查询。真实 PNG 的 ImageIO 解码峰值和整机交互时延仍需单独测量。
- 四路 Orca 工作在 `run_d5f2cef93aac` 下完成。独审发现的故障重试和损坏磁盘图片覆盖会话副本均有回归。页返回仓库版本，拒绝同条数跨版本拼接。刷新时单次取数限制为 500，深位置保留已读前缀。视觉夹具已改为异步读取。批量清理提示包含事务临时空间。外部写入使旧确认失效的回归通过，物理磁盘耗尽时的回滚未实测。
- `verify-settings-window.py` 退出 1，启动时 `visible=true, key=false, active=false`。`verify-ui-v21.py --group Clipboard` 退出 1，10 个场景生成且尺寸正确，C03 可见缩略图与右侧预览，C06 搜索框未取得焦点。`ioreg` 显示 `CGSSessionScreenIsLocked=Yes`。保留前台断言及原始失败日志。解锁后重跑设置窗口和 Clipboard 组，确认持久化图片回车复制、搜索框输入法与回焦。真实跨应用交互仍待验收。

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
