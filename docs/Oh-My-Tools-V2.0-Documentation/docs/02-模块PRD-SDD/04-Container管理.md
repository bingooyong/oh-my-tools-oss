# Container Manager --- PRD + SDD

## 1. 目标

在现有 Colima 管理能力之上增加 Docker 容器与资源视图。Colima 管理 VM
生命周期；Container Adapter 管理 Docker Engine 资源，职责不能混淆。

## 2. 支持范围

P0：发现 Docker CLI 和本地 Engine Socket；支持 Colima 默认
context/用户选择
context；容器列表、inspect、start、stop、restart；端口映射；容器日志；CPU/Memory
低频采样；健康状态。

P1：Images、Volumes、Networks、Compose
Project、磁盘使用、容器终端（单独确认）。

不做：远程 Docker Host 默认接入、自动 prune、自动删除
Volume、默认修改容器内文件。

## 3. 技术方案

长期采用 Docker Engine API；首期可通过 Docker CLI Adapter
完成只读和常用生命周期操作。Docker Engine API 有版本协商机制，需读取
daemon/client
版本并按能力降级：https://docs.docker.com/reference/api/engine/

Docker
Host：id、displayName、engineKind、socketPath、contextName、engineVersion、apiVersion、connectionState。

## 4. 安全

-   默认仅本地 Socket。
-   不把 Docker Socket 暴露到网络。
-   删除容器/镜像/卷必须确认。
-   Volume 删除显示挂载容器及不可恢复警告。
-   prune 永不自动执行。
-   容器日志脱敏。
-   容器内 exec 需要显式输入，不允许任意 MCP 调用。

## 5. 验收

-   Colima 未启动显示依赖未就绪。
-   Docker Engine 不可达显示连接错误。
-   容器状态与 Docker inspect 一致。
-   停止/重启后验证最终状态。
-   端口映射与 Ports 模块关联。
-   删除卷需要二次确认。
-   Docker CLI 不存在时应用不崩溃。
