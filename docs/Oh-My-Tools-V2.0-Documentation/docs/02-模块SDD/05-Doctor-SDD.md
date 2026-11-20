# Developer Environment Doctor --- 详细 SDD

## 1. 组件

-   `DiagnosticCheckRegistry`
-   `DiagnosticRunCoordinator`
-   `EvidenceCollector`
-   `FindingClassifier`
-   `RemediationAdvisor`
-   `DiagnosticReportExporter`

## 2. Check Contract

``` swift
protocol DiagnosticCheck {
    var id: String { get }
    var category: DiagnosticCategory { get }
    var requiredCapabilities: Set<SystemCapability> { get }
    func run(context: DiagnosticContext) async -> DiagnosticCheckResult
}
```

每项检查必须声明是否只读、超时、权限要求、证据脱敏策略和适用平台。

## 3. 执行模型

-   用户选择 Basic / Full / Project Profile。
-   按依赖关系安排检查。
-   无依赖检查可并发，但限制并发数。
-   每项独立超时和取消。
-   一项失败不阻断其他无关检查。
-   结果保留原始退出码和脱敏后的有限输出。

## 4. Finding 模型

`id, checkID, severity, title, summary, evidence[], remediationHint, isActionable, observedAt`

Remediation 首期只生成建议文本和命令预览，不自动执行。

## 5. 检查实现示例

-   `git --version`
-   `node --version`
-   `pnpm --version`
-   `docker version`
-   `colima status`
-   `lsof` 端口检查（与现有 Ports Adapter 共用）
-   `df` 磁盘使用
-   `uname -m` 架构

命令必须由 ExecutableLocator 定位，参数数组调用。对工具不存在返回
skipped。

## 6. 报告导出

Markdown 报告包含
OS/架构、时间、检查清单、Finding、证据摘要、建议和工具版本。用户目录可归一为
`$HOME`；Token/密码/环境变量值/私钥脱敏。

## 7. 验收

-   Basic 检查时间有上限。
-   单个检查可取消。
-   未安装工具不视为失败。
-   证据不包含 Secret。
-   报告可复现检查命令。
-   修复建议不被自动执行。
