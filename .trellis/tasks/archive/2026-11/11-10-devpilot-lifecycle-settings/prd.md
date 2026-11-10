# DevPilot 启停、设置与自启配置

## 目标

用户当前能看到状态但无法直接停止服务，齿轮设置打不开。把已有菜单变成可操作的本地工具：Colima/dsh启停、可用设置、登录启动、服务自启和组件显示，安装运行最终应用。

## 已确认事实

- 用户在2026-11-10明确选择“创建任务，规划并实现”；此前“运行安装”继续有效，不重复询问实施批准。
- 保留350pt原生材质界面、仅图标菜单栏、浅/深色与独立dsh状态。
- Colima已有受控adapter start/stop和当前start-only维护层；dsh只有只读monitor；Runner仍metadata-only。
- dsh既有会话为default socket的dshweb，端口3080。启动必须清除PNPM_HOME，设置npm_config_verify_deps_before_run=false，支持--skip-build开关，并指定工作目录下tmp/fix-connection.patch.yml。禁止读取带token的日志/修改dsh源码和profile。
- 当前App PID4754；测试期间不驱动/替换它。用户明确授权的最终安装交付可正常退出旧App并运行新版本，保留回退包。

## 要求

1. Colima：运行中可停止、停止时可启动，忙碌防重复；操作后复探，不自动强杀。
2. dsh：从已保存工作目录启动固定服务；重复/外部端口冲突不覆盖。停止前精确识别会话、pane、进程身份和关联监听；外部会话需展示目标并确认，不能按端口杀进程或kill-server。
3. 设置：点击齿轮可靠打开前台原生窗口，重复打开复用窗口，关闭后可重开。保持可访问标识。
4. 配置：显示Colima/显示dsh开关持久化并即时生效；允许全部隐藏，仍能进入设置。
5. 自启：系统登录启动App使用原生ServiceManagement；另有Colima/dsh随App启动的独立开关，默认关闭，仅用户开启后在后续App启动执行一次。系统待批准/错误如实显示，不伪装已开启。
6. dsh目录和skip-build可设置，明确修改源码后关闭skip-build；保存无效路径不得触发执行。组件隐藏与服务自启互相独立。
7. 在稳定Applications路径安装并运行已校验的本地通用App；保留旧包，不在测试中重启真实Colima/dsh。

## 验收

- [x] 启停UI、忙碌/错误和复探通过fake/integration测试；隔离tmux服务可实际启动/停止，用户dsh/3080不作为测试资源。
- [x] 外部会话stop确认绑定快照；身份变化、多个/共享pane、错误路径、未知监听/端口冲突等负向路径零危险操作。
- [x] 设置真实窗口打开/关闭/重开有本机证据；登录项provider有状态/错误测试，测试不注册实际自启。
- [x] 组件可见性、持久化、启动只执行一次、保存/隐藏不隐式启动有测试。
- [x] Core、Swift6严格编译、四组合App构建、UITests编译、独立复核、界面预览与通用包校验通过；安装后新App存活。

## 边界

不新增通用shell命令编辑、插件适配器、任意端口终止、token网页或日志查看。完整通用Runner授权IPC/YAML导入仍按原DP任务推进；若采用固定dsh模板路径，必须有明确ADR说明其受限命令边界和验证。系统登录项默认不替用户开启。

最终证据：`apps/mac-devpilot/docs/evidence/Lifecycle/verification.json`。正式安装 `/Applications/MacDevPilot.app` 已运行；限制见验收记录，通用DP任务保持原状态。
