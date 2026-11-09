# 2FA 多账号工具交接

## 2026-08-07 实现状态

本任务已实现，不再是待开发任务种子。新会话应先读取仓库根目录 `HANDOFF.md`，不要重新从需求访谈或依赖选型开始。

已完成：

- 独立 `/2fa` 路由，原 `/otp-generator` 保持不变。
- 纯 Base32、`UID|密码|2FA|邮箱|邮箱密码|...`、`otpauth://totp/` 和 Google Authenticator migration URI 导入。
- 多账号搜索、实时验证码、倒计时、复制、编辑、单条删除和全部清空。
- 使用 `localStorage` 的版本化持久化，异常数据不自动覆盖。
- 经确认后导出明文 JSON，支持 JSON 恢复。
- 使用 `@nuintun/qrcode@5.0.3` 在浏览器内解码二维码；包含文件大小、源图尺寸、像素数和解码尺寸限制。
- 密码列与邮箱密码列只参与输入定位，不进入账号模型、持久化或导出。
- 英文与中文本地化、桌面与移动布局、Vitest 和 Playwright 用例。

关键实现路径：

- `apps/web/src/tools/2fa/two-factor-authenticator.vue`
- `apps/web/src/tools/2fa/2fa.parser.ts`
- `apps/web/src/tools/2fa/2fa.migration.ts`
- `apps/web/src/tools/2fa/2fa.qr.ts`
- `apps/web/src/tools/2fa/2fa.storage.ts`
- `apps/web/src/tools/2fa/two-factor-authenticator.e2e.spec.ts`

本轮确认的验证证据：`apps/web` typecheck 通过，jsdom 全量单测 53 个文件、237 项测试通过，生产构建通过。2FA Playwright 文件已存在，但退出前未重新运行，应作为下一次发布前检查。

以下“新会话任务种子”和早期未决项仅保留历史背景；若与本节冲突，以本节和根目录 `HANDOFF.md` 为准。

## 新会话任务种子

在 ToolDock 中实现独立的 `/2fa` 多账号 TOTP 管理工具。保留现有 `/otp-generator`，不要改造成同一个页面。新工具应支持批量账号文本、实时验证码表格、账号管理和二维码图片导入；所有密钥解析与 TOTP 计算必须在本地完成，不发送到远端服务。

建议在 attached-tmux 的 OMX CLI 会话中执行：

```text
$oh-my-codex:autopilot 根据 docs/handoffs/2026-08-05-2fa-multi-account.md 实现 2FA 多账号工具
```

启动 Autopilot 前必须运行：

```bash
omx ralplan preflight --json
```

若返回 `unsupported_documented_leader_proof`，不得进入 Ralplan、状态写入或角色委派。

## 已确认需求

- 新增独立 `/2fa` 页面，现有 `/otp-generator` 保持不变。
- 支持多个账号，每个账号对应一个 TOTP 密钥。
- 主要结果使用紧凑表格展示，至少包含账号标识、验证码、剩余时间和复制操作。
- 支持每行一个纯 Base32 密钥。
- 支持完整账号格式，每行一个账号：

```text
UID|密码|2FA|邮箱|邮箱密码|...
```

- 支持上传二维码图片并解析其中的 `otpauth://` 配置。
- 不使用 macOS Keychain，不引入主密码保险库、登录、云同步或远端后台。
- 用户希望实现保持简单，但关心浏览器存储被清理、Origin 变化或卸载导致的数据丢失。

## 参考站点结论

参考页面：<https://2fa.fun/index.html>

已检查其 `static/js/get-2fa-otp.js`。该站点的 OTP 业务逻辑在浏览器执行，不依赖后端验证码 API：

- 使用 `window.otplib.authenticator.generate(secret)` 生成验证码。
- 按换行拆分输入，再按 `|` 拆分字段。
- 优先尝试第 3 列作为 2FA 密钥；否则尝试第 1 列作为纯密钥。
- 标题优先取行内邮箱，否则取第 1 列。
- 按密钥去重，每秒刷新验证码和倒计时。

ToolDock 不应照搬其暴露完整密钥的界面或全局删除空格的解析方式。密码和邮箱密码只用于保留原始行上下文，不应默认显示。

