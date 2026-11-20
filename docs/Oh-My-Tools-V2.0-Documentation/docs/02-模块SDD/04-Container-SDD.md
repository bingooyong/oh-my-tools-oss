# Container Manager --- 详细 SDD

## 1. 组件

-   `ContainerHostRegistry`
-   `DockerExecutableLocator`
-   `DockerCLIAdapter`（首期）
-   `DockerEngineAPIAdapter`（后续）
-   `ContainerInventoryRepository`
-   `ContainerOperationCoordinator`
-   `ContainerLogAdapter`
-   `ContainerStatsSampler`

## 2. Host 发现

候选来源： - 当前 Docker Context。 - `docker context inspect` 返回的
endpoint。 - 用户手动配置的本地 Unix Socket。 - Colima profile
信息（通过现有 Colima Adapter 获取）。

不硬编码单一 socket 路径。远程 SSH Host 首期不自动发现、不自动连接。

## 3. 数据结构

ContainerSnapshot：
`id, name, image, state, health, createdAt, startedAt, ports[], labels, composeProject, hostID, observedAt`

ContainerPortBinding： `containerPort, hostIP, hostPort, protocol`

ImageSnapshot： `id, repoTags[], sizeBytes, createdAt, dangling`

VolumeSnapshot：
`name, driver, mountpoint?, labels, attachedContainers[]`

## 4. 操作

-   list/inspect：只读。
-   start/stop/restart：P1 SafeWrite。
-   remove/prune/volume delete：Destructive，默认关闭。
-   logs/stats：有界读取和采样。
-   exec：后续功能，必须单独授权。

## 5. CLI Adapter 约束

命令使用固定 executable 和参数数组；优先
`docker ps --format '{{json .}}'`、`docker inspect`、`docker logs --tail N`、`docker stats --no-stream`
等可结构化输出的命令。不得通过 shell 管道拼接用户输入。

## 6. 状态和刷新

-   inventory 低频刷新。
-   用户打开详情时主动刷新。
-   长期运行可评估 Docker events。
-   事件流断开后退避重连。
-   缓存数据必须标注 observedAt。
-   running 不代表 healthy。

## 7. 安全

-   默认 local socket。
-   Docker Socket 具有高权限，UI 必须说明风险。
-   删除 Volume 显示数据影响。
-   prune 禁止自动执行。
-   Host endpoint 不允许从不可信 Manifest 覆盖。

## 8. 测试

Engine 不可达、Colima stopped、Context 切换、容器重启、容器
unhealthy、端口映射、容器日志轮转、删除卷确认、CLI 版本不兼容。
