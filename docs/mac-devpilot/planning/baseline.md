# DP-00 本机只读基线

审计日期：2026-11-09。任务结论：**PASS（只读基线已建立）**。不代表产品门禁或真实业务启动通过。
用户指令 `review and start` 已授权进入本地实施；真实服务启停未获本轮单独授权，也未执行。

## 环境与命令证据

[命令证据](evidence/DP-00/commands.json) 保存 14 条实际 argv、cwd、UTC 时间、退出码和脱敏输出。所有命令退出码为 0。

| 项目 | 实测结果 |
| --- | --- |
| OS / 架构 | macOS 26.6.2 (25G83)，arm64 |
| Xcode | 27.2 (27B52)，/Applications/Xcode.app/Contents/Developer |
| Swift | 6.4.2，arm64-apple-macosx26.0；项目仍使用 Swift 6 语言模式/macOS 14 部署目标 |
| Colima | 0.10.1；default Running，aarch64，6 CPU，12 GiB RAM，docker |
| tmux | 3.6a；1 个现有 session，包含 dshweb |
| pnpm / Node | 12.15.0 / v26.8.1；均可发现 |
| 3080 | 已有 node PID 2119、UID 501、127.0.0.1:3080 TCP LISTEN |
| 监听可见性 | lsof 本次见 38 个进程记录/68 个监听记录；不保证完整；其他监听详情未落盘 |

Colima `list --json` 本机返回单行对象（应考虑多 profile 的逐行对象），不能假设总是 JSON 数组。`colima status` 的信息主要写 stderr，不能把空 stdout 误判为停止。
现有 dshweb 与 3080 均无 DevPilot 所有权记录，必须当外部状态；不能以名字/端口认领，也未调用 HTTP 去证明其属于某个启动任务。

## dsh 源码审查

见 [源码审查证据](evidence/DP-00/dsh-source-review.json)，只读范围为用户指定工作区的 AGENTS、package/script/启动链；不读取 env、凭据或业务日志。

- package.json 声明 Node >=24.9.0、pnpm@11.28.5，dev:web 为 `tsx scripts/dev-web.ts --poll`。
- scripts/dev-web.ts:22/105/366/420：消费 --skip-build/--poll/--no-serve，丢弃单独 --，其余参数作为 argv 转发给 dsh web；--skip-build 跳过构建。
- apps/cli/src/args.ts:111：支持可重复 --patch 路径。因此源示例 `run dev:web --skip-build -- --patch <absolute-path>` 在参数语义上成立，尚未做运行验证。
- packages/bundle/web-app/src/startup.ts:64：默认 loopback、3080；未找到专用 /health 或 /healthz。`/` 的实际响应与认证行为待受控验证，不能用 TCP 可连代替健康。
- tmp/fix-connection.patch.yml 存在（441 bytes，0644）。为避免读取秘密值，没有读取其内容；补丁具体语义保留 Pending。
- tmp/start-dsh-web.sh:24/28 存在 Shell 包装及按 3080 listener 杀进程逻辑，DevPilot **不得复用此脚本**。
- 当前宿主 pnpm 与项目声明的版本不同。DP-03 工具发现必须报告实际执行路径/版本，DP-05 前置校验不能假设二者相同；没有自动切换包管理器或安装依赖。

## Shell 展开验证

实际执行的是只打印参数的 zsh 实验，不运行 tmux 或业务命令。结果中补丁路径展开为调用方 oh-my-tools 的 PWD，即使字符串中包含稍后的 `cd /tmp`。证明外层双引号内的字面单引号不能阻止提前展开 PWD。
新实现必须从 validated workingDirectory 显式生成绝对路径；此审计实验不允许成为产品 Shell 执行器。

## 未知项与后续阻断边界

| 未知项 | 负责任务 | 对当前推进的影响 |
| --- | --- | --- |
| 补丁安全语义、运行时健康端点/认证 | DP-05/DP-09 | 不阻塞原生工程；真实启动仍不能跳过预检 |
| dsh cwd 下 pnpm 的最终解析与版本 | DP-03/DP-05 | 先做工具/环境诊断，不能靠修改 dsh 依赖绕过 |
| tmux 多 argv 是否直启 Runner | DP-05 | 使用隔离 socket/测试 helper 实验 |
| Intel/macOS 14 实机运行 | DP-09 | 本机只能验证 arm64 运行及 x86_64 编译，不能冒称 Intel 实测 |
| 签名/公证材料 | DP-10 条件项 | 不阻塞本地构建；未探测秘密材料 |

## 边界核验与准入

没有运行 dsh/dev:web、启动/停止 Colima、发送进程信号、关闭 tmux、占用 3080、读取密钥或修改目标仓库。快照仅表示审计时刻，用户外部服务可能继续自行变化。
独立计划审查结论 OKAY，见 [审查记录](evidence/DP-00/plan-review.json)。DP-00 的三个 Given/When/Then 均有对应证据或显式 Pending；可进入 DP-01。G-09/G-12 只贡献本阶段证据，产品全量门禁仍待后续实现。
