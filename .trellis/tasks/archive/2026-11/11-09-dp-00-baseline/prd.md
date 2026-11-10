# DP-00 本机只读基线审计

## 目标

建立可复现的 macOS、Xcode、CLI 和 dsh 配置事实，区分已确认与待核验项。

## 来源与范围

- 权威需求：`docs/mac-devpilot/Mac-DevPilot-PRD-SDD-V1.0.md`，对应需求：全部需求的环境前提。
- 前置依赖：无。依赖验收完成后方可实施；父子链接不是执行排序。
- 贡献门禁证据：G-09, G-12。
- 既有核心用例：以本任务 Given/When/Then 验收。
- 本轮状态：只读基线已验证；详见 docs/mac-devpilot/planning/baseline.md。产品实现与产品测试尚未执行。

## 可观察验收标准

- [x] **Given** 工具或目录不存在；**When** 执行对应只读探测；**Then** 记录 NOT_FOUND/非零退出码及影响，不自动安装或启动。
- [x] **Given** dsh 示例参数未经核验；**When** 追踪 package.json 和入口参数解析；**Then** 逐一核对 --skip-build、--、--patch 与端口来源；不能证明的保留 Pending。
- [x] **Given** 用户已有服务运行；**When** 完成基线采集；**Then** 没有启动、停止、信号、真实 3080 监听创建或用户配置写入。

## 边界

只交付本任务产物；遵循 `docs/mac-devpilot/planning/SECURITY.md`。
不自动安装工具、启动/停止用户服务、占用真实 3080、改动 deepseek-harness 或发布远端产物。
技术未知项可以作为本任务前置验证，不能把未知事实标为已验证。
