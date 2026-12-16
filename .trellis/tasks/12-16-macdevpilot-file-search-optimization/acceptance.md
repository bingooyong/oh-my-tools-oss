# 文件搜索优化验收

任务状态为 `in_progress`。文件搜索专项通过，完整窗口回归仍需在前台稳定的会话中复核。实现包含命令路由、默认目录建议、文档类型配置、查询 DTO 兼容、稳定排序和原生设置展示。

## 已完成实现

- `find `、`/find `、`find` 或 `/find` 回车以及带查询文本的形式统一由 `FileSearchCommandParser` 处理。
- 查询保留原始 Unicode 字节，普通文本、`/findreport`、嵌入式 `find` 和输入法 marked text 不会误触发。
- 空查询回车只进入目录浏览或提示，不启动无边界扫描。
- 文稿、下载、桌面和图片作为建议目录展示。建议不会自动授权、索引或访问目录，用户确认后仍通过系统选择器完成授权。
- 已授权目录保留路径、UUID 和身份快照。失效路径进入可恢复状态，重新选择不会删除原记录，损坏配置进入恢复态。
- 文档类型支持文本、代码、数据、办公与 PDF、图片、音视频、压缩包和无扩展名文件。支持多组选取、自定义扩展名、大小写折叠、数量与长度边界。
- 类型偏好使用独立的 `devpilot.fileSearch.types.v1` 存储键。旧 v1 目录和快捷键配置保持原始字节，缺少类型字段时按全部类型兼容。
- 查询 DTO 传递模式、类别和扩展名。索引过滤保持授权根、generation、snapshot 和导航范围约束。跨根排序使用折叠路径、原始路径字节和 root UUID 稳定排序。

## 2026-12-16 本地验证

下列日志和收据位于 `apps/mac-devpilot/build/evidence/file-search-optimization/`。

| 项目 | 结果 | 证据 |
| --- | --- | --- |
| Core 文件搜索和路由 | 35 项通过，退出 0。覆盖旧 DTO、类型偏好损坏、跨根排序、增量索引到达上限后删除恢复 | `verified-core.log` |
| Core 全量串行 | 69 个套件、765 项，59.480 秒，退出 0。三个外部工作流包用例和一个性能用例按条件跳过，性能已另行启用 | `review-core.log` |
| arm64 Debug | 独立 DerivedData 构建成功，`CODE_SIGNING_ALLOWED=NO` | `build-final.log` |
| 文件搜索原生专项 | 97 项断言通过，含组字保护、Unicode、快捷键模拟触发、类型持久化、目录移位恢复、真实模态目录选择器取消和 Esc 返回外部夹具 | `files-repeat/result.json` |
| 设置布局 | 浅深色各 560 和 1100 pt，检查容器尺寸并存图 | `files-repeat/files-*.png` |
| 活动查询 | 临时文件新增、重命名、删除到可见结果变化分别为 28.23、116.48、129.00 ms | `files-repeat/result.json` |
| Trellis 与静态检查 | `task.py validate` 检查 7 条实现和 6 条验收上下文。对任务 Swift 文件运行严格格式检查，并检查本任务差异 | `final-checks.log` |

### 查询性能

在 Apple M1 Pro 上用 `DEVPILOT_FILE_SEARCH_BENCHMARK=1` 运行 `FileSearchPerformanceTests`，10 万个合成叶节点生成 93,024 条索引。一次构建用时 3,648.30 ms。三种查询各采样 30 次。首次返回前 20 项、增量查询、按类型筛选前 20 项的 P95 分别为 76.37、75.06、77.36 ms，预算依次为 300、100、300 ms。收据 `performance-final.json` 的三项查询均通过，整体标记 `PARTIAL`。冷构建分布、应用首次绘制、macOS 14 和 Intel 实机矩阵仍待测量。

### 窗口回归与复核步骤

在仓库根执行 `python3 apps/mac-devpilot/scripts/verify-alfred-assistant.py --file-search-only`。查看生成的 `result.json`，核对 `scope` 为 `file-search` 且 `result` 为 `PASS`。首次专项在等待两个 Markdown 结果时超时，同一二进制复跑通过。完整模式省略专项参数，额外覆盖工作流窗口、全屏切换和剪贴板交接。

早期完整模式 `integration/result.json` 通过 265 项。此前失败由菜单栏代理应用的首次 WindowServer 激活竞态引起。修复 `SettingsWindowController.showSettings()` 的激活顺序和下一主循环重试后，`full-focus-fixed-2/result.json` 通过 272 项，覆盖完整工作流、剪贴板、文件搜索、外部夹具排序、目录选择器取消回焦、Esc 返回、快捷键循环和设置窗口尺寸。物理快捷键、真实输入法候选窗、VoiceOver 朗读及系统目录隐私授权仍需实机验证。

本次交付为本地源码、测试和验收记录。安装版与发布流程独立于本轮验证。
