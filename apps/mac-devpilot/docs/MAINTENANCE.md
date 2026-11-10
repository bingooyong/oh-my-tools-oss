# Colima 与 dsh 维护

菜单栏只显示锤子图标。菜单可见时每 10 秒刷新显示组件，也可点击“刷新”。齿轮打开原生设置窗口；重复点击复用窗口，关闭后可重新打开。

## Colima

- 检查 default profile，显示运行中、已停止、未安装、未知和错误状态。
- 已停止时可“启动”，运行中可“停止”。操作显示进度，防止重复提交；完成后重新检查实际状态。
- 关闭菜单后已发起的操作继续进行。查询失败或输出不完整时保留未知状态，不根据退出码直接宣称成功，也不自动强制停止。

## dsh

分别检查默认 tmux server 的 `dshweb` 会话、TCP 3080 监听和 `http://127.0.0.1:3080/` 的 HTTP 状态。HTTP 使用 HEAD，最多等待两秒，不采集正文、重定向地址、cookie、业务日志或 token。

“启动”使用已保存的工作目录，要求会话和端口均空闲、工具与补丁存在。通过 tmux 多参数方式执行固定 pnpm 命令，清除 `PNPM_HOME`，关闭依赖预检查，并禁止 Corepack 自动联网下载；不会改写 dsh 源码或 profile。需要本机已安装可用的 pnpm/Node。

“停止”先核验精确会话、pane、目录、进程身份和监听父链，再显示目标确认。确认有效期 30 秒，执行前重新核验；只向核验通过的 pane 发送一次 Ctrl-C，随后检查服务是否退出。已连接、共享、多 pane 或身份不明的会话会拒绝停止；不会按端口杀进程，也不会强杀。

现有和 App 启动的 dsh 都保留外部会话身份，退出 App 不停止服务。启动失败且尚未产生可关联监听时，App 无法安全确认该残留会话；会报告失败并保留它。此时可在自己的终端检查会话，App 不提供自动清理。

## 设置

“通用”页提供：

- **登录后启动 DevPilot**：调用 macOS 登录项机制；以系统真实状态为准，待批准时提供系统设置入口。安装不会替用户开启。
- **菜单显示**：独立显示或隐藏 Colima、dsh；全部隐藏仍可进入设置。隐藏不会停止服务或修改自启选择。
- **随 DevPilot 启动**：每个服务独立选择，默认关闭。下次 App 启动执行一次，跳过已运行服务；切换开关、保存设置或打开菜单不会立即启动。

“dsh 启动”页可保存工作目录和“跳过构建”选项，并复制已保存配置的前台命令。**修改 dsh 源码后关闭“跳过构建”再启动。** 无效或不支持的持久化配置不会被静默替换后自动执行。

```sh
cd '/absolute/path/to/deepseek-harness' &&
unset PNPM_HOME &&
env npm_config_verify_deps_before_run=false pnpm run dev:web --skip-build -- --patch '/absolute/path/to/deepseek-harness/tmp/fix-connection.patch.yml'
```

补丁固定为工作目录下的 `tmp/fix-connection.patch.yml`。App 不读取 patch 值、带 token 的业务日志或 `~/.dsh/profiles/web/`。受控执行器仅使用已知工具目录（包括用户本地 bin、Homebrew 和有效的 NVM 版本），不运行登录 shell 或继承旧 tmux 的 `PNPM_HOME`。

安装位置为 `/Applications/MacDevPilot.app`；这是本地 ad-hoc 签名包。完整通用 Runner/IPC、任意服务配置和重启功能仍属后续任务。验证记录见 [Lifecycle evidence](evidence/Lifecycle/verification.json)。
