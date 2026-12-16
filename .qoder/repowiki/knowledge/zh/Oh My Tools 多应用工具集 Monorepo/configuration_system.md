## 总体方案

本仓库是 Monorepo，包含多个独立宿主（Web、Tauri 桌面壳、macOS 菜单栏应用）以及开发/代理工作流（Trellis、Codex），每个宿主采用各自生态的配置文件格式，没有跨宿主的统一运行时配置中心。

| 宿主 / 工具 | 主要配置格式 | 加载库 / 机制 | 关键文件 |
|---|---|---|---|
| Web (Vue/Vite) | 通过 `import.meta.env` 注入的环境变量，由 `figue` 做 schema 校验 | `apps/web/src/config.ts` 使用 `figue()` 定义类型化配置树，调用 `.loadEnv({ ...import.meta.env, PACKAGE_VERSION })` 后 `.validate().getConfig()` | `apps/web/src/config.ts`, `apps/web/vite.config.ts` |
| Tauri 桌面壳 | JSON Schema (`$schema: https://schema.tauri.app/config/2`) | Tauri 构建期读取 `tauri.conf.json` | `apps/desktop/src-tauri/tauri.conf.json` |
| macOS DevPilot | YAML + JSON（服务配置 + 偏好设置） | Swift `ConfigRepository` 使用自定义 `ConfigurationCodec` 解析 YAML；剪贴板设置走 `UserDefaults` JSON 负载（v1） | `Packages/DevPilotCore/Sources/DevPilotCore/ConfigRepository.swift`, `ConfigurationModels.swift`, `Apps/MacDevPilot/ClipboardPreferences.swift` |
| Trellis 工作流 | YAML | Trellis CLI 自行解析 `.trellis/config.yaml` | `.trellis/config.yaml` |
| Codex 工作流 | TOML | Codex CLI 合并用户级 `~/.codex/config.toml` 与项目级 `.codex/config.toml` | `.codex/config.toml` |

## Web 端配置：`figue` 类型化配置

`apps/web/src/config.ts` 以单一 `config` 对象暴露所有运行时开关，结构如下：
- `app.version`、`app.lastCommitSha`、`app.baseUrl`、`app.env` — 来自 `PACKAGE_VERSION`、`VITE_VERCEL_GIT_COMMIT_SHA`、`BASE_URL`、`VITE_VERCEL_ENV`
- `plausible.isTrackerEnabled`、`domain`、`apiHost`、`trackLocalhost` — 来自 `VITE_TRACKER_ENABLED`、`VITE_PLAUSIBLE_DOMAIN`、`VITE_PLAUSIBLE_API_HOST`、`VITE_SHOW_BANNER`、`VITE_SHOW_SPONSOR_BANNER`

每个字段都声明了 `format`（`string` / `boolean` / `enum`）、`default`、可选的 `env` 映射和 `doc`。`loadEnv` 额外把 Vite 在构建时静态替换的 `PACKAGE_VERSION` 字符串注入进来（注释明确说明这是为了绕过 Vite 的 `define` 替换）。`plausible.plugin.ts` 通过 `@/config` 注入并启用/禁用 Plausible 追踪。

约束：`app.env` 仅允许 `production | development | preview | test`；其他值会被 `figue.validate()` 拒绝。

## Tauri 桌面壳：`tauri.conf.json`

`apps/desktop/src-tauri/tauri.conf.json` 遵循官方 JSON Schema（`$schema: https://schema.tauri.app/config/2`），集中声明产品名称、版本号、identifier、构建命令（调用 `pnpm --filter it-tools exec vite build`）、窗口尺寸、CSP、打包目标与 macOS 最低版本 12.0。Rust 侧还定义了 `ServerConfig` 结构体用于本地静态服务器运行参数，但无外部 YAML/TOML 配置入口。

## macOS DevPilot：`ConfigRepository` 安全配置存储 + `ClipboardPreferences`

Swift 端的 `ConfigRepository` 是服务配置的**唯一文件边界**（源码注释明确："The sole file boundary for service definitions and local execution-plan approvals"），负责读写以下文件：
- `config.yaml` — 活动配置
- `config.previous.yaml` — 上一次备份
- `config.last-good.yaml` — 最后已知可用配置
- `service-trust.json` — 服务执行信任/审批摘要

核心行为：
- `initializeIfMissing` 原子创建首个配置（并发冲突不覆盖已有文件）
- `save` / `importConfiguration` 先 `ConfigurationCodec.decode` 验证整个文档再写入
- `approve(serviceID)` 计算 `ServiceExecutionDigest` 并把哈希存入 `service-trust.json`，随后回读配置确认 revision 未变化，否则抛出 `conflict`
- `exportConfiguration` 对 argv/environment 等敏感字段输出 `<redacted>` 模板
- 所有错误归一化为 `ConfigRepositoryError`（`missing` / `unsafeStorage` / `ioFailed` / `conflict` / `readOnly` / `invalidTrust` / `verificationFailed` / `unsupportedSchemaVersion` / `invalidConfiguration`）
- 通过 `CatalogPrivateDirectory` 进行身份验证与权限检查，目录不安全时直接返回 `unsafeStorage` 而非泄露原始字节
- `ConfigRepositoryState` 暴露单调递增的 `observationSequence`、`revision`、`diagnostic`、`unsupportedServices` 供 UI 消费

