# 发布 Mac DevPilot

Mac DevPilot 使用独立标签 `mac-devpilot-vX.Y.Z`。仓库的 `v*` 标签属于 ToolDock（Vue/Tauri），不要用它们发布此原生 App。当前版本为 `mac-devpilot-v0.1.1`，构建号为 `2`，版本与构建号来自 `Apps/MacDevPilot/Info.plist`。

## 本地构建与核验

在仓库根目录执行，需 macOS、Xcode/Swift 6 和 Python 3，无需发布证书：

```sh
apps/mac-devpilot/scripts/verify.sh unit
apps/mac-devpilot/scripts/build-app.sh --configuration Release --local
python3 apps/mac-devpilot/scripts/package-release.py
cd apps/mac-devpilot/build/release
shasum -a 256 -c SHA256SUMS.txt
```

默认输出 `apps/mac-devpilot/build/release/` 必须不存在或为空。要保留已有产物，使用 `--output-dir` 指向另一个空目录；脚本不会删除或覆盖旧发布文件。`--app` 可指定已构建应用，版本/构建号必须与当前源代码一致。日常本地核验不传 `--tag`，provenance 会如实记录当前提交及工作树是否有修改。

正式标签核验使用 `--tag mac-devpilot-v0.1.1`：要求标签存在、指向当前提交、源代码工作树干净且版本匹配。打包脚本不负责构建，因此本地发布者必须从该提交重新运行上面的构建；GitHub 工作流在干净 Runner 上先构建再打包。

打包检查 App 和 Runner 的 arm64/x86_64 架构、ad-hoc 签名、helper 的拒绝未授权请求行为，并只读挂载 DMG，比对内容、签名和文件哈希。不会启动 App、服务、注册登录项或读取本机配置。临时目录只在成功推出其挂载后清理；推出失败时保留目录并报错，禁止强制删除挂载内容。

## GitHub Release 流程

1. 提交并验证 Mac DevPilot 改动，合并到 main、推送 main。
2. 在待发布的 main 提交创建尚不存在的标签 `mac-devpilot-vX.Y.Z`，推送该标签。
3. `Mac DevPilot Release` 工作流从准确标签检出，验证其属于 main、版本匹配和工作树干净，运行 Core 测试及 universal Release 构建。
4. 打包与 checksum 验证通过后，上传 Actions artifact；独立的最小写权限 job 创建草稿 Release，核对附件列表后发布。Release 不改变仓库的 Latest 标记，以免覆盖 ToolDock 的产品入口。
5. 下载 Release 的 `SHA256SUMS.txt` 和所需文件，在同目录运行 `shasum -a 256 -c SHA256SUMS.txt`。`release-provenance.json` 给出源提交、版本、架构、签名方式和 DMG SHA-256。

工作流还支持手动选择一个已存在的准确标签，便于未发布前重跑。不移动或覆盖已有标签，也不覆盖已存在 Release 的附件。若上传或发布前中断，可能留下草稿；检查失败日志和该草稿后再由发布者决定恢复方式，不通过重跑自动删除它。已经发布的版本有修复时使用新版本与新标签。

Release 附件为 universal DMG、`INSTALL.md`、`SERVICE-CATALOG.md`、`SMART-BREAK.md`、`MacDevPilot-Service-Configuration-AI-Prompt.md`、`devpilot.example.yaml`、`release-provenance.json`、`SHA256SUMS.txt`。DMG 内只有应用、Applications 快捷方式和五份说明/示例；私有配置、信任、ownership、Smart Break 偏好及历史、业务日志、回退包和本地验收输出不进入 Release 附件。Actions 验证记录单独保留，供诊断构建。该清单适用于此功能之后的新版本，不修改既有 Release。

## 签名与平台范围

当前流程使用 **ad-hoc 签名，未 Developer ID 签名或 Apple 公证**。首次打开方式见 [INSTALL.md](INSTALL.md)。不能把构建成功等同于 macOS Gatekeeper 放行、所有 Intel/macOS 14 实机兼容或 VoiceOver 验收；这些需要独立证据。发布流程不要求也不读取 Apple 签名凭据。

工作流遵循仓库原有可见性，不把私有仓库改为公开仓库。若 GitHub 托管 Runner 因账户配额等原因不可用，应如实记录失败；可在准确的干净标签提交本地执行相同构建/打包校验后由发布者上传，不冒称已通过托管 CI。

## 0.1.1 发布范围

- 服务卡片显示配置端口和网页入口，可显式使用 Google Chrome 打开健康检查地址对应的 HTTP(S) 根页面；额外 TCP 端口仅展示，不猜测其协议。
- 可选 Smart Break 智能休息默认关闭，保留独立配置与使用说明。
- 服务启动、确认停止及 HTTP 401/403 提示沿用当前生命周期和所有权核验，浏览器访问不改变健康状态或操作权限。
- 配置和显示偏好未变化时不重复发布目录状态，减少保留菜单视图的空闲刷新。

本节说明版本内容，不代表本次 GitHub 构建、安装或硬件验收已经通过；实际结果以发布任务和对应证据为准。

## 已发布 0.1.0

[Mac DevPilot 0.1.0](https://github.com/bingooyong/oh-my-tools/releases/tag/mac-devpilot-v0.1.0) 对应 `443fd12894fcea073e2ac4c8c0f536d2139f4448`。该次托管 Runner 被账户付款/消费额度限制拒绝启动，采用准确干净标签本地重建；Core 462/44 完整复测通过，7 份附件均经远端摘要及下载哈希核验。初次完整测试的一次旧 Dashboard 并发超时及后续通过记录均保留，未称已修复。具体结果见 [发布证据](evidence/GitHubRelease-0.1.0/verification.json)。