## 现有实现入口

- `apps/web/src/tools/otp-code-generator-and-validator/otp.service.ts`
  - 已有 Base32、HOTP、TOTP、URI 构建和随机密钥逻辑，可优先复用。
- `apps/web/src/tools/otp-code-generator-and-validator/otp.service.test.ts`
  - 已有固定时间和 RFC 风格向量测试。
- `apps/web/src/tools/otp-code-generator-and-validator/otp-code-generator-and-validator.vue`
  - 当前单密钥工具，仅使用 Vue 内存状态，无网络调用。
- `apps/web/src/tools/index.ts`
  - 工具注册表；当前 OTP 工具位于 `Web` 分类。
- `apps/web/locales/en.yml`、`apps/web/locales/zh.yml`
  - 新工具标题与描述需要国际化。
- `apps/web/src/layouts/tool.layout.vue`
  - 工具内容支持最多 1400px，适合全宽表格。

当前开发服务由 Vite 提供静态资源与热更新：

```bash
pnpm --filter it-tools exec vite --port 5174 --strictPort --host 127.0.0.1
```

Tauri Rust 侧目前没有 2FA API；`local_server.rs` 只提供 loopback 静态文件，并明确拒绝 `/api`。

## 建议产品形态

页面分为两个连续工作区：

1. 批量导入区：多行文本框、二维码上传、解析/清空按钮、格式提示和逐行错误摘要。
2. 账号表格：搜索，账号/邮箱，掩码密钥，当前 OTP，30 秒倒计时，复制、编辑、删除。

解析结果应自动去重，但需要保留稳定行 ID，避免每秒刷新导致表格重排。验证码建议显示为 `123 456`，复制时使用 `123456`。移动端将每行折叠为紧凑列表，不允许横向内容互相遮挡。

## 持久化未决项

该项必须在 deep-interview 中最终确认：

- 浏览器和 Tauri WebView 都可使用 IndexedDB，无需后台，但清理站点数据、Origin 变化或卸载可能丢失。
- SQLite 更可控，但需要 Tauri 命令或插件，普通浏览器无法直接使用，会形成双存储适配层。
- 用户表示账号“可能都是临时的”，因此可优先考虑“默认本地保存 + 明确清空 + JSON 导入/导出”，或“默认临时、用户主动保存”。
- 未获得用户同意前，不要明文导出包含密码、邮箱密码和 TOTP 密钥的文件。

## 二维码实现约束

仓库已有二维码生成能力，但没有确认可复用的图片解码器。曾建议使用轻量 `jsQR`，尚未获得最终依赖批准。实现前检查现有锁文件；若必须新增依赖，在计划中记录包体积、许可证、维护状态，并只在内存中处理图片。

## 最低验收标准

- 纯密钥和完整 `|` 格式均能解析，多行输入可生成多条账号记录。
- 无效行有行号与原因，不阻塞其他有效账号。
- 重复密钥不会生成重复账号。
- 验证码与已知固定时间向量一致，并按周期自动刷新。
- 点击验证码或复制按钮只复制六位数字。
- 二维码图片可导入合法 `otpauth://totp/`；非二维码、错误协议和缺少 secret 均有错误状态。
- 密钥及完整凭据不发起网络请求，不写入日志，不出现在默认可见表格列。
- 桌面与移动视口可用；测试至少覆盖解析器、URI 解析、去重、存储选择和关键 UI 流程。
- 完成前运行目标 Vitest、`pnpm typecheck`、`pnpm lint`、`pnpm web:build`，并通过浏览器做真实交互检查。

## 当前工作区与上次阻塞

上次在 Codex App、非 tmux 会话中显式调用 `$oh-my-codex:autopilot`，预检结果为：

```json
{"ok":false,"reason":"unsupported_documented_leader_proof"}
```

因此没有创建 Autopilot 状态，也没有修改 2FA 功能代码。

交接时已有以下非 2FA 工作区变化，后续会话应保留并避免误删：

```text
 M apps/web/.eslintrc-auto-import.json
?? AGENTS.md
```

其中 `.eslintrc-auto-import.json` 是启动 Vite 后自动重排/补充的生成内容；`AGENTS.md` 是本会话前序任务创建的贡献指南。
