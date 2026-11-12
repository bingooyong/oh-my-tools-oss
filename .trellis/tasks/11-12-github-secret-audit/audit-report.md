# GitHub 敏感信息审计报告

审计对象：`bingooyong/oh-my-tools` 的 `main`、完整 Git 历史、`mac-devpilot-v0.1.0` Release、Release 附件和相关 GitHub Actions 元数据。

审计性质：只读审计。没有修改远端、撤回 Release、轮换凭据或重写 Git 历史。

时点说明：本报告记录 2026-11-12、Smart Break 开发之前的审计结果，随用户后续“提交所有代码”要求补交保存。它不代表对后续功能提交重新执行了完整历史或远端扫描。

## 结论

未发现可确认的真实凭据泄露。当前没有证据表明仓库或 Release 包含 GitHub token、云凭据、私钥、数据库连接串、用户配置、信任/所有权记录、业务日志或可直接使用的 JWT。

发现两类需要处理的非凭据内容：

1. 完整 Git 历史和当前树包含大量本机绝对路径，暴露本机用户名、工程目录和验证证据布局。这是隐私/环境元数据泄露，不是认证凭据。
2. Release DMG 的二进制中包含本机构建路径。这通常来自调试信息或编译产物路径，不能用于认证，但在公开发布前应清理。

基于当前证据，不需要执行凭据撤销或轮换，也不需要立即重写历史。若仓库或 Release 将来改为公开，建议先清理上述路径元数据并重新构建、重新校验和发布附件。

## 审计方法与证据

以下命令均以脱敏或计数方式记录结果，未把命中的秘密值写入本报告：

- `git ls-tree -r --name-only HEAD`：检查当前树中的环境文件、私钥、证书、凭据、运行态目录和日志文件名。
- `gitleaks git --log-opts='--all' --no-banner --redact --report-format json`：扫描 45 个提交，约 9.32 MB 内容；当前工作树另行执行 `gitleaks dir .`。
- `detect-secrets scan --all-files --force-use-all-plugins`：对当前工作树做规则扫描；高熵、锁文件和构建产物命中经人工复核后归为误报或合成测试值。
- 受限 token、私钥、带认证 URL、GitHub/AWS/Slack/Google token 模式扫描当前树和完整历史。
- `gh repo view --json nameWithOwner,isPrivate,url,defaultBranchRef`：确认仓库当前为私有，默认分支为 `main`。
- `gh release view mac-devpilot-v0.1.0 --json ...`：检查 Release 正文和 7 个附件；远端资产尺寸与本地验收产物及 SHA-256 摘要一致。
- `gh run view`：检查发布相关 Actions 的作业状态、步骤和失败原因；失败运行没有启动任何步骤，未发现敏感日志或异常注释。
- 对 DMG 做静态字符串/路径扫描；未启动服务能力，也未读取用户配置。

当前工作树的 `gitleaks dir .` 共返回 10 个命中，其中 6 个位于本机生成的未跟踪/忽略构建产物；剩余 4 个是上表中的已知合成 fixture。完整历史和当前 tracked tree 的结论均为这 4 个 fixture。

## 分类结果

### A. 真实凭据

结果：**未发现**。

当前 `main` 没有 `.env`、PEM/KEY/P12/PFX、`service-trust`、`ManagedServices`、回退包、原始配置或日志文件。受限模式扫描也没有发现 GitHub token、AWS access key、私钥、带凭据 URL 或 Slack/Google token。

`devpilot.example.yaml` 是一个需要修正的隐私元数据例外：当前 `main` 的 `docs/mac-devpilot/devpilot.example.yaml`，以及 Release 同名附件的第 30 行，仍包含本机用户目录下的 `deepseek-harness` 绝对路径。它不是凭据，也不能用于认证，但已进入 Git 历史和已发布附件，属于可识别的本机环境信息。

### B. Gitleaks 命中（合成 fixture / 误报）

完整历史有 4 个命中，均可由仓库中的公开测试样例解释：

