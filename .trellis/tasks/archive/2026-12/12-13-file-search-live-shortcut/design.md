# 实现边界

`FileSearchIndex` 和 `FileSearchCatalog` 负责在后台校验条目及替换内存快照，继续执行原有路径、身份、敏感项、容量与动作代次检查。App `FileSearchMonitor` 用 FSEvents 合并已添加目录的变化。`AlfredCommandCoordinator` 串行处理同一根目录的刷新，重放当前查询。事件丢失等情况全量校验。

`CommandPreferencesStore` 负责快捷键配置。`GlobalHotKeyRegistry` 统一处理 Carbon 注册冲突。`AlfredSettingsViews` 复用录制交互。`MacDevPilotApp` 和 `QuickCommandPanel` 负责已有单面板的优先级、切换、聚焦和退出。授权边界、文件操作和剪贴板仍沿用原契约。
