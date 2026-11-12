# 通用服务目录与配置驱动设置：技术设计

## 1. 设计裁决

配置文件`~/Library/Application Support/MacDevPilot/config.yaml`是服务定义的唯一权威来源；YAML只提供值和服务实例，不提供可执行脚本、SwiftUI、任意字段类型或安全策略。编译到App的`ServiceDriverRegistry`提供有限的字段描述、强类型转换、探测和动作能力。dsh是`tmuxProcess`的一份预置服务定义，不再是顶层UI概念；Colima同样是`colima`驱动的一份服务定义。

同一驱动的新实例只新增配置，不修改Swift、不重新编译。新增执行机制必须新增受审计的驱动、编辑器描述和适配器，并重新走安全验收。未知驱动仍显示为只读配置，动作明确为不支持。

## 2. 层次与数据流

```text
config.yaml
  -> ConfigRepository(actor): raw/draft, parse, validate, lastGood, backup, revision/digest, conflict
  -> ConfigSnapshot: immutable typed DevPilotConfiguration + trust state
  -> ServiceRegistry: stable serviceID -> configured definition + DriverHandle
  -> ServiceDriverRegistry: kind -> driver (adapter + field descriptors + recipe)
  -> ServiceDashboardModel: [ServiceSnapshot] + per-ID OperationState
  -> Menu / Services Settings master-detail
```

`ConfigRepository`复用ConfigurationCodec/Validator；在同一私有目录以临时文件、fsync/原子替换和备份写入。监听器只能产生候选快照；导入、保存、热加载绝不启动/停止、探测、注册登录项或消费授权。

`ConfigSnapshot`含完整配置摘要。修改executable、arguments、environment、cwd、session、ports、health或kind即生成新digest，撤销旧授权、旧确认和未保存动作。运行中的操作捕获immutable snapshot，不随编辑草稿变化。

## 3. 驱动和字段合同

```swift
protocol ServiceDriver {
  var kind: ServiceKind { get }
  var editor: ServiceEditorDescriptor { get }
  func makeAdapter(definition: ServiceDefinition, context: DriverContext) throws -> ServiceAdapter
  func validate(_ draft: ServiceDraft) throws -> ServiceDefinition
}

struct ServiceEditorDescriptor {
  let fields: [ServiceFieldDescriptor]
  let capabilities: ServiceCapabilities
}
enum ServiceFieldValue { case text(String), bool(Bool), integer(Int), path(String), ports([Int]), loopbackURL(String), stringList([String]), keyValueList([KeyValueDraft]) }
```

字段ID由驱动固定，值由配置提供。表单渲染器只支持上述有限控件；敏感环境变量始终以遮罩显示。禁止`[String: Any]`穿透Core、远程UI schema、表达式、`sh -c`、`eval`和拼接命令。字段保存先形成强类型definition，再运行现有validator。

Phase 1仅把`colima`和`tmuxProcess`接入Registry并保留dsh固定生命周期兼容层；该兼容层必须显式绑定`dsh.web` serviceID，不能接受任意配置冒充通用停止证明。Phase 2才实现通用managed-tmux start/stop：结构化argv、App创建记录、Runner授权、全端点/身份/审计复核，完成前动作显示unsupported。

## 4. 设置与菜单UX

顶层收敛为`通用 / 服务 / 端口`。服务页为680–820pt master-detail：左栏搜索、kind/启用筛选、排序和服务列表；每行显示模板图标、name、kind、状态、自启。右栏显示普通字段、驱动字段、健康检查、安全策略、脱敏命令预览、保存/复制/禁用/删除。每个服务有独立draft；切换服务先提示未保存或保留草稿。50个同类服务不增加页面或Dashboard属性。

菜单栏由`[ServiceSnapshot]`投影，使用稳定serviceID和配置排序；未知/部分状态有界展示。隐藏只影响显示；禁用/删除不隐式停止已运行进程。dsh服务卡片可显示固定兼容动作，但文案和配置入口使用服务名/ID，不出现专用顶层tab。

## 5. 偏好与迁移

新增版本化`ServiceUIPreferencesEnvelope`：`schemaVersion`、`byServiceID`（visible、autoStart、sortIndex、favorite）及内嵌原始备份/迁移状态。首次没有config.yaml时，将现有`showColima/showDsh/autoStartColima/autoStartDsh`和dsh目录/skipBuild映射到配置/服务ID；写入、回读、重新校验成功后记录迁移完成。旧UserDefaults key暂不删除；失败保留原值、关闭危险动作并显示恢复入口。若已有config.yaml，不能用旧偏好覆盖定义。

配置文件与UI偏好分离：服务定义的name/kind/argv/cwd来自YAML；visible/autoStart/favorite来自受控UI envelope，不生成第二份服务定义。登录项状态仍由SMAppService读取。

## 6. 兼容、信任、回滚

- schema v1当前支持；v2只在明确迁移规则、先备份后原子写回时启用。未知高版本、未知字段、坏YAML保留原字节和lastGood，只读。
- 导入默认未信任；定义变化需用户重新确认，不能自动启动。autoStart只在下次App启动、快照通过、驱动支持、工具/身份/端口冲突检查后执行。
- 删除/禁用配置从不发送Stop；停止仍需要原服务控制器或未来通用driver的完整ownership proof。
- 回滚先恢复上一份配置和UI envelope，再重启App；不删除外部服务、不注册登录项、不改真实Colima/dsh。

## 7. 分阶段边界

A ConfigRepository+迁移/冲突；B Registry/只读投影；C Services master-detail与动态表单；D Dashboard/menu按ID迁移；E通用managed-tmux授权启停；F删除专用偏好/字段。每一阶段都保留兼容桥和可回滚证据，不能在A–D阶段宣称任意服务可启停。
