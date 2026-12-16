## 1. 总体方案

仓库是跨语言的 Monorepo，错误处理按宿主语言分层实现，没有跨语言统一的错误类型或中间件：

- **Web 前端（Vue 3 / TypeScript）**：以轻量工具函数 + 领域 `Error` 子类为主，配合 `useValidation` 将校验失败转换为 UI 状态。
- **桌面壳（Tauri / Rust）**：使用标准库的 `Result<T, E>` 与自定义错误枚举；测试代码中使用 `unwrap()` 表达“此处不可能失败”的断言语义，并在 `match` 分支中用 `panic!` 表达不可达逻辑。
- **插件 SDK（packages/plugin-sdk）**：在浏览器 Worker 和 Node.js 环境中直接抛出 `new Error(...)`，通过消息协议向宿主传递，SDK 不封装统一错误类，只负责序列化、生命周期与协议级错误字段。
- **macOS 菜单栏应用（Swift）**：未观察到统一错误类型定义文件，属于原生平台异常路径，不在本分析重点范围内。

## 2. Web 前端错误模式

### 2.1 通用工具

`apps/web/src/utils/error.ts` 暴露 `getErrorMessageIfThrows(cb)`：用 `try/catch` 包裹回调，借助 lodash (`_.isString` / `_.isError` / `_.isObject`) 把字符串、`Error`、含 `message` 字段的对象统一提取为字符串；无法识别时返回兜底文案 `'An error as occurred.'`。该函数是唯一集中做「错误 → 字符串」转换的地方。

`apps/web/src/composable/validation.ts` 提供 `isFalsyOrHasThrown`、`getErrorMessageOrThrown` 以及 `useValidation`：校验规则可抛错，框架捕获后把 `e.toString()` 写入 `state.message` 并把 `status` 设为 `'error'`，最终注入组件属性 `{ feedback, validationStatus }`，这是表单/输入校验层的统一错误呈现约定。相关断言见 `validation.test.ts`。

### 2.2 领域错误类型：TwoFactorError

`apps/web/src/tools/2fa/2fa.errors.ts` 是仓库中最完整的领域错误示例，该模式被复用到其他工具模块（如 `color-converter/models.ts`、`url-encoder/url-encoder.models.ts`），形成“枚举错误码 + 领域 Error 类 + 消费者根据 code 选择展示文案”的统一风格。具体做法：

- 使用 `as const` 对象 `ERROR_MESSAGES` 集中声明所有业务错误码及其人类可读消息。
- 导出 `TwoFactorErrorCode = keyof typeof ERROR_MESSAGES`，保证 code 与 message 一一对应且受 TS 类型检查约束。
- 定义 `class TwoFactorError extends Error`，构造函数接收 code，调用父类构造并设置 `this.name = 'TwoFactorError'`。
- 工厂函数 `twoFactorError(code)` 与识别函数 `getTwoFactorErrorCode(error: unknown): TwoFactorErrorCode | null`（基于 `instanceof TwoFactorError`）配套使用。
- 消费方通过 `getTwoFactorErrorCode` 取 code 再查 i18n key `tools.2fa.errors.${code}`，从而把结构化错误翻译为本地化用户文案。

引用方包括 `two-factor-authenticator.vue`、`2fa.parser.ts`、`2fa.storage.ts`、`2fa.image.ts`、`2fa.qr.ts` 等全部 2fa 模块，覆盖范围稳定。

### 2.3 普通 Promise 错误

`apps/web/src/composable/downloadBase64.ts`（以及其 `downloadBase64.test.ts`）在 catch 分支中直接 reject 一个带 `message` 字段的对象；其余工具组件普遍使用 `.catch(e => ...)` 把错误信息交给 UI 提示组件。未见全局 `window.onerror` / `unhandledrejection` 处理器，顶层未捕获异常走浏览器默认行为。

## 3. Tauri 桌面壳（Rust）错误模式

