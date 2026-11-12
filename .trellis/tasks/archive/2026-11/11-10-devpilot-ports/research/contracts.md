# Ports 冻结实施合同

状态：合同冻结且对应Core/App实现已落地；2026-11-11最新Core全量393 tests / 38 suites通过，原生harness为9组模型检查/9张预览，G08真实私有tmux服务停止整链PASS。G03/G04及G16a实际菜单/键盘/视觉证据和最终聚合已独立核对，PORT-07/09当前范围验收完成；G16b VoiceOver按2026-11-11用户决定DEFERRED-user。未package/install/archive。适用所有Ports子任务和复用DP-06；既有type anchor见repository-audit.md。以下取舍在规划阶段已确定，实施不得默默更换。

## A. Rich scan与旧DTO兼容

保留现有public Codable `ProcessIdentity`、`PortListener`、`PortInspection` **原样**（不增字段、不改解码）。以下新类型Sendable/Equatable，只有实际UI需要才暴露public，不对观察数据持久化。

- `PortScanScope`: allVisible / port(UInt16) / process(Int32)。PID>1、port1...65535；scope进入查询合并key，局部不能覆盖全局。
- `PortAddressFamily`: ipv4 / ipv6；不确定族作为issue，不伪装为ipv4。
- `PortSocketObservation`: pid:Int32, uid:UInt32, processName:String, fileDescriptor:String, address:String, port:UInt16, family:PortAddressFamily, protocol:tcp, tcpState:listen, identity:ProcessIdentity?。必要字段缺失不成为完整可操作记录；字段外还允许typed issue记录。
- `ScanCoverage`: visibleToCurrentUser（无全机完整变体）。
- `ScanIssue`: typed transport timeout/cancel/outputLimit/incomplete/permission/tool/parse/unsupportedRecord等；禁止raw stderr作为默认description。
- `ListenerScanResult`: scope, observedAt:Date, elapsed:Duration, sockets:[PortSocketObservation], status:ready/partial/failed/cancelled, coverage, issues。scanner只产生观察结果，无generation。
- `PortScanSnapshot`: result:ListenerScanResult, generation:UInt64, snapshotID:UUID, isStale:Bool。inventory分配单调generation，不接受scanner伪造。
- `PortRowKey`: verified(pid,startSeconds,startMicroseconds,port)或observed(snapshotID,pid,port)。未知birth不跨扫描继承选择；identity详情取得后重建键，不把PID当永久身份。
- `NativeIdentityStamp`（internal）: pid, realUID, effectiveUID, startSeconds/startMicroseconds, executable canonical path；用于动作proof，Date仅供domain/display兼容，cwd可选但保护/服务要求时必须可得。

接口返回以上类型，不用throws-only数组掩盖partial。scanner错误转换typed失败；未知数据不会靠optional默认值变成授权。

### Legacy adapter与消费者

`LegacyPortInspector`实现现有PortInspecting，将rich sockets逐项转为旧PortListener（保留PID/FD/address/port/identity；有意丢family/name/UID显示字段）。ready且无issue时error=nil；其余按现有DomainError可表达原因映射，不能映射成功。coverage限定须在调用文档保留。

| 消费者 | 使用合同 |
| --- | --- |
| 新Ports UI、过滤、详情选择 | rich PortScanSnapshot |
| 新冲突检查、DP-06确认/复探 | fresh rich PortScanSnapshot + NativeIdentityStamp，禁止经legacy adapter获执行资格 |
| DshStatusMonitor | 共享rich scan的port scope，转换为现有独立DshCheckState；partial/failed→unknown |
| DshLifecycleController | 同rich fresh端口观察保留原exact session/group/ancestry proof；无空结果放宽 |
| 原未接入的新旧PortInspecting消费者/测试 | LegacyPortInspector保留原schema；原有字节fixture继续解码 |

## B. Ports偏好精确表示

唯一本体键：`devpilot.ports.preferences`，值为UTF-8 JSON的Data。旧maintenance/dsh/login键不读取为Ports配置，也不被写入。

```json
{
  "schemaVersion": 1,
  "settings": {
    "enabled": true,
    "refreshOnOpen": true,
    "refreshIntervalSeconds": 10,
    "scanTimeoutSeconds": 3,
    "showSystemProcesses": true,
    "showIPv6": true,
    "showLoopback": true,
    "enableTermination": false,
    "allowForceKill": false,
    "favorites": [],
    "protectedPorts": [],
    "defaultFilter": "all",
    "showAssociatedFirst": true,
    "auditRetentionDays": 7,
    "auditMaximumBytes": 3145728
  },
  "recoveryBackup": null
}
```

strict schema：Boolean不接受整数/字符串；interval为Int5...60，timeout Int1...10，retention Int1...30，auditMaximumBytes Int1048576...16777216；favorites/protectedPorts为去重port数组1...65535、各最多128项，默认filter四值all/currentUser/associated/favorites。已支持schema未知字段拒绝，缺必填字段拒绝；recoveryBackup仅nullable已定义对象。值Data最大64KiB。所有执行配置以完整valid snapshot发布，不靠解码fallback执行。

