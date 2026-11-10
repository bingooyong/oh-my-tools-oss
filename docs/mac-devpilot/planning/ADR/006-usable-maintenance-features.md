# ADR-006：先交付 Colima 启动/状态与 dsh 状态界面

状态：2026-11-10 用户明确要求“规划并实现2个任务”。

## 交付

1. Colima default：菜单显示状态，手动/可见时定时刷新，用户点击启动、进度、防重入及操作后复探。
2. 现有 dsh：独立显示精确 dshweb tmux 会话、TCP 3080 listener、固定 loopback HTTP 响应和检查时间；维护工作目录与前台启动配方。

已有 DP-04 Colima adapter 和 DP-03 executor 可直接支撑第一项；第二项为用户请求的只读可用性观察，不需要声称受管进程所有权。不会因此绕过 DP-05/06 的 stop/signal 或 DP-08 YAML信任存储门禁；完整 dsh 启动/停止/重启仍属原计划。

## 新的用户证据

保留 unset PNPM_HOME、npm_config_verify_deps_before_run=false、pnpm run dev:web --skip-build -- --patch 参数。patch/log 的绝对路径由工作目录生成，避免外层双引号提前展开 $PWD。--skip-build 仅用于现有产物，源码变化后应关闭。用户说明日志带 token，因此不读取日志/配置profile、不展示或采集token地址。

## 验收界线

退出App不停止服务、默认不自动启动。真实Colima start仅用户点击触发，自动测试fake executor。UI展示dsh为外部服务和三项观测，不能由HTTP200推出受管Running。HTTP无代理/cookie/缓存/跳转，不读取响应body；探测时限明确。工具缺失局部失败，其余功能照常工作。

两个任务独立验收并出同一个universal本地包，原DP-05保持进行中。旧App不在自动验证中被终止或替换。四组合编译不是原生菜单点击/Intel实机运行证明；这些证据另报。

交付补充：自动测试与构建期间保留旧App；通过全部本轮验证后，延续用户此前在任务栏看到App的要求，正常退出旧占位版本并启动独立目录的新包。旧包保留用于回退，不修改或重启业务服务。用户追加CC Switch视觉参考后，已实现350pt材质列表、折叠详情和独立状态列，并完成浅/深色离屏检查。
