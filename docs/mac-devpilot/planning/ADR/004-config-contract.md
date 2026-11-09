# ADR-004：类型化 YAML、只读未知版本与安全写回

状态：规划决策。参考 PRD/SDD §2.6、§5 和示例 YAML。

## 决策

使用 Codable + 真正 YAML parser；按原 PRD 评估 Yams YAMLDecoder/YAMLEncoder。候选 6.2.2 不是已锁定版本；DP-02 先核验官方 release、MIT 许可证、Swift 6/macOS 14 兼容性，随后精确锁定并保存 Package.resolved/许可证证据。本轮不安装依赖。

schemaVersion=1 采用严格字段集合、区分 kind 的 enum、唯一 serviceID、合法端口/时间范围和白名单变量。P0 只允许 colima/tmuxProcess；未知 kind 不进入可执行路径。

未知更高版本保留文件原字节且只读；同版本未知字段、重复键或非法值返回清晰诊断并保留原文件，不静默丢弃再保存。内存保留最后可用配置。未来兼容新增字段应显式迁移 schema，不靠无类型字典跨业务层传播。

保存步骤为：校验草稿 → 确认外部文件版本未变 → 私有临时文件 → 备份 → 同卷原子替换 → 更新快照。失败不破坏旧文件，备份策略与符号链接边界有专门用例。热加载不覆盖尚未保存的编辑草稿。

## 安全不变量

`retainManagedServicesOnQuit=true`、`launchAtLogin=false`、`enableForceKill=false` 为默认。`requireConfirmationForTerminate=false` 不被接受；safety 中的 requireManagedOwnershipForStop/rejectExternalPortOccupant 也不可被设为 false 来绕过 P0 保护。

导入/加载配置只产生待验证数据；变化的 executable/arguments/environment/workingDirectory 使已有信任失效。运行中的 operation 绑定不可变配置快照，热更新不能把进行中的 stop 重定向到新对象。

`/Users/example/.../deepseek-harness` 只代表源示例；正式模板用用户绑定目录或受控 HOME token，不编译为默认目录。真实账号或密钥不得进入配置模板/日志。

## 验证

DP-02 测 schema/token/URL/信任摘要；DP-08 测真实 YAML parser、重复键、未知字段、写入中断、备份恢复、外部冲突与新版本只读。DP-07 的 UI 不自行解释配置。
