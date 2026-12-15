# 设计

由设置与菜单根视图应用共用外观，面板单独继承同一外观偏好。外观保存使用独立键。SwiftUI 视图直接读取已有状态和转发现有动作。窗口协调、Carbon、权限、持久化、命令、后台工作和确认仲裁继续使用仓库实现。

共用接口位于 DevPilotAppearance.swift。@Environment(\.devPilotPalette) 提供 window、sidebar、list、panel、raised、well、text、sub、muted、primary、accent、success、warning、danger、sky1、sky2、sky3 和 isLight。@Environment(\.devPilotDesign) 提供 menu、rowHeight、usesDecoration、usesTransparency、reduceMotion。menu 提供 width、height、headerAndTabs、tabHeight、footer、serviceRow、serviceIcon、portRow、countdownRadius、timerDigits。根协调者管理 SettingsWindowController、MacDevPilotApp、工程引用和脚本共用源文件。

开发以显示层为边界。保存每种状态的原始入口、应用前提、目标视图和验证方式。样例坐标优先于通用度量，视觉系统参数和候选变化不会改变真实模型。