- 键缺失：提供内存默认，加载不写。首次显式有效保存才写。
- 不为Data、坏JSON、未知schema、invalid field、oversize：原值完整保留；显示可恢复错误，内存read-only defaults，启用/force为false；加载、打开设置和修改其他maintenance值均不得覆写此键。任何Ports保存先报“请显式恢复”。
- 正常保存：重新读取当前原值并与加载revision（原property-list序列化摘要）比对，外部修改时拒绝覆盖并重读；保留现有recoveryBackup原样，验证新envelope后单键set，再readback确认。无UserDefaults磁盘同步/多进程CAS原子性承诺，读取至set残余并发变化明确保留限制；App内serial store防重入。

### 显式恢复与原值备份

无独立backup key。`recoveryBackup`对象精确字段：`capturedAtUTC` ISO8601 string，`sourceKey` 固定本体键，`encoding` 固定`binary-plist-base64`，`originalValueBase64`为原UserDefaults property-list对象序列化后的完整base64。若原值是Data，其每个原始字节均保留；String/number/array/dictionary/date同样保留原类型和值。不包含用户其他defaults。

恢复顺序：显示只读错误与“恢复端口默认设置”→明确确认会关闭终止并保留原值→重读原值校验revision→serialize/encode backup（整个新envelope须<=64KiB，无法备份则零写入并说明）→新envelope={schemaVersion1, defaults, backup}→一次set本体键→readback/decode校验，才发布新默认。原值缺失的reset不需要backup。正常保存不会删backup；下一次显式reset将当时完整envelope作为新原值备份（包含此前backup），不得静默裁掉历史，超限时拒绝而不是丢备份。不设自动过期/后台清理；没有无确认清备份操作。

单键envelope使替换后的逻辑值总是携带原值快照；不声称抵抗断电或并发外部defaults writer。备份仅为恢复保障，未知版本数据不可自动迁移。

## C. 信号、服务路由和审计提交点

通用TERM proof：完整native身份、全部socket集合、association、config/policy revision、action、deadline及private nonce。confirm消费后不可再用；每次await后重新审视取消/identity。

顺序：consume → revalidate → 完整append意图 → cancellation check → **第二次fresh目标/端点/关联/策略核验** → 最后native stamp读取 → 同步单个正PID SIGTERM（中间无await/actor hop）→ wait/rescan → append outcome。最终检查和POSIX信号仍非原子；不得宣称根治TOCTOU。意图后的拒绝记录no-signal结果；所有结果写失败都不触发重发。

这里append仅承诺OperationJournal整条write成功返回，不新增fsync/F_FULLFSYNC，不宣称crash-durable。意图write失败零动作；结果write失败UI明确“请求已提交，审计写入失败”。数据为typed新增PortAuditEvent（operationID/timestamp/action/ports/pid/identityDigest/associationID/stage/outcome/reason/durationMs）；由journal安全存储兼容接纳此事件，旧OperationDiagnosticEvent行为/解码必须回归。raw argv/env没有字段。

服务Stop同一router持外层proof（所有目标socket、association/config、inner DshStopConfirmation），记录意图后复核外层，再调用现有controller重验内层tmux proof；其提交前guard再进行一次有界fresh全部影响socket比较、live policy/config及native身份核验，外层wall/monotonic双截止共同约束；只有router写该次port audit，controller不复制新PortAuditEvent。audit失败不调用stop，拒绝/结果有事件，不把外部关联提升ownership。现有服务卡片和Ports页使用同一dispatcher/operation lock；关闭普通进程结束开关不禁用服务Stop。

## D. Gate结果规则

2026-11-11用户针对旁白播报明确回复“什么场景需要旁白播报？暂时不需要”。据此仅将VoiceOver延期：原PORT-G16拆为G16a（实际菜单/键盘/视觉，仍必需）和G16b（VoiceOver，DEFERRED-user）。G16b不记PASS，本次本地交付不以其为阻塞；其余需求和安全门禁不变。原始需求快照和规划复核保留历史要求。

必需：PORT-G01–G08、PORT-G09a（TERM不自动升级/能力不足zero KILL）、PORT-G10–G15、PORT-G16a（实际菜单/键盘/视觉）全部PASS，才允许PORT-10打包/安装/归档本模块。任一必需FAIL/BLOCKED都停在PORT-09修复。G16a截图/编译不替代菜单hit test/键盘。G16b VoiceOver保留DEFERRED-user与未验证说明；不得把菜单、键盘、AX树或截图替代其播报验证。

条件：PORT-G09b（force成功/独立确认/身份绑定）只有受支持平台能力已证明且准备交付时纳入必需。默认macOS14能力未证明→记录N/A-unsupported且产品force不可用，明确未测试强制成功；不是把必需失败标N/A。完整Runner/YAML门禁属于原DP，保持未完不阻止本模块限定范围验收。
