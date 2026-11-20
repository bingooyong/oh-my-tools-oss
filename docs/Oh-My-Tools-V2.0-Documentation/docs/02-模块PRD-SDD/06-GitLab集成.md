# GitLab Integration --- PRD + SDD

## 1. 目标

面向自建 GitLab
提供本地只读研发工作台，聚合用户关注项目、MR、Pipeline、Job 和失败摘要。

## 2. P0 功能

-   配置 GitLab Base URL。
-   连接测试。
-   Keychain 保存 Token。
-   查询用户可访问项目（分页）。
-   项目收藏。
-   查询 Opened Merge Requests。
-   查询 Pipeline 状态。
-   查询失败 Jobs。
-   点击打开 GitLab Web 页面。
-   手动刷新和低频自动刷新。

P1：MR Review 待办、Pipeline 失败摘要、负责人筛选、多 GitLab
实例、Webhook（单独安全评审）。

## 3. API

优先 REST API v4： - GET `/api/v4/projects` - GET
`/api/v4/projects/:id/merge_requests` - GET
`/api/v4/projects/:id/pipelines` - GET
`/api/v4/projects/:id/pipelines/:pipeline_id/jobs`

官方文档： - https://docs.gitlab.com/api/api_resources/ -
https://docs.gitlab.com/api/merge_requests/ -
https://docs.gitlab.com/api/pipelines/ -
https://docs.gitlab.com/api/jobs/

## 4. 认证与限流

-   Token 使用 `PRIVATE-TOKEN` Header 或官方推荐认证方式。
-   首期建议 read_api 最小权限；以实际 GitLab 版本支持为准。
-   401：认证失效；403：权限不足；429：遵循 Retry-After。
-   分页读取必须有最大页数和取消机制。
-   不在 URL query 中传 Token。
-   不记录 Authorization Header。

认证参考：https://docs.gitlab.com/api/rest/authentication/

## 5. 缓存

缓存项目、MR、Pipeline 必要字段，按资源类型设置 TTL。过期数据显示
Stale，不伪装为实时。

## 6. 验收

-   支持自建 GitLab HTTPS URL。
-   自签证书需用户明确配置 CA，不默认关闭 TLS 验证。
-   Token 只存 Keychain。
-   正确处理分页、超时、限流和权限错误。
-   项目列表不会无限拉取全实例。
-   默认没有远端写操作。
