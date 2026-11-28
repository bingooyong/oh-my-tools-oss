# Mac DevPilot 0.1.1 提交安装与 GitHub 发布

## Goal

执行用户明确要求：提交全部现有改动，替换当前安装 DevPilot，在 GitHub 构建并发布独立 Release。用户明确同意创建发布任务并执行。

## Requirements

- 提交全部现有代码及用户资料，包括原先保留的 CRM/.workbuddy/Qoder 文档；不提交私有凭据、缓存、构建目录或安装回退快照。
- 新版本使用尚未存在的 `mac-devpilot-v0.1.1`，App版本0.1.1/build2；不覆盖旧tag/附件，不改变ToolDock Latest或仓库可见性。
- 合并发布提交到main并推送，准确标签触发 GitHub Mac DevPilot Release workflow；记录实际CI状态并验证发布附件摘要。
- 如果托管构建被明确的账户配额/付款限制阻止，按既有release规范使用准确干净tag本地完整测试/构建/打包作为fallback，发布说明明确来源与CI缺口。网络/认证问题先尝试现有授权连接恢复，不修改账单或新建runner。
- 安装前私有备份旧App、偏好和配置；正常退出旧App，替换后启动0.1.1并核对签名/文件清单/版本和进程。保留服务配置、信任、偏好与运行服务，不进行额外服务启停。

## Acceptance Criteria

- 用户待提交文件全部有可追溯本地提交，main/新tag已推送并对应发布source commit。
- 全量Core、universal Release、bundle/helper/签名、只读DMG挂载及checksum通过。
- GitHub Release非草稿且附件清单/远端摘要和下载哈希一致，CI PASS或明确记录实际失败及fallback。
- /Applications/MacDevPilot.app为已验证0.1.1，旧App正常退出，新App正常运行；私有回退存在，偏好/配置无意外变化。

## Out of Scope

不新增产品功能，不修改用户服务定义或自启选择，不操作账单/可见性/自托管runner，不重写已有发布历史，不修改外部服务进程。
