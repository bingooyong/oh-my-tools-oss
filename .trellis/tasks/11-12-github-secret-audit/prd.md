# GitHub 敏感信息审计

## 目标

只读审计当前 `main`、完整 Git 历史、GitHub Release 附件与 Actions 发布元数据，确认是否有真实凭据、私有配置、业务日志、用户配置、ownership/trust 数据或其他不应上传的信息。

## 范围

- Git tracked tree 和历史提交中的凭据模式、私钥、token/JWT、数据库/云连接串、带凭据 URL、`.env`、配置/日志/回退目录。
- `mac-devpilot-v0.1.0` Release 七个附件、发布说明、provenance/checksum 和 Actions 工作流内容。
- 只读 GitHub API 与本地 Git 命令；不修改远端、不撤回 Release、不轮换凭据。

## 验收

- 扫描输出不回显秘密值；每个命中分类、路径、提交和是否为合成 fixture。
- 明确区分真实敏感信息、合成测试值、诊断元数据和误报。
- 如发现真实秘密，立即停止扩散，给出撤销/轮换、历史清理和 Release 重建建议；本轮不擅自修改历史。
- 产出可提交的审计证据和 Trellis 归档记录。
