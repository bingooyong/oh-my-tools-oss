# PORT-10 本地构建与交付

## 目标

验收通过后构建、核验并本地交付Ports版本，保留已安装版本的回退能力。

## 范围与前置

源需求和版本裁决以父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md` 为准。前置：PORT-09；父子关系不负责依赖调度。阶段ID与同名用户故事ID不同，映射在父dag.json。

## 验收

- [x] PORT-G01–G08、G09a、G10–G15、G16a全部PASS才允许本地打包/安装/归档；任何必需FAIL/BLOCKED先返回PORT-09。G09b为N/A-unsupported且force禁用；G16b VoiceOver按2026-11-11用户明确“暂时不需要”决定DEFERRED-user，不记PASS且本次不阻塞交付。不自动上传/公证。
- [x] App/Runner双架构、签名、许可、bundle拒绝测试和包hash匹配，交付有版本说明。
- [x] 安装前留回退，实际运行路径/存活/accessory可证；不得在自动验证中启用服务自启或登录注册。

对应门禁：PORT-G15, PORT-G16a；G16b为上述用户明确延期项。证据要求见父acceptance.md。

## 边界

不扩大到UDP/容器映射/root/通用Runner，不操作用户真实服务或读取真实业务秘密。保留现有dirty work。规划阶段不编写产品代码，不运行task.py start。
