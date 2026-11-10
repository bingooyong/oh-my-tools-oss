# ADR-004：类型化 YAML、只读未知版本与安全写回

状态：实施中，2026-11-09。参考 PRD/SDD §2.6、§5 和示例 YAML。

## 决策

使用 Codable + Yams YAMLDecoder/YAMLEncoder。DP-02 已核实官方 6.2.2 release 和 MIT 许可证，精确锁定提交 `a27b21e0c81c5bf42049b897a62aaf387e80f279` 并生成 Package.resolved；编译/测试证据由阶段验收记录提供。许可证副本在 `apps/mac-devpilot/docs/licenses/`。

采用两遍解析：先用该固定版本随附的 CYaml 事件接口限制输入 1 MiB、嵌套 32 层和 50,000 个事件，并拒绝 alias/anchor/显式 tag/多文档；再用 Yams Node 校验与严格 Codable 解码。固定版本 CYaml 自带进程全局的 1000 层默认限制，本应用不修改它；产品的更低深度限制由每次解析独立计算。不能用树生成后的深度检查防止树生成期间栈耗尽。允许示例中的 flow arrays 和带引号的普通参数，不用字符串黑名单代替 YAML parser。

Yams 不公开事件 API，且 CYaml 不是独立公开 product。本阶段有意使用 `internal import CYaml`，只耦合固定提交中的内部模块，不引用 `.build` 路径或泄露 CYaml 类型到公共接口。SwiftPM 和 Xcode 编译必须验证模块可见性；任何 Yams/Xcode 升级必须重验此边界。详见 DP-02 `research/yams.md`。

schemaVersion=1 采用严格字段集合、区分 kind 的 enum、唯一 serviceID、合法端口/时间范围和白名单变量。P0 只允许 colima/tmuxProcess；未知 kind 不进入可执行路径。

未知更高版本保留文件原字节且只读；同版本未知字段、重复键或非法值返回清晰诊断并保留原文件，不静默丢弃再保存。内存保留最后可用配置。未来兼容新增字段应显式迁移 schema，不靠无类型字典跨业务层传播。

保存步骤为：校验草稿 → 确认外部文件版本未变 → 私有临时文件 → 备份 → 同卷原子替换 → 更新快照。失败不破坏旧文件，备份策略与符号链接边界有专门用例。热加载不覆盖尚未保存的编辑草稿。

## 安全不变量

`retainManagedServicesOnQuit=true`、`launchAtLogin=false`、`enableForceKill=false` 为默认。`requireConfirmationForTerminate=false` 不被接受；safety 中的 requireManagedOwnershipForStop/rejectExternalPortOccupant 也不可被设为 false 来绕过 P0 保护。

导入/加载配置只产生待验证数据；变化的 executable/arguments/environment/workingDirectory 使已有信任失效。运行中的 operation 绑定不可变配置快照，热更新不能把进行中的 stop 重定向到新对象。

`/Users/example/.../deepseek-harness` 只代表源示例；正式模板用用户绑定目录或受控 HOME token，不编译为默认目录。真实账号或密钥不得进入配置模板/日志。

## 验证

DP-02 提前交付真实 YAML parser、重复键/未知字段拒绝、schema/token/URL/信任摘要；DP-08 在此基础上测试文件写入中断、备份恢复、外部冲突与新版本只读保留。DP-07 的 UI 不自行解释配置。

## 版本基线与配置导出

v1 无历史版本，不能编造 v0 迁移。提供明确版本分派接口；只有登记且测试过的迁移可写回，写前备份、失败恢复。未支持的新旧版本均保持只读。
导出为可移植 YAML，预览敏感 env 替换项；不包含 state/ownership/nonce/信任材料。重新导入需要校验和重新授权，不能直接启动。DP-08 建模型，DP-07 做文件选择/预览交互。
