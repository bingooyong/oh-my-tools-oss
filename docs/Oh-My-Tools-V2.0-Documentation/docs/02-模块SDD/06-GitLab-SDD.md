# GitLab Integration --- 详细 SDD

## 1. 组件

-   `GitLabInstanceRegistry`
-   `GitLabCredentialStore`
-   `GitLabHTTPClient`
-   `GitLabPagination`
-   `GitLabRateLimiter`
-   `GitLabProjectRepository`
-   `MergeRequestRepository`
-   `PipelineRepository`

## 2. Instance 配置

`id, baseURL, apiVersion, credentialReference, tlsPolicy, displayName, enabled`

URL 必须 HTTPS（测试环境允许用户显式配置自签 CA）；拒绝 URL
中嵌入用户名密码。重定向不得把 Authorization Header 转发到不同 Host。

## 3. API 使用

-   `GET /api/v4/projects`
-   `GET /api/v4/projects/:id/merge_requests?state=opened`
-   `GET /api/v4/projects/:id/pipelines`
-   `GET /api/v4/projects/:id/pipelines/:pipeline_id/jobs`

分页参数与 GitLab 版本能力通过 API 文档/响应头确认；避免全实例无界扫描。

## 4. HTTP 策略

-   默认连接超时 5 秒、请求超时 15 秒（值可配置）。
-   401/403 不自动重试。
-   429 读取 Retry-After。
-   5xx 指数退避并加抖动，最大重试次数有限。
-   取消请求时停止后续分页。
-   缓存结果带 fetchedAt 和 stale 状态。

## 5. 安全

Token 存 Keychain，使用最小 read_api scope；Header
和响应体中的敏感字段不写日志。首期不创建 MR、不评论、不合并、不触发
Pipeline。

## 6. 数据表

-   gitlab_instances
-   gitlab_projects
-   merge_requests
-   pipelines
-   pipeline_jobs
-   sync_cursors

仅缓存列表所需字段，避免复制全部远端数据。

## 7. 测试

-   GitLab Self-Managed URL。
-   401/403/404/429/5xx。
-   分页与重复数据去重。
-   证书验证失败。
-   Token 过期/撤销。
-   跨 Host 重定向。
-   用户无项目访问权限。
-   取消分页。
