# 发布 Mac DevPilot

Mac DevPilot 使用 `mac-devpilot-vX.Y.Z`，ToolDock（Vue/Tauri）使用 `vX.Y.Z`。以当前检出中 [Info.plist](../Apps/MacDevPilot/Info.plist) 的 `CFBundleShortVersionString` 和 `CFBundleVersion` 确定原生应用版本和构建号。

## 本地构建与核验

在仓库根目录执行。需要 macOS、支持 Swift 6 的 Xcode 和 Python 3。Core 测试依赖 tmux 和 Node.js，默认打包采用 ad-hoc 签名。

```sh
apps/mac-devpilot/scripts/verify.sh unit
apps/mac-devpilot/scripts/build-app.sh --configuration Release --local
python3 apps/mac-devpilot/scripts/package-release.py
cd apps/mac-devpilot/build/release
shasum -a 256 -c SHA256SUMS.txt
```

默认输出 `apps/mac-devpilot/build/release/` 必须不存在或为空。要保留已有产物，使用 `--output-dir` 指向另一个空目录。打包会在发现已有文件时停止。`--app` 可指定已构建应用，版本/构建号必须与当前源代码一致。日常本地核验不传 `--tag`，provenance 会如实记录当前提交及工作树是否有修改。

正式标签核验使用 `--tag mac-devpilot-vX.Y.Z`，将占位版本替换为实际版本。标签须存在、指向当前提交，检出须干净且版本与应用包一致。打包读取已有应用包，因此在准确的标签检出中重跑构建再打包。GitHub 工作流也按此顺序执行。

打包校验 App 和 Runner 的 arm64/x86_64 架构、所选签名配置以及 helper 对未授权请求的拒绝行为。脚本只读挂载 DMG，比对内容、签名及文件哈希。包检查与运行验收的覆盖范围见[验证指南](../Tests/README.md)。临时目录只在成功推出挂载后清理。推出失败时脚本会保留目录并报错，禁止强制删除挂载内容。

## GitHub Release 流程

1. 提交并验证 Mac DevPilot 改动，合并到 main、推送 main。
2. 在待发布的 main 提交创建尚不存在的标签 `mac-devpilot-vX.Y.Z`，推送该标签。
3. `Mac DevPilot Release` 工作流从准确标签检出，验证其属于 main、版本匹配和工作树干净，运行 Core 测试及 universal Release 构建。
4. 打包与 checksum 验证通过后，上传 Actions artifact；独立的最小写权限 job 创建草稿 Release，核对附件列表后发布。Release 不改变仓库的 Latest 标记，以免覆盖 ToolDock 的产品入口。
5. 下载完整附件集至同一目录，运行 `shasum -a 256 -c SHA256SUMS.txt`。只下载 DMG 时，根据安装说明核对单个文件。`release-provenance.json` 给出源提交、版本、架构、签名方式和 DMG SHA-256。

工作流还支持手动选择一个已存在的准确标签，便于未发布前重跑。不移动或覆盖已有标签，也不覆盖已存在 Release 的附件。若上传或发布前中断，可能留下草稿；检查失败日志和该草稿后再由发布者决定恢复方式，不通过重跑自动删除它。已经发布的版本有修复时使用新版本与新标签。

Release 附件为 universal DMG、`INSTALL.md`、`SERVICE-CATALOG.md`、`SMART-BREAK.md`、`MacDevPilot-Service-Configuration-AI-Prompt.md`、`devpilot.example.yaml`、`release-provenance.json`、`SHA256SUMS.txt`。DMG 内只有应用、Applications 快捷方式和五份说明/示例；私有配置、信任、ownership、Smart Break 偏好及历史、业务日志、回退包和本地验收输出不进入 Release 附件。Actions 验证记录单独保留，供诊断构建。该清单适用于此功能之后的新版本，不修改既有 Release。

## 签名与平台范围

默认本地配置与 GitHub Release 工作流使用 **ad-hoc 签名**。本地构建和打包都接受 `--signing-profile`。构建和打包使用同一个值。

| 值 | 用途 |
| --- | --- |
| `adhoc` | 默认本地包及当前 GitHub 发布，无需证书 |
| `self-signed` | 自有签名身份的本地开发与测试，使用 hardened runtime |
| `developer-id` | 使用已有 Developer ID Application 身份签名，使用 hardened runtime 和安全时间戳 |

后两种构建由 `DEVPILOT_SIGN_IDENTITY` 指定已有 codesign 身份。打包只校验所选签名类型，`release-provenance.json` 记录 `signingProfile` 和 `notarized: false`。签名、公证、Gatekeeper 放行及 Intel、macOS 14、VoiceOver 实测各自需要对应证据。首次打开见[安装说明](INSTALL.md)，实现约束见[发布合同](../../../.trellis/spec/mac-devpilot/native/release.md)。

工作流遵循仓库原有可见性，不把私有仓库改为公开仓库。若 GitHub 托管 Runner 因账户配额等原因不可用，应如实记录失败；可在准确的干净标签提交本地执行相同构建/打包校验后由发布者上传，不冒称已通过托管 CI。

## 安装验收记录

记录构建用的提交和工作树状态、DMG 哈希、应用版本与构建号，以及候选 App 可执行文件的 SHA-256。安装后检查应用包路径和摘要。启动后再核对进程加载的可执行文件路径，随后记录实测项目、设备、系统版本和结果。相同版本号的多次构建可能有不同的可执行文件摘要。以下命令读取默认安装副本的摘要。将其与 `release-provenance.json` 中 `executables["Contents/MacOS/MacDevPilot"].sha256` 核对。

```sh
shasum -a 256 /Applications/MacDevPilot.app/Contents/MacOS/MacDevPilot
```

