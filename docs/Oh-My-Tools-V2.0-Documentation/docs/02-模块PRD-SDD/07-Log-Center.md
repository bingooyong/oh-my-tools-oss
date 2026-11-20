# Log Center --- PRD + SDD

## 1. 目标

统一查看本地服务、Agent、容器和项目日志，形成从故障状态到日志证据的快速定位链路。

## 2. 日志来源

dsh 输出、用户登记的服务日志文件、Docker stdout/stderr、Agent
运行摘要/结构化事件（不默认保存完整对话）、Oh My Tools 操作日志、Doctor
诊断日志。

## 3. 功能

P0：来源注册、实时
tail、级别过滤、关键词搜索、自动滚动开关、复制选中行、关联
Project/Service/Agent、错误上下文导出。

P1：时间范围、多来源并排、受限正则搜索、异常聚类、AI
分析提示词导出（不自动上传）。

## 4. 技术设计

LogSource
Adapter：FileTailAdapter、DockerLogAdapter、ProcessOutputAdapter、AgentEventAdapter。

LogRecord：timestamp、sourceID、level、messageRedacted、correlationID、processID?、projectID?、serviceID?。

## 5. 性能与安全

-   流式读取，不一次性加载全文件。
-   UI 使用有界缓存。
-   搜索限制时间跨度、最大行数和输出长度。
-   日志轮转后重新定位文件。
-   脱敏 Token、密码、Cookie、Authorization、私钥 PEM。
-   原始日志不默认复制到长期数据库。
-   用户配置保留期限。
-   不读取未登记目录。

## 6. 故障诊断闭环

Service Failed → 查询 PID/Port → 关联 LogSource → 获取最近 N 行 → 生成
DiagnosticBundle → 用户复制给 Agent。

## 7. 验收

-   大文件 tail 不导致内存持续增长。
-   文件轮转后继续读取。
-   Docker 日志正确关联容器。
-   脱敏测试覆盖常见 Secret。
-   取消搜索后停止读取。
-   导出包不含凭证。
