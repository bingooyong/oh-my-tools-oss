# Alfred 发布包的静态取样

2026-12-14，从用户提供的上游仓库获取了三个真实 `.alfredworkflow` 文件。使用 Python `zipfile` 和 `plistlib` 直接读取包内 `info.plist`。未执行包内脚本。三个样例都是 ZIP，均包含根层 `info.plist`，其中 `objects` 保存带 UID 的对象，`connections` 引用这些 UID，`uidata` 保存画布数据。

| 上游样例 | 包 SHA-256 | 静态观察 |
| --- | --- | --- |
| skynebula/Base64 的 `Base64.alfredworkflow` | `7e320bffdba58acd8bb2166fbb0330827b4ce15d4e78ab76f27a69ab65f72fa3` | 10 节点、8 条边、空 bundle ID。关键词为 `encode`、`decode`、`encode term`、`decode term`。前两条入口各接 Shell 动作，再分支到剪贴板和通知。后两项接 Terminal Command。 |
| cholick/UUID Generator v1.0.0 的 `uuid.alfredworkflow` | `84d9ca4a9d8f015a129e6f500581f39cf36be892d7e2a6ba04338c96ac4352d4` | 2 节点、1 条边。`uuid` 触发 Script Filter。脚本调用 `uuidgen` 并生成 Alfred 候选 JSON，选中后复制。 |
| epilande/Password Generator v1.0.0 的 `Password-Generator.alfredworkflow` | `2a09f74ed21b1334c1a5ba987b38bf32c07383ad83b0b37a12880c4358a0a359` | 3 节点、2 条边。`pw` 使用 Script Filter 调用包内 `generator.py`，接剪贴板及通知。plist 声明 `defaultLength`、`letters`、`digits`、`punctuation`。 |

[Alfred Workflows](https://www.alfredapp.com/workflows/) · [Keyword](https://www.alfredapp.com/help/workflows/inputs/keyword/) · [Script Filter](https://www.alfredapp.com/help/workflows/inputs/script-filter/)

[Base64 仓库](https://github.com/skynebula/base64-alfred-workflow) · [UUID 发布](https://github.com/cholick/alfred-uuid/releases/tag/v1.0.0) · [Password Generator 发布](https://github.com/epilande/alfred-password-generator/releases/tag/v1.0.0)

基线为 MacDevPilot `c80a490`。设置页遍历 `AlfredSettingsViews.swift:194` 的内置列表。工作台、批准和运行同样只查询 `AlfredCommandCoordinator.swift:48,1224,1260,1300` 的固定集合。`WorkflowManifest.swift:428` 是现有 JSON 入口，`WorkflowRuntime.swift:153` 保存待审摘要授权，`WorkflowRuntime.swift:304` 按拓扑顺序运行字符串节点。原方案把可视化编辑、导入导出排为 P1，且 P1 只支持本地 JSON。本任务拟增加对 Alfred 包的兼容入口。

Orca Codex 独立核对了这些接入点，确认当前授权为会话级，`/wf` 候选按首词检索，节点透传的变量目前没有被原生执行器消费。新目录需支持完整多词关键词，并让配置字段对应实际消费它的节点。

上述测试只验证真实包可以解析成流程元数据。应用内导入、编辑和运行属于后续验收。