本地验证输出与发布附件分别保留。历史结果集中在[阶段验收](ACCEPTANCE.md)和相应 Trellis 任务，构建、签名以及夹具通过的结论按各自的验证范围记录。

## 当前源码状态（未打新标签）

当前 [Info.plist](../Apps/MacDevPilot/Info.plist) 版本为 **`0.1.9`**（构建号 **`10`**），对应标签 `mac-devpilot-v0.1.9`（`a1c86e3`）。

`main` 分支在此标签之上已合入并推送 `c3ebdbe..a4cd416` 共 10 个提交，引入以下未发布变更（**尚未打 `mac-devpilot-v0.1.10` 标签，也无对应发布包**）：

- **剪贴板 AI 智能整理核心**：`ClipboardOrganizerEngine` 实现 L0 敏感信息分流与 L1 批量整理，并将推理结果中的敏感文本再次脱敏。
- **本机大模型运行时与隔离传输**：新增 `LocalLLMRuntime`、`LocalLLMModelStore`、`LoopbackLocalGatewayTransport` 与 `LocalInferenceGuard`，仅允许 `127.0.0.1`/`::1` 回环 HTTP 且禁用代理。
- **原生设置与 UX 改进**：新增本机大模型设置页（含 Homebrew 安装 `llama-server`、可复制命令、目录模型下载）、离线 `@bot` 路由与 Enter/分隔符优化、Ollama 空模型列表检测与错误映射，以及剪贴板智能整理界面。
- **原生 UI 设计系统**：新增 `.trellis/spec/mac-devpilot/native/ui-design-system.md`、`DevPilotAppearance.swift` 共享 Token 与 Settings 基础组件，并完成 `LocalLLMSettingsView`、`ClipboardSmartOrganizeView`、`WindowLayoutSettingsView`、`KeepAwakeViews` 对齐。

## 近期标签历史（基于仓库 Git 记录）

以下摘要严格整理自仓库标签与提交记录；本仓库 GitHub Releases 当前尚未附带 `mac-devpilot-v0.1.2` 至 `mac-devpilot-v0.1.9` 的已核验发布产物说明。

- **`mac-devpilot-v0.1.9`**（`a1c86e3`，2026-12-29）：新增窗口管理（Loop 布局选择器、`/win` 命令、Magnet 热键与 7 键 `1/2 → 1/4 → 3/4` 循环及最小尺寸边缘锚定修复）、防休眠（Keep Awake）、剪贴板自动清空、URL 净化、统一快捷键总览；将 `apps/web/package.json` 与发布工作流对齐至 `pnpm 12.30.1`，发布工作流使用 GitHub 托管 `macos-15` Runner，并同步双语 README 与徽章。
- **`mac-devpilot-v0.1.8`**（`de85b44`，2026-12-17）：`/find` 支持别名、常用目录与文件类型配置，稳定设置窗口激活；支持已批准的 Python/Shell 工作流节点与关键词快捷触发、本地审批记忆及批量审阅；修复遗留 Alfred Base64 动作导入；优化剪贴板筛选对比度与单栏存储摘要并同步 Qoder RepoWiki。
- **`mac-devpilot-v0.1.7`**（`4129e3f`，2026-12-15）：随包集成按需启动的本机 ToolDock 网页工具箱（`127.0.0.1:17653`）。
- **`mac-devpilot-v0.1.6`**（`16ed2c0`，2026-12-15）：规避布尔绑定触发的编译器崩溃。
- **`mac-devpilot-v0.1.5`**（`db3861c`，2026-12-15）：原生发布工作流选择 Xcode 26.3。
- **`mac-devpilot-v0.1.4`**（`f1d78fb`，2026-12-15）：修复 Swift 6.1 下的剪贴板图片主线程渲染、原生视图编译、进程夹具同步及 SwiftPM 测试可执行文件定位。
- **`mac-devpilot-v0.1.3`**（`ca7dc87`，2026-12-15）：恢复托管 Swift 6.1 发布构建。
- **`mac-devpilot-v0.1.2`**（`6e7e269`，2026-12-15）：发布原生 V2.1 界面，支持 Alfred 工作流导入与编辑、设置侧栏全行可点击，并分离剪贴板历史与命令工作台快捷键。

## 0.1.1 版本记录

- 服务卡片显示配置端口和网页入口，可显式使用 Google Chrome 打开健康检查地址对应的 HTTP(S) 根页面；额外 TCP 端口仅展示，不猜测其协议。
- 可选 Smart Break 智能休息默认关闭，保留独立配置与使用说明。
- 服务启动、确认停止及 HTTP 401/403 提示沿用当前生命周期和所有权核验，浏览器访问不改变健康状态或操作权限。
- 配置和显示偏好未变化时不重复发布目录状态，减少保留菜单视图的空闲刷新。

托管构建、本地打包、安装与草稿状态均有 2026 年 11 月 28 日的历史记录。 [0.1.1 发布证据](evidence/GitHubRelease-0.1.1/verification.json)

## 已发布 0.1.0

[Mac DevPilot 0.1.0](https://github.com/bingooyong/oh-my-tools/releases/tag/mac-devpilot-v0.1.0) 对应 `443fd12894fcea073e2ac4c8c0f536d2139f4448`。该次托管 Runner 被账户付款/消费额度限制拒绝启动，采用准确干净标签本地重建；Core 462/44 完整复测通过，7 份附件均经远端摘要及下载哈希核验。初次完整测试的一次旧 Dashboard 并发超时及后续通过记录均保留，未称已修复。具体结果见 [发布证据](evidence/GitHubRelease-0.1.0/verification.json)。
