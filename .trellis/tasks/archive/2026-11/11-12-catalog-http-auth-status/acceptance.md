# HTTP 认证状态修复验收

2026-11-12，本次修复达到本地交付标准。提交及 main 合并结果记录在 Trellis 会话日志；不会以本次修复关闭 Smart Break 的硬件验收任务。

## 根因与行为

- 本机 `http://127.0.0.1:3080/` 的无凭据 HEAD 和 GET 均返回401，curl退出0。页面可在已登录浏览器中使用，不代表匿名健康检查会返回200。未读取凭据、响应正文或浏览器会话。
- 原目录桥接丢弃HTTP诊断，导致笼统的“健康检查异常”。现在保留HTTP证据：401显示“需要认证”，403显示“访问受限”，并解释匿名检查与浏览器登录的区别。
- 实际健康状态、allowedStatusRanges、所有权、启停能力及配置信任规则均保持原契约；不自动将401视为健康，不增加GET回退。配置信任与服务登录认证互相独立。

## 已执行

| 检查 | 结果与证据 |
| --- | --- |
| Core全量 | 497测试 /48组 PASS；`catalog-http-core-all.json` |
| 原生设置及卡片 | 50个合成服务、15张预览，401/403标题/说明/能力断言通过；`native-result.json` |
| 真实受管生命周期 | 独占私有tmux、动态端口、有限Node/Python进程；204在启动及探测后保留，503在启动超时后保留；`managed-result.json` |
| Debug和Release | arm64 /x86_64均构建通过；`local-Debug.json`、`local-Release.json` |
| 静态与上下文 | 严格Swift-format、Ruff检查/格式、Python语法、Trellis上下文及diff检查通过 |
| 独立审查 | trellis-check全范围检查无确认的P0/P1缺陷；补充的真实托管HTTP断言已执行通过 |
| DMG | 签名、Helper拒绝不支持请求、双架构、只读挂载及允许列表/内容一致性通过；`package-provenance.json` |
| 安装启动 | 正常退出旧App；安装至`/Applications/MacDevPilot.app`；运行PID8234；完整bundle匹配DMG，CUA观察到设置窗口 |
| 用户状态 | 全量偏好与Application Support文件字节不变，差异计数均0；未执行生产Colima/dsh启停或登录项操作 |

以上JSON和合成截图均在 `apps/mac-devpilot/docs/evidence/CatalogHTTPAuth/`，原始本机日志仅保留在忽略的build目录。

安装包：`apps/mac-devpilot/build/CatalogHTTPAuthCandidate-20261112/MacDevPilot-0.1.0-macos-universal.dmg`。SHA256：`3d82411cded9f417cc6697cde6c7378b5bee98ce02217599b5ddc26b3e29aa0d`。这是本地ad-hoc候选包，不替换现有GitHub Release/tag。

## 明确保留的限制

- 真实安装App的设置窗口可观察；CUA无法访问状态图标，Ctrl-F8未展开，SystemUIServer查询超时，因此未声称真实菜单弹出层点击验收通过。诊断文案已有实际原生合成渲染证据，底层路径另有测试。
- 本次不构成Smart Break摄像头、物理镜像/多显示器、睡眠唤醒、Intel/macOS14等剩余硬件验收的通过记录。
- GitHub托管CI此前因账户账单限制未开始，不声称托管CI通过。

P0/P1：本修复无已确认未解决问题。硬件/真实菜单验收限制按上文保留。
