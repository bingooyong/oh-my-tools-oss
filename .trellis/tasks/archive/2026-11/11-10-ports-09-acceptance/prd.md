# PORT-09 隔离集成与门禁验收

## 目标

用隔离测试和真实证据核对PORT-G01至G16及其分项，明确平台限制与既有服务回归。本次本地交付必需PORT-G01–G08、G09a、G10–G15、G16a全部PASS；G09b为N/A-unsupported且force不可用；G16b按2026-11-11用户决定记DEFERRED-user，未验证且不记PASS。

## 范围与前置

源需求和版本裁决以父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md` 为准。前置：PORT-06, PORT-07, PORT-08；父子关系不负责依赖调度。阶段ID与同名用户故事ID不同，映射在父dag.json。

## 验收

- [x] acceptance.md每项有fresh命令/测试数/结果/hash或明确条件/延期状态；必需项缺证BLOCKED，失败FAIL，不把历史196tests当Ports结果。
- [x] 已执行的Core真实集成仅自有临时服务/动态端口与私有tmux，清理身份核验；用户App/真实dsh/Colima/3080不作为fixture。
- [x] 性能、本机arm64原生交互和双架构编译分别记录；force能力未建立不补签强制成功用例。

对应门禁：PORT-G01, PORT-G02, PORT-G03, PORT-G04, PORT-G05, PORT-G06, PORT-G07, PORT-G08, PORT-G09, PORT-G10, PORT-G11, PORT-G12, PORT-G13, PORT-G14, PORT-G15, PORT-G16a；G16b VoiceOver按2026-11-11用户明确“暂时不需要”决定DEFERRED-user，不记PASS。证据要求见父acceptance.md。

## 边界

不扩大到UDP/容器映射/root/通用Runner，不操作用户真实服务或读取真实业务秘密。保留现有dirty work。本任务当前范围验收completed，G03/G04及G16a实际交互证据、最终aggregate及源码/输出hash已独立核对；尚未归档，PORT-10实际打包/安装核验已完成，见apps/mac-devpilot/docs/evidence/Ports/delivery.json。G16b用户明确延期只影响本次VoiceOver要求。