| 规则 | 路径 | 提交 | 判断 |
| --- | --- | --- | --- |
| `generic-api-key` | `apps/web/src/tools/2fa/2fa.storage.test.ts` | `4b0f664c` | RFC TOTP 测试向量，合成值 |
| `generic-api-key` | `apps/web/src/tools/2fa/2fa.parser.test.ts`（2 处） | `4b0f664c` | RFC TOTP 测试向量，合成值 |
| `jwt` | `apps/web/src/tools/jwt-parser/jwt-parser.vue` | `c5ce41ea` | JWT 解析器公开示例，合成值 |

这些命中没有服务地址、真实账户标识或可验证的生产上下文。建议保留测试覆盖，并在 Gitleaks 配置中对精确文件/规则做窄范围说明；不要使用全局关闭扫描的方式消除命中。

### C. 本机路径元数据

Git archive 的 `main` 树包含约 5,719 次本机绝对路径出现，分布在 92 个 tracked 文件中。主要来源是历史验证证据：MacDevPilot、Ports、ServiceCatalog 的构建/调试记录，以及少量 Trellis/HANDOFF 文档。

这些内容可能暴露本机用户名、工程目录命名和本地验证布局，但不包含凭据。它们在私有仓库中仍属于应谨慎处理的环境元数据；若仓库、Release 或文档将公开，建议删除、替换为 `<workspace-root>` 或重新生成脱敏证据。

### D. Release DMG 内路径元数据

精确下载的 `MacDevPilot-0.1.0-macos-universal.dmg` 经 SHA-256 与 Release 清单匹配后只读挂载。App 主二进制包含约 370 个本机构建路径；Runner 未发现同类路径。对挂载内容执行原始字节扫描，没有发现私钥、GitHub/AWS token、JWT 或认证 URL。建议在下一次公开 Release 前检查 Release 构建的调试信息/路径映射并重新打包；当前结果不构成凭据泄露。

### E. GitHub Release 与 Actions

`mac-devpilot-v0.1.0` 为非草稿、非预发布 Release，包含 7 个允许的附件：DMG、安装说明、服务目录、AI 配置提示词、禁用示例 YAML、provenance 和 SHA-256 清单。Release 正文没有凭据模式，也没有用户配置、信任/所有权记录或业务日志内容。

仓库当前为私有，Actions Secrets 数量为 0；GitHub Secret Scanning 未启用（API 返回 `Secret scanning is disabled on this repository`），因此该平台功能不能作为“无泄露”证明。本报告结论来自本地完整历史、当前树、Release 附件和 Actions 元数据的独立扫描。

发布相关运行（`43165362827`、`43165363040`、`43165363067`，以及随后 main 推送触发的 `43169569132`、`43169569259`）均为失败状态；作业没有开始执行步骤，失败原因为 GitHub 账户付款/消费额度限制。没有发现由 Actions 输出的敏感日志。Release 已明确标注为本地构建，不把托管 CI 失败宣称为通过。

## 处置建议

1. **凭据**：当前无需撤销或轮换；若后续发现真实秘密，应立即暂停扩散、撤销/轮换、清理完整历史并重建 Release。
2. **公开前清理**：清理验证证据中的本机绝对路径，检查 DMG 的调试路径，再生成新附件并重新校验 SHA-256。
3. **持续扫描**：在 push/release 前运行 Gitleaks 或同等扫描；对上述精确合成 fixture 建立最小 allowlist，并保留人工复核。
4. **发布边界**：继续保持配置、trust、ownership、日志和回退目录不进入 Release allowlist；发布脚本应在上传前对附件做文件名、路径和敏感模式检查。

## 审计限制

- 本报告确认的是扫描时点的仓库、Release 和 Actions 可见内容；它不能证明所有未来生成的用户配置或外部服务日志都安全。
- 二进制静态扫描不能替代运行时行为审计；本次没有启动服务能力，也没有读取本机用户配置。
- GitHub Actions 因账户额度未执行步骤，因此只能验证工作流元数据和失败原因，不能把云端构建结果作为本次 Release 的证据。
