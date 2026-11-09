# ToolDock Handoff

## 2026-08-13 - tooldock-web 服务注册与 bingoo 服务管理

### Current Result

- 本仓库 dev server 已注册为本机常驻服务 `tooldock-web`，用 `bingoo services` 管理：
  - 端口 **51174**（避开其他项目常用的 5174/8000），地址 `http://localhost:51174/`
  - 启动命令：`apps/web` 下直接跑 `./node_modules/.bin/vite --port 51174 --strictPort --host localhost`
  - **不要**用 `pnpm --filter it-tools exec vite ...` 方式做常驻服务：pnpm 在无 TTY 下会触发 deps 检查并失败（`ERR_PNPM_ABORTED_REMOVE_MODULES_DIR_NO_TTY` / `approve-builds`），必须直接调用 vite 二进制
  - 健康检查 URL 用 `http://localhost:51174/`（`--host localhost` 绑定 IPv6，`127.0.0.1` 探不通）
- bingoo 是本机通用服务管理器（类 brew services），命令：`bingoo services start|stop|restart|list|info <name>`，`add <name> --cmd ... --workdir ... [--url ...]` 注册。配置在 `~/.config/bingoo/services/*.conf`，skill 文档在 `~/.config/opencode/skills/bingoo-services/SKILL.md`
- 本机性能排查（2026-08-13）：卡顿根因是 AI_API_Atlas 的 `.claude/hooks/check-java-compile.sh` hook 每次编辑 Java 文件同步触发 `mvn compile`，并发堆积 81 个残留进程（约 3.2GB）挤爆 swap。已全部清理，内存空闲恢复 61%，负载 73→3.9

### Resume

```bash
# 启动/停止/查看 dev server
bingoo services start tooldock-web
bingoo services stop tooldock-web
bingoo services list

# 常规开发验证
pnpm --dir apps/web typecheck
pnpm --dir apps/web exec vitest run --environment jsdom
```

Open:

- `http://localhost:51174/`

### Important Paths

- 服务配置：`~/.config/bingoo/services/tooldock-web.conf`
- 服务日志：`apps/web/_runtime/tooldock-web.log`
- bingoo 脚本：`~/.local/bin/bingoo`（bash，无第三方依赖）
- bingoo 文档：`~/.config/bingoo/README.md`

### Constraints And Remaining Checks

- 本次无代码改动（无 `apps/web` 源码修改），仅注册了本机服务；worktree 保持原样（含 2FA/converter 未提交改动）。
- ai-service(8083) 与 bms(28080) 两个 Spring Boot 服务在性能排查后已不在运行，需要时用 bingoo 重新注册拉起（本次未注册，属待办）。
- `check-java-compile.sh` hook 的并发堆积风险仍在，建议后续加锁/超时或改为异步，否则长期使用会再次卡机。

---

## 2026-08-07 - 2FA multi-account and account converter

### Current Result

- `/2fa` is implemented as a separate multi-account TOTP tool. `/otp-generator` remains unchanged.
- `/cpa-sub2api-converter` now accepts CPA auth JSON, prose followed by consecutive JSON objects, individual sub2api account objects, and full `accounts` bundles emitted by GPTSession2CPAandSub2API-style tools.
- Vue/TypeScript errors across `apps/web` were reduced to zero.
- No OMX execution mode is active at handoff time.

### Resume

```bash
pnpm --filter it-tools exec vite --port 5174 --strictPort --host 127.0.0.1
pnpm --dir apps/web typecheck
pnpm --dir apps/web exec vitest run --environment jsdom
```

Open:

- `http://127.0.0.1:5174/2fa`
- `http://127.0.0.1:5174/cpa-sub2api-converter`

### Important Paths

- `apps/web/src/tools/2fa/`: 2FA UI, parsers, storage, QR decoder, tests, and Playwright coverage.
- `apps/web/src/tools/cpa-sub2api-converter/`: browser-local account conversion and regression tests.
- `docs/handoffs/2026-08-05-2fa-multi-account.md`: task-specific history and completed implementation status.
- `docs/ai-knowledge/`: stable project memory, rules, troubleshooting, and reusable patterns.

### Validation Evidence

- `pnpm --dir apps/web typecheck`: passed with zero errors.
- `pnpm --dir apps/web exec vitest run --environment jsdom`: 53 files and 237 tests passed.
- Targeted ESLint for changed converter and type-fix files: passed.
- `pnpm --dir apps/web exec vite build`: passed; only existing third-party and chunk-size warnings remained.
- `git diff --check`: passed.
- Local converter route returned HTTP 200 on port 5174.

### Constraints And Remaining Checks

- The worktree is intentionally dirty and not committed. Preserve all current edits and review them as one feature set before committing.
- Real OAuth credentials were pasted into the conversation. They were not written to repository files or tests; the operator must rotate or revoke them outside this repository.
- Full repository lint was previously not green because of existing errors in command palette, dashboard, workflows, plugin, and converter-core-adjacent files. Touched-file lint is green; do not claim full lint is green without rerunning it.
- The 2FA Playwright spec exists but was not freshly rerun during final handoff. Run it before release.
- `localStorage` persistence is origin-scoped and plaintext. Clearing site data, changing origin, or uninstalling can remove accounts; exports also contain plaintext TOTP seeds after explicit confirmation.
- Build warnings about browser-externalized Node modules, third-party `eval`, large chunks, and two PWA files excluded from precache are pre-existing and non-blocking for this task.

### Next Safe Check

```bash
pnpm --dir apps/web exec playwright test src/tools/2fa/two-factor-authenticator.e2e.spec.ts
```

Then review `git diff`, rerun `git diff --check`, and create scoped Conventional Commits without reverting unrelated worktree changes.
