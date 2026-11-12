# PORT-08 端口偏好与审计策略

## 目标

持久化端口显示/刷新/收藏与动作策略，保持现有设置和坏数据可恢复。

## 范围与前置

源需求和版本裁决以父任务 `.trellis/tasks/archive/2026-11/11-10-devpilot-ports/prd.md` 为准。前置：PORT-02；父子关系不负责依赖调度。阶段ID与同名用户故事ID不同，映射在父dag.json。

## 验收

- [x] Ports独立version命名空间，旧dsh/maintenance键无损；无效/未知版本保留原数据并禁止危险动作。
- [x] 设置/隐藏/收藏不触发信号或服务动作；allowForceKill设置不等同平台能力。
- [x] 收藏按port记录，无监听中性显示；部分/首次快照不产生下线提示；日志保留仅作用自身文件。

对应门禁：PORT-G09, PORT-G12, PORT-G14。证据要求见父acceptance.md。

## 边界

不扩大到UDP/容器映射/root/通用Runner，不操作用户真实服务或读取真实业务秘密。保留现有dirty work。本任务已实施并完成限定Core验收；完整模块及原生交互门禁仍由PORT-09汇总。

## 实施状态（2026-11-11）

状态：completed，仅表示本阶段实现及所列Core证据通过，不签署完整Ports交付门禁。

实现：`PortsPreferencesStore / PortsPreferencesCodec / PortFavorites / ConfiguredPortAudit`。

实际回归：PortsPreferencesTests.corruptAndFutureDataRemainByteExactAndCannotBeSavedOver、resetEmbedsCompleteOriginalPropertyListAndPreservesBackupOnSave、freshPolicyRevokesConsentWhenStorageChangesOrCorrupts；PortFavoritesTests；PortsRuntimeSettingsTests.savedTimeoutIsReadForEveryScanAndInvalidTimeoutDoesNotExecute、auditUsesFreshRetentionAndRejectsInvalidStoragePolicy。

证据位于 `apps/mac-devpilot/docs/evidence/Ports/`：08-tests.json、final-core-tests.json、native-ui.json。最新全量Core记录为392 tests / 37 suites、Swift6 warnings-as-errors、exit0；各门禁的完整/待验部分见父acceptance.md。
