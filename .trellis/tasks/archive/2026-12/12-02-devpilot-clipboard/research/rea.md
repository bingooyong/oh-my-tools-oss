# REA 静态调研记录

2026-12-02 使用 npm 官方注册表的 `rea-agents@7.0.0` 与官方 Node 26.12.1 arm64，在临时目录运行 CLI。Node 归档与发布的 SHA-256 清单一致。REA 参考文档固定在 `8e5031b2e51fc5ab15051691aeb8174cbb974921`，npm 包通过其公开的 registry integrity 安装。两个安装包均未启动。环境未注册 REA MCP，也未用深度反编译提供者。

| 检查 | 结果 | 可用于设计的结论 |
| --- | --- | --- |
| Alfred 5 主程序的两个 Mach-O 切片 | arm64 与 x86_64 各 263 条链接器记录 | 主程序与承载 Clipboard 资源的 Alfred Framework 分别检查。 |
| Alfred Framework arm64 | 12,903 条链接器记录，静态导入包括 `NSPasteboard`、`RegisterEventHotKey`、`CGEventPost`、`AXIsProcessTrusted` | 这些是框架级引用。剪贴板的交互依据官方功能文档。 |
| PasteMemo arm64 | 16,948 条链接器记录，观察到上述同类导入 | 本地源码把采样、全局热键和模拟粘贴定位到不同模块，支持 DevPilot 分开设计这三条路径。 |

REA 的导入清单非穷尽。引用只证明二进制包含相应导入，调用位置、授权时机和窗口行为仍须以源码或运行实验验证。两个包的身份、摘要、分析 ID、退出码与选取的导入明细见 [REA 检查证据](rea-evidence.json)。产品行为、版本及源码锚点见 [Alfred](alfred.md)、[PasteMemo](pastememo.md)。本地 PasteMemo 分支已核对，`git status --short` 仅显示未跟踪的 `.omc/`，没有已跟踪改动。

复核时将 `rea` 指向官方固定版本 CLI。将 `TARGET` 设为包内 Mach-O 路径，将 `EVIDENCE` 设为未存在的输出文件。通用二进制须为函数表指定 `--architecture arm64` 或 `--architecture x86_64`，单架构 PasteMemo 省略该参数。

```bash
rea inspect-macho-function-starts "$TARGET" --limit 0 --json
rea inspect-macho "$TARGET" --detail summary --evidence_output "$EVIDENCE" --json --no-retain
```

[REA CLI 文档](https://github.com/morluto/rea/blob/8e5031b2e51fc5ab15051691aeb8174cbb974921/docs/getting-started/cli.md) · [Mach-O 函数表说明](https://github.com/morluto/rea/blob/8e5031b2e51fc5ab15051691aeb8174cbb974921/docs/guides/native/macho-function-starts.md)
