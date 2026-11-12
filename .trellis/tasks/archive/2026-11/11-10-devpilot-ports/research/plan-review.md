# Ports 独立规划复核

2026-11-10，Codex原生critic子代理 `ports_plan_review` 复核，主会话记录其只读审查结果。最终结论：**OKAY，当前无必须修复的规划缺口**。此结论仅针对计划，不是实施批准或产品测试PASS。

## 已修复问题

1. macOS大小写不敏感导致design.md与DESIGN.md是同一文件；现恢复技术design.md并独立为ui-design.md，所有计划链接已修正，inode不同。
2. 原计划同时允许修改旧PortListener和新增wrapper；现冻结旧public Codable不变，新增PortSocketObservation/ListenerScanResult/PortScanSnapshot及显式legacy adapter，消费者和信息损失写明。
3. 偏好只写了namespace，恢复步骤不明确；现冻结单键Data JSON envelope、strict schema、invalid-load零写入、内嵌binary-plist-base64原值备份、64KiB上限和显式恢复顺序。
4. PORT-10曾允许必需未验证项说明后交付；现所有G01–G08/G09a/G10–G16必须PASS，G16不能BLOCKED交付。G09b仅能力未建立且功能禁用时N/A-unsupported。
5. 原DP-06旧KILL验收句仅要求新确认/指纹；已直接改为同时需要证明的公开平台身份绑定能力。
6. 审计可能引入最后复核后的await；现完整append后再次fresh核验，最终native stamp和同步正PID signal之间无await。服务路由Stop也有外层socket/association proof和typed审计，意图失败零service action；写入仅指完整write，无断电durability承诺。

## 代表性路径模拟

- PORT-02：rich snapshot与旧DTO兼容，显式adapter丢失信息但不授权危险动作。
- PORT-08：单键envelope保留坏数据，未知版本不回写，恢复包含原值且有明确上限。
- PORT-06：proof单次消费、write后fresh检查、精确一次信号；服务Stop外层+内层proof及单审计owner。
- PORT-10：必需门禁全部通过才交付，force条件项不能掩盖普通强制保护或原生交互缺项。

## 校验结果

- 10个任务目录（父+8个新子任务+复用DP-06）Trellis context验证通过，路径存在。
- 11阶段DAG无环，任务全部planning；12项来源故事与16项门禁映射完整。
- 4个既有dirty文件内容SHA-256与规划前完全一致。
- POSIX check-to-signal、UserDefaults非CAS、journal非fsync，以及G16原生证据要求均明确，未冒称已解决或已测试。

审查中未运行产品编译/测试、真实扫描/信号或task start；未修改产品代码。实现只能在最终规划摘要获用户后续批准后启动。最终结构证据见../plan-validation.json。