YAML 模型位于 `ConfigurationModels.swift`，使用 `Decodable` 枚举 `ServiceKind` 区分 `colima` 与 `tmuxProcess` 两种服务类型，顶层 `Configuration` 带 `schemaVersion: Int` 字段（当前为 1），并提供 `GlobalSettings`、`ToolPaths`、`HTTPHealthConfiguration`、`TmuxProcessConfiguration` 等子结构，全部使用 `rejectUnknownKeys` 做未知字段拒绝。

此外，剪贴板历史功能引入独立的轻量偏好层：`ClipboardPreferences` 基于 `UserDefaults`（key = `devpilot.clipboard.preferences.v1`）序列化 JSON Payload，Payload 含 `version: Int` 与 `settings: ClipboardSettings`，`load()` 校验 `version == 1` 且大小 ≤ 64 KB，并在快照或字段不合法时返回 `(ClipboardSettings(), needsReset: true)`；`reset()` 删除该 key。`SmartBreakController` 恢复中断任务时会复位剪贴板状态（配合该 preferences），使其与原有服务目录、端口管理并列，保持在同一 Xcode 目标内。

## Trellis 与 Codex 工具链配置

- `.trellis/config.yaml`：项目级 Trellis 设置，包括 session 自动提交、channel worker guard（`idle_timeout: 5m`, `max_live_workers: 6`）、Codex dispatch mode、sub-agent context injection 限制、prompt injection skip keyword，以及 monorepo packages 列表（mac-devpilot、desktop、it-tools、plugin-sdk）与 `default_package: @tooldock/desktop`。
- `.codex/config.toml`：项目级 Codex 默认值，将 `AGENTS.md` 设为 `project_doc_fallback_filenames`，并通过 `[agents] max_depth = 1` 显式固定子代理递归深度——注释解释这是为修复 #445 中原生 subagent 递归问题而做的强制保护，优先级高于用户级 `~/.codex/config.toml`。

## 约定与约束

1. **Web 配置必须经 `figue` 声明式定义**：所有运行时开关集中在 `apps/web/src/config.ts`，新增配置需添加 `format` + `default` + `env` 映射，否则构建期 `.validate()` 会报错。该约束由 `figue` 库强制执行。
2. **Tauri 配置走 JSON Schema**：`tauri.conf.json` 受 `$schema` 约束，无效字段会在构建时被 Tauri 拒绝。
3. **DevPilot 配置变更需要 revision 匹配**：`save` / `approve` 均接受 `expectedRevision`，并发修改时通过 `conflict` 错误中止，防止竞态条件。
4. **DevPilot 信任记录与配置分离**：服务执行审批单独存放在 `service-trust.json`，导出时不泄露 argv/environment 明文（`exportConfiguration` 用 `<redacted>` 占位）。
5. **DevPilot 目录安全性检查**：`ConfigRepository.init` 通过 `CatalogPrivateDirectory.validateIdentity()` 验证目录权限/链接/身份，不安全时立即失败（`unsafeStorage`），不继续读取。底层实现限定目录模式 0700、单用户，文件大小上限 1 MB（`maximumBytes`），写路径先 `openat(..., O_EXCL)` 临时文件再 `linkat`/`renameat` 原子发布，读路径对每次 `stat` 做设备+inode+mtime 一致性比对。
6. **Trellis channel worker guard 优先级**：源码注释写明 `CLI flag > env var (TRELLIS_CHANNEL_WORKER_IDLE_TIMEOUT / TRELLIS_CHANNEL_MAX_LIVE_WORKERS) > config.yaml > built-in default`。
7. **Codex 项目配置优先于用户配置**：`.codex/config.toml` 中的 `[agents] max_depth = 1` 明确注释 "Project config takes precedence over user-level `~/.codex/config.toml`"，作为强制深度上限。
8. **无跨宿主共享配置**：Web、Tauri、macOS DevPilot 之间不存在共享的配置加载库或配置中心，各宿主自管其生命周期配置。
9. **DevPilot 配置 schema 演进**：`Configuration.schemaVersion` 随文件变更递增；YAML 顶层结构含 `schemaVersion`、`settings`、`toolPaths`、`services` 四段，解码时使用 `StrictCodingKey` 拒绝未知键，保证向后兼容。
10. **剪贴板偏好使用版本化 JSON 负载**：`ClipboardPreferences.Payload.version` 用于判定数据可迁移性（`load` 只接受 `version == 1`），超出 64 KB 或反序列化失败即触发 `needsReset`，配合 `reset()` 清除旧数据。
