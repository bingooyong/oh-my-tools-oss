# 文件搜索文档类型与查询接线调研

## 当前实现证据

- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/FileSearch.swift:16-87` 的 `FileSearchQuery` 已有 `kind` 和 `fileExtensions`，并在本地查询中进行规范化。
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/FileSearchCatalog.swift:395-410` 已按 `kind` 和扩展名过滤，扩展名比较使用折叠后的文件名。
- `apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/FileSearchContracts.swift:31-86` 的 `FileSearchQueryDTO` 当前没有 `kind` 或 `fileExtensions`。`FileSearchIndex.search(FileSearchQueryDTO)` 重新构造本地查询时也没有传递这两个字段，因此经过 DTO 序列化边界会丢失筛选条件。
- `apps/mac-devpilot/Apps/MacDevPilot/AlfredCommandCoordinator.swift:1232-1306` 目前只按文本、目录和排序聚合结果，设置页没有类型组或扩展名配置。

## 推荐模型

新增版本化 `FileSearchTypePreferences`，提供文本、代码、数据、办公、图片、音视频、压缩包和无扩展名文件八个内置组。每组包含稳定 ID、标题、启用状态、扩展名集合和是否包含无扩展名文件。扩展名写入时去前导点、Unicode 折叠、限制单项长度和总数量。支持多组选中和自定义扩展名。

空的启用集合表示全部类型，以兼容旧配置并避免迁移后意外隐藏所有结果。非空集合在 Coordinator 创建 `FileSearchQuery` 时合并为规范化扩展名集合，同时把 `kind`、扩展名和无扩展名策略传入 DTO。DTO 新字段采用可选解码默认值，保证旧序列化查询仍可读取。

## 验收矩阵

- 默认配置能展示八个类型组和扩展名摘要，用户可以多选、取消和编辑自定义扩展名。
- `.MD`、`.md` 和带 Unicode 的扩展名按大小写无关规则一致匹配。
- 启用无扩展名组时命中无扩展名普通文件，目录不被误当成无扩展名文件。
- DTO 编解码保留 root、generation、snapshot、kind、扩展名和 provenance，旧 DTO 缺少新字段时按全部类型读取。
- 多根结果排序在分数、名称和相对路径相同的情况下使用规范化相对路径和 root UUID 稳定打破平局。
