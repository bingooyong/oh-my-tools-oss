# Developer Environment Doctor --- PRD + SDD

## 1. 目标

对本机开发环境做可重复、证据化、只读优先的检查，生成诊断报告和修复建议。

## 2. 检查域

-   macOS 版本、CPU 架构、磁盘空间。
-   Xcode Command Line Tools。
-   Git、Homebrew。
-   Node.js、npm、pnpm、Go、Python。
-   Codex、Claude Code、Gemini CLI、dsh。
-   Colima、Docker。
-   PATH 优先级、重复版本、架构不匹配。
-   端口冲突。
-   项目依赖和配置。
-   DNS/TLS 基础连通性（仅用户指定目标）。

## 3. 诊断模型

DiagnosticCheck：id/title/category、severity（info/warning/error/critical）、status（pass/fail/skipped/unknown）、evidence、remediation、isReadOnly、permissionRequirement。

Finding 必须有证据：命令、版本、退出码、截断输出、时间戳。

## 4. 修复策略

第一版只提供建议和可复制命令。后续 Safe Remediation
每项必须说明影响、预览命令、备份/回滚、用户确认和执行后复检。

禁止自动升级系统组件、删除缓存、修改 PATH 或改写 shell profile。

## 5. 报告

支持 Markdown 导出。默认脱敏：用户目录可显示
`$HOME`；Token/密码/Cookie/私钥内容删除；环境变量只输出名称；内网地址可选择保留或脱敏。

## 6. 验收

-   检查项可独立运行。
-   缺少工具显示 Skipped/Not Installed。
-   失败项包含证据。
-   不执行未授权修复。
-   报告无 Secret。
-   检查可取消。
-   同一检查不会并发重复执行。