- `apps/desktop/src-tauri/src/local_server.rs` 自定义 `ServerError` 枚举（`NonLoopback` / `PathTraversal` / `NotFound` / `Io(String)`），`assert_loopback`、`resolve_static_path`、`LocalStaticServer::start` 等全部函数签名统一为 `-> Result<(), ServerError>`，I/O 错误通过 `map_err(|e| ServerError::Io(e.to_string()))` 归一化。
- `apps/desktop/src-tauri/src/plugin_install.rs` 定义 `InstallError` 枚举（`TooLarge` / `PathTraversal` / `AbsolutePath` / `SymlinkDenied` / `InvalidManifest(&'static str)` / `MissingManifest`），`validate_entry_path`、`validate_package_size`、`validate_manifest_json` 均返回 `Result<T, InstallError>`；其中 `MAX_PACKAGE_BYTES` 与 `MAX_ENTRY_BYTES` 常量用于包大小校验。
- 单元测试中使用 `unwrap()` 把预期不会失败的调用转为 panic（例如 `validate_manifest_json(raw).unwrap()`），并通过显式 `assert_eq!(..., Err(InstallError::PathTraversal))` 断言非法路径场景。
- `apps/desktop/src-tauri/src/updater.rs` 在 `match` 分支中使用 `panic!("expected Failed, got {other:?}")` 表达不可达分支。

Rust 侧遵循“可恢复错误用 `Result`，不可恢复/逻辑 bug 用 `panic!`”的标准惯例，但错误类型仅局限在各文件内，未看到跨模块共享的错误枚举。

## 4. 插件 SDK（packages/plugin-sdk）

`worker-runtime.ts` 的 `PluginWorkerRuntime::handle` 是所有请求的统一入口：对无效请求、`pluginId` 不匹配、不支持的消息类型、权限缺失、未知 handler 均通过 `createErrorResponse(req, code, msg)` 返回协议级错误（code 取值包括 `invalid_request`、`plugin_mismatch`、`unsupported`、`permission_denied`、`unknown_method`）。超时/取消场景中，handler 抛出 `new Error('timeout_or_cancel')`，由外层 `catch (e)` 判断 `e.message.includes('timeout') || e.message.includes('abort')` 得到 `code='timeout'`，否则记为 `code='runtime_error'`。由于跨 Worker 边界不使用 JS 异常传播，错误信息通过消息协议中的结果字段承载，并由 `worker-protocol.ts` 定义契约。

## 5. 约定与约束

观察到的约定（描述性）：

1. Web 端领域错误优先采用“常量错误码 + `extends Error` 子类 + 工厂函数 + `instanceof` 识别器”的四件套模式（以 `2fa.errors.ts` 为参考模板），错误码与消息集中在 `as const` 映射中以保证一致性。
2. 前端校验逻辑通过 `useValidation` 统一收敛：规则可以抛错，框架捕获后把错误转成 `status='error'` 与 `feedback` 字符串，组件无需自行 try/catch。
3. 通用错误到字符串的转换集中在 `utils/error.ts` 的 `getErrorMessageIfThrows`，避免各处重复写 `err instanceof Error ? err.message : ...`。
4. Tauri 侧函数返回值统一为 `Result<T, CustomError>`，测试中可用 `unwrap()` 表达“此处不可能失败”的断言语义。
5. 插件 SDK 在跨进程边界不使用 JS 异常传播，而是依赖消息协议中的结果字段承载错误信息；运行时把超时/取消与一般 `runtime_error` 区分对待。

未发现的全局机制：

- 没有全局错误中间件、路由级错误处理器、或未捕获异常上报中心（如 Sentry 集成）。
- 没有跨语言统一的错误码表或错误响应 schema。
- Swift/macOS 端未观察到统一的错误类型定义文件。

## 6. 关键文件

- `apps/web/src/utils/error.ts` — 通用 try/catch → 字符串工具
- `apps/web/src/composable/validation.ts` — Vue 校验层错误收集与 UI 状态同步
- `apps/web/src/tools/2fa/2fa.errors.ts` — 领域错误码枚举 + `TwoFactorError` 类（参考模板）
- `apps/web/src/composable/downloadBase64.ts` — Promise 链式错误示例
- `apps/desktop/src-tauri/src/local_server.rs` — `ServerError` 与 `Result` 用法
- `apps/desktop/src-tauri/src/plugin_install.rs` — `InstallError` 与 manifest 校验
- `apps/desktop/src-tauri/src/updater.rs` — `panic!` 用例
- `packages/plugin-sdk/src/worker-runtime.ts` — Worker 运行时中的 `Error`、`catch` 与协议级错误码
- `packages/plugin-sdk/src/worker-protocol.ts` — 跨进程错误消息契约