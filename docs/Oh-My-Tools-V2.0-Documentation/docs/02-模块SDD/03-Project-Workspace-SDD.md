# Project Workspace --- 详细 SDD

## 1. 组件

-   `ProjectRegistry`
-   `ProjectManifestLoader`
-   `ProjectManifestValidator`
-   `ProfileResolver`
-   `ServiceDependencyPlanner`
-   `ProjectOperationCoordinator`
-   `ServiceAdapterRegistry`
-   `HealthCheckRunner`
-   `ProjectStateAggregator`

## 2. Manifest Schema 核心结构

``` yaml
schemaVersion: 1
project:
  id: sample
  name: Sample
  root: .
profiles:
  - id: local
    services:
      - id: db
        kind: container
        adapter: docker
        reference: sample-db
      - id: api
        kind: process
        executable: ./bin/dev-api
        arguments: ["--config", "./config/dev.yaml"]
        workingDirectory: .
        dependsOn: [db]
        healthCheck:
          kind: http
          url: http://127.0.0.1:8080/health
          timeoutSeconds: 3
```

禁止在 Manifest 中存放密码、Token 和私钥。环境变量使用 Keychain
reference 或由用户在 UI 临时输入。

## 3. DAG 算法

-   校验服务 ID 唯一。
-   校验依赖均存在。
-   使用 Kahn 或 DFS 检测环。
-   输出分层启动批次。
-   同批次按 maxParallel 限制并发。
-   上游失败后不启动下游。
-   记录每个 Service Operation 的 operationID。

## 4. 启动编排

1.  解析 Manifest。
2.  校验 Schema 和路径。
3.  解析 Profile。
4.  检查可执行文件、端口、依赖、Docker Host。
5.  展示执行计划。
6.  用户确认。
7.  按 DAG 执行启动。
8.  每个节点执行 HealthCheck。
9.  聚合 ProjectState。
10. 输出成功/失败节点和诊断链接。

## 5. 失败与补偿

启动中失败时默认停止本次操作新启动的服务，按逆序补偿；不得停止操作开始前已经运行的服务。用户可配置失败后保留已启动服务，但必须明确展示。

## 6. Stop 语义

Stop 只停止 Manifest 中登记且由本次 Project Operation
管理的服务。对于外部已运行服务显示 External/Not Managed，不得自动停止。

## 7. 状态聚合

-   Healthy：所有 required services 健康。
-   Degraded：可选服务失败或状态陈旧。
-   Starting/Stopping：存在进行中操作。
-   Failed：required service 明确失败。
-   Unknown：关键依赖不可观测。

## 8. 测试

-   依赖环。
-   缺失依赖。
-   启动并发限制。
-   上游失败阻断。
-   用户取消。
-   补偿停止只作用于本次启动服务。
-   已运行外部服务不被误停。
-   Manifest 注入测试。
