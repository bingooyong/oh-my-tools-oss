# Log Center --- 详细 SDD

## 1. 组件

-   `LogSourceRegistry`
-   `LogTailCoordinator`
-   `FileTailAdapter`
-   `DockerLogAdapter`
-   `ProcessOutputAdapter`
-   `LogQueryEngine`
-   `SecretRedactor`
-   `DiagnosticBundleBuilder`

## 2. LogSource 定义

`id, kind, displayName, location, projectID?, serviceID?, containerID?, rotationPolicy, retentionPolicy, redactionProfile, enabled`

来源必须由用户或已登记服务明确添加，不默认扫描用户目录。

## 3. 读取模型

-   文件读取使用增量 offset。
-   处理 truncate/rename/rotation。
-   容器日志采用 Docker Adapter 的 bounded tail/stream。
-   ProcessOutput 只捕获本应用托管进程输出。
-   单来源有独立 buffer 上限。
-   UI 虚拟列表，不一次性加载全部日志。

## 4. 搜索

过滤项：时间范围、级别、关键词、来源、项目、服务、Agent。正则搜索为
P1，必须设置超时和最大输入长度。

## 5. 脱敏

脱敏规则至少覆盖： - `Authorization` - `PRIVATE-TOKEN` - API Key
常见字段 - password/secret/token/cookie - PEM 私钥块 - 用户可配置模式

脱敏在持久化和导出之前执行。UI
可提供"查看原文"仅对本地原始日志文件读取，并提示敏感风险；默认不缓存原文。

## 6. 诊断包

DiagnosticBundle 包含目标服务状态、端口、PID 元数据、最近 N
行脱敏日志、最近健康检查和时间线。默认不包含完整 Agent transcript。

## 7. 验收

-   大文件读取内存有界。
-   轮转/截断处理正确。
-   多来源取消有效。
-   日志注入/ANSI 控制字符不会破坏 UI。
-   Secret 脱敏测试通过。
-   导出文件路径由用户选择。
