# 分阶段实施计划

## 阶段 1：合同与研究收口

- 固化路由解析、默认建议目录、类型分组和版本迁移的数据合同。
- 补充 Core 契约测试和 Trellis 规范。
- 明确 P0 只改本地授权根，不启用未经确认的目录访问。
- 研究结论落在 `research/routing.md`、`research/roots.md` 和 `research/types.md`，并通过 Trellis context 校验。

## 阶段 2：P0 路由与设置

- 实现统一 find 命令解析器和回车提交。`find `、`/find `、`/find` 加查询文本共用解析结果，拒绝 `/findreport` 隐式触发。
- 实现建议目录模型、首次配置提示、保留 v1 目录配置及失效恢复。
- 实现类型组默认配置、持久化和设置页展示。

## 阶段 3：Core 查询接线

- 将类型过滤从设置传入查询 DTO、协调器和 Catalog，并让旧 DTO 缺省字段按全部类型兼容读取。
- 修正跨根稳定排序、旧查询取消、generation 丢弃和导航范围显示。
- 保持旧查询 API 解码兼容。

## 阶段 4：原生验收与性能

- Core 全量串行测试和 FileSearch 专项测试。
- NativeAlfredHarness 覆盖命令形式、回车、marked text、默认目录确认、撤销、重启、失效恢复和类型组合筛选。
- Settings 离屏浅色/深色及 560/1100 pt 检查。
- 20,000 条临时索引、多个授权根、类型筛选和取消查询性能测试。
- arm64 Debug 构建、swift-format、git diff --check 和独立审查。

## 提交与回滚

每阶段检查任务涉及的文件，保留用户已有未提交修改和 .qoder 内容。出现配置迁移失败时回到 v1 只读恢复态，不删除原始字节。发布、安装替换和 GitHub 推送不在本任务内。
