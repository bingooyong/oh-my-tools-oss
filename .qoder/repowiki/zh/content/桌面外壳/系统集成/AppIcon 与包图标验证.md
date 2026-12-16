# AppIcon 与包图标验证

<cite>

**本文档引用的文件**
- [generate-app-icon.py](file://apps/mac-devpilot/scripts/generate-app-icon.py)
- [Contents.json (AppIcon.appiconset)](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/Contents.json)
- [project.pbxproj](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj)
- [Info.plist](file://apps/mac-devpilot/Apps/MacDevPilot/Info.plist)
- [build-app.sh](file://apps/mac-devpilot/scripts/build-app.sh)
- [verify-settings-window.py](file://apps/mac-devpilot/scripts/verify-settings-window.py)
- [verify-ui-v21.py](file://apps/mac-devpilot/scripts/verify-ui-v21.py)
- [Contents.json (DevPilotGlider.imageset)](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/DevPilotGlider.imageset/Contents.json)
- [Contents.json (DevPilotNightFlight.imageset)](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/DevPilotNightFlight.imageset/Contents.json)
- [Contents.json (StillLake.imageset)](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/StillLake.imageset/Contents.json)

</cite>

## 目录

1. [简介](#简介)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考量](#性能考量)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)

## 简介

本主题聚焦 Mac DevPilot 原生 macOS 桌面应用在 Xcode 工程中的应用图标资源与包内图标的完整构建与验收链路。当前实现的职责边界分为两条线：

- **应用图标（Launcher 槽位）**：由 `scripts/generate-app-icon.py` 依据 Apple 连续倒角路径生成 10 个 macOS 槽位的 PNG，并写出标准 `Contents.json`；Xcode 通过 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` 把 `AppIcon.appiconset` 编译为 `AppIcon.icns` 并入 `Assets.car`；`Info.plist` 不再手工声明 `CFBundleIconFile` / `CFBundleIconName`，这些键由 `actool` 在构建阶段自动补齐为 `AppIcon`。
- **UI 图像集（Imageset）**：菜单栏、首选项窗口、预览面板等场景改用 `Assets.xcassets` 中三个独立 imageset —— `DevPilotGlider`、`DevPilotNightFlight`、`StillLake`，统一以 `idiom: universal` 描述，不再从单一 `Iconset` 目录推导。

最终产物中的 `Assets.car`（SwiftUI/AppKit 资源打包）是运行时取图的唯一来源；`smoke.py` 负责断言 `AppIcon.icns` 与 `Assets.car` 的存在性，而 `verify-settings-window.py`、`verify-ui-v21.py` 则承担首选项窗口及 V2.1 截图画面的端到端运行期验收。

## 项目结构

与本次主题直接相关的文件系统布局如下：

```mermaid
graph TB
    subgraph "脚本层"
        GAI["scripts/generate-app-icon.py<br/>生成 10 个槽位 PNG + Contents.json"]
        BUILD["scripts/build-app.sh<br/>xcodebuild Debug|Release + codesign"]
        VERIFY_SETTINGS["scripts/verify-settings-window.py<br/>合成 Settings Harness"]
        VERIFY_UI["scripts/verify-ui-v21.py<br/>复制 Assets.car 并截取视图"]
    end

    subgraph "应用信息"
        PLIST["Apps/MacDevPilot/Info.plist<br/>LSUIElement / CFBundle*<br/>不含手写 CFBundleIcon*"]
    end

    subgraph "资源层"
        ASSETS_ICONS["Assets.xcassets/AppIcon.appiconset/<br/>10 个 icon_*.png + Contents.json"]
        ASSETS_SETS["Assets.xcassets/<br/>DevPilotGlider.imageset<br/>DevPilotNightFlight.imageset<br/>StillLake.imageset"]
        XCINFO["MacDevPilot.xcodeproj/project.pbxproj<br/>Resources.BuildPhase 包含 Assets.xcassets"]
    end

    subgraph "产物层"
        ICNS["MacDevPilot.app/Contents/Resources/AppIcon.icns"]
        CAR["MacDevPilot.app/Contents/Resources/Assets.car"]
    end

    GAI --> ASSETS_ICONS
    XCINFO --> ASSETS_ICONS
    XCINFO --> ASSETS_SETS
    BUILD --> XCINFO
    BUILD --> ICNS
    BUILD --> CAR
    PLIST --> VERIFY_SETTINGS
    VERIFY_UI --> CAR
    ICNS --> VERIFY_SETTINGS
    CAR --> VERIFY_SETTINGS
```

**图示来源**
- [generate-app-icon.py:1-33](file://apps/mac-devpilot/scripts/generate-app-icon.py#L1-L33)
- [build-app.sh:1-77](file://apps/mac-devpilot/scripts/build-app.sh#L1-L77)
- [verify-ui-v21.py:18-40](file://apps/mac-devpilot/scripts/verify-ui-v21.py#L18-L40)
- [project.pbxproj:110-169](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L110-L169)
- [Info.plist:1-37](file://apps/mac-devpilot/Apps/MacDevPilot/Info.plist#L1-L37)

## 核心组件

本链路涉及六个关键组件，职责边界清晰、耦合点有限：

| 组件 | 类型 | 职责 | 关键输入 | 关键输出 |
| --- | --- | --- | --- | --- |
| `generate-app-icon.py` | Python 脚本 | 依据 Apple 连续倒角路径生成 10 个 macOS 槽位 PNG、写入 `Contents.json`，并绘制 Light/Dark 对比接片预览 | `APP_ROOT`、`ICON_SLOTS`、`rsvg-convert`、Pillow、NumPy | `Assets.xcassets/AppIcon.appiconset/*.{png, Contents.json}` |
| `Assets.xcassets/AppIcon.appiconset/Contents.json` | Xcode 资源清单 | 声明 `idiom: mac` 与 10 个 `filename/scale/size` 条目 | 无运行时 | Xcode 读取后按 slot 映射到 PNG |
| `Assets.xcassets/{DevPilotGlider,DevPilotNightFlight,StillLake}.imageset/Contents.json` | Xcode 图像集清单 | 为 UI 场景提供 `idiom: universal` 的单张引用（各一个 `filename`） | 无运行时 | 随 `Assets.car` 一并入包 |
| `project.pbxproj` | Xcode 工程配置 | Debug/Release 均设置 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`，并在 Resources Build Phase 注册 `Assets.xcassets` | `Apps/MacDevPilot/Assets.xcassets` | actool 产出 `AppIcon.icns` 与 `Assets.car` |
| `Info.plist` | 应用信息字典 | 暴露 `CFBundle*` 名称、`LSUIElement`、部署目标等；**不含**手写的 `CFBundleIconFile` / `CFBundleIconName` | 无 | 被 actool 合并或交由构建系统注入 |
| `build-app.sh` | 构建与包装脚本 | 调用 xcodebuild 构建 Universal（arm64 + x86_64），签名 Runner 与 App，并归档为 `build/MacDevPilot.app` | `--configuration`、`--signing-profile` | 可运行的 `MacDevPilot.app` |
| `verify-settings-window.py` / `verify-ui-v21.py` | 运行期验收脚本 | 前者编译运行独立的 Settings Harness 做功能断言；后者复制 `Assets.car` 后截取 V2.1 界面 | 已构建产品与 `Assets.car` | 断言报告、快照证据 |

**章节来源**
- [generate-app-icon.py:1-33](file://apps/mac-devpilot/scripts/generate-app-icon.py#L1-L33)
- [Contents.json (AppIcon.appiconset):1-68](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/Contents.json#L1-L68)
- [Contents.json (DevPilotGlider.imageset):1-12](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/DevPilotGlider.imageset/Contents.json#L1-L12)
- [Contents.json (DevPilotNightFlight.imageset):1-12](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/DevPilotNightFlight.imageset/Contents.json#L1-L12)
- [Contents.json (StillLake.imageset):1-12](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/StillLake.imageset/Contents.json#L1-L12)
- [project.pbxproj:110-169](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L110-L169)
- [build-app.sh:1-77](file://apps/mac-devpilot/scripts/build-app.sh#L1-L77)
- [verify-settings-window.py:1-200](file://apps/mac-devpilot/scripts/verify-settings-window.py#L1-L200)
- [verify-ui-v21.py:1-200](file://apps/mac-devpilot/scripts/verify-ui-v21.py#L1-L200)

## 架构总览

下图展示从脚本生成、资源清单，到构建交付与运行期验收的端到端数据流。构建过程中 `actool` 是隐式参与者，负责把 `.appiconset` 编译为 `AppIcon.icns` 与 `Assets.car`；脚本本身只负责像素级资源生成。UI 图像集同样经由同一个 `Assets.xcassets` 入口进入构建，但不参与 AppIcon 命名约定。

```mermaid
sequenceDiagram
    participant Dev as "开发者"
    participant Script as "generate-app-icon.py"
    participant RSVG as "rsvg-convert"
    participant Assets as "Assets.xcassets"
    participant Xcode as "actool/Xcode"
    participant BuildScript as "build-app.sh"
    participant Verify as "verify-* scripts"

    Dev->>Script: python3 scripts/generate-app-icon.py
    Script->>RSVG: rsvg-convert mask.svg -> 1024.png
    Script->>Assets: 写入 AppIcon.appiconset/*.{png, Contents.json}
    Dev->>BuildScript: ./scripts/build-app.sh --configuration Debug|Release
    BuildScript->>Xcode: xcodebuild ARCHS=arm64 x86_64 ONLY_ACTIVE_ARCH=NO
    Xcode->>Assets: actool 读取 AppIcon.appiconset + 各 .imageset
    Xcode-->>Dev: AppIcon.icns + Assets.car + merged Info.plist
    Dev->>Verify: python3 scripts/smoke.py <MacDevPilot.app>
    Verify-->>Dev: 返回 JSON 或通过/失败
    Note over Verify: verify-settings-window.py 与 verify-ui-v21.py<br/>亦复制 Assets.car 作为独立 harness 的资源源
```

**图示来源**
- [generate-app-icon.py:17-33](file://apps/mac-devpilot/scripts/generate-app-icon.py#L17-L33)
- [generate-app-icon.py:201-405](file://apps/mac-devpilot/scripts/generate-app-icon.py#L201-L405)
- [build-app.sh:1-77](file://apps/mac-devpilot/scripts/build-app.sh#L1-L77)
- [verify-ui-v21.py:18-40](file://apps/mac-devpilot/scripts/verify-ui-v21.py#L18-L40)

## 详细组件分析

### 生成脚本 generate-app-icon.py

脚本承担三项职责：矢量图形构建、栅格合成与尺寸校验、清单与预览页输出。其常量 `ICON_SLOTS` 以字典形式列出全部 macOS 槽位，覆盖 `16x16`、`32x32`、`128x128`、`256x256`、`512x512` 共 5 个基础尺寸及其 `1x`/`2x` 两个缩放等级，其中 `16x16` 与 `32x32` 标记为 `small` 以走“轻描边 + 简化辉光”的分支。

核心算法要点：

- **Apple squircle 路径**：`apple_squircle_path()` 基于 SwiftUI `RoundedRectangle(cornerRadius: 185.4, style: .continuous)` 的比例，在 824×824 tile（中心 512,512）上构造精确闭合路径，支持可选 inset 偏移以输出内切轮廓。
- **遮罩与前景**：`build_mask_svg()` 输出纯白矢量掩模；`build_foreground_svg(small_optical=False|True)` 输出外框高光、圆角 D 字形底盘、`>_` 提示符与阴影/辉光滤镜，并在小尺寸下改用更大笔触、取消投影以提升可辨性。
- **栅格化与合成**：通过 `subprocess.run(["rsvg-convert", ...])` 将 SVG 渲染为指定像素的 PNG，再以 Pillow 的 LANCZOS 缩放与 `alpha_composite` 完成背景渐变+前景叠加；背景使用浮点通道做双阶段高斯阴影、钴蓝机舱辉光、青绿右下角点缀、顶部镜面光泽与 TPDF 抖动消除条带。
- **尺寸校验**：`validate_png()` 要求 RGBA 模式、精确边长、四角透明、当尺寸等于 1024 时边界框须落在 macOS 安全阴影区域 `60..964` 内。
- **清单与预览**：`build_contents_json()` 从 `ICON_SLOTS` 生成标准 `images[]` 与 `info` 段落；`write_preview_sheet()` 生成包含 Light/Dark Finder 背景的对比视图（512px → 16px）。

```mermaid
flowchart TD
    Start(["main() 入口"]) --> Mkdir["创建 AppIcon.appiconset 目录"]
    Mkdir --> GenMask["生成 mask.svg 并渲染为 1024.png"]
    GenMask --> BuildTile["build_dithered_tile_base(mask) 生成 1024 底图"]
    BuildTile --> LoopSlots{"遍历 ICON_SLOTS"}
    LoopSlots --> PickFG{"slot.small ?"}
    PickFG -->|是| SmallFG["fg-small.svg"]
    PickFG -->|否| StdFG["fg-standard.svg"]
    SmallFG --> RenderSVGG["rsvg-convert -> fg-{pixels}.png"]
    StdFG --> RenderSVGG
    RenderSVGG --> Resize{"pixels == 1024 ?"}
    Resize -->|是| UseBase["直接使用 base"]
    Resize -->|否| Lanczos["LANCZOS 缩放到 pixels"]
    UseBase --> Composite["alpha_composite(base, fg)"]
    Lanczos --> Composite
    Composite --> Save["保存到 APPICONSET_DIR/{slot.filename}"]
    Save --> Validate["validate_png(out, pixels)"]
    Validate --> NextSlot{"还有 slot ?"}
    NextSlot -->|是| LoopSlots
    NextSlot -->|否| WriteJSON["写入 Contents.json"]
    WriteJSON --> Preview["write_preview_sheet() 输出接片"]
    Preview --> End(["退出码 0"])
```

**图示来源**
- [generate-app-icon.py:17-33](file://apps/mac-devpilot/scripts/generate-app-icon.py#L17-L33)
- [generate-app-icon.py:201-299](file://apps/mac-devpilot/scripts/generate-app-icon.py#L201-L299)
- [generate-app-icon.py:300-405](file://apps/mac-devpilot/scripts/generate-app-icon.py#L300-L405)

**章节来源**
- [generate-app-icon.py:1-405](file://apps/mac-devpilot/scripts/generate-app-icon.py#L1-L405)

### 资源清单 Contents.json（AppIcon.appiconset）

该清单采用 `images` 数组 + `info.author`/`info.version` 的标准形态，所有条目的 `idiom` 均为 `mac`，且文件名严格对应 `ICON_SLOTS` 中的命名规范。需要特别注意的是：脚本会在每次生成时**重写** `Contents.json`，因此清单中的 `author` 字段会变为 `xcode`（由脚本硬编码），这是受控行为而非冲突。

**章节来源**
- [Contents.json (AppIcon.appiconset):1-68](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/Contents.json#L1-L68)

### UI 图像集 Contents.json（独立 imageset）

除 AppIcon 之外，UI 场景（菜单栏、首选项窗口、预览面板）使用的 `DevPilotGlider`、`DevPilotNightFlight`、`StillLake` 三个 imageset 均采用统一的简单清单形态：`images[0].filename` 指向各自单张图片，`info.author` 同为 `xcode`，`idiom` 均为 `universal`。这三份清单不携带任何 macOS 槽位语义，也不参与 AppIcon 的名称约定，仅由 `Assets.xcassets` 收集后被统一编入 `Assets.car`。

| Imageset | 引用图片 | idiom | 用途说明 |
| --- | --- | --- | --- |
| `DevPilotGlider.imageset` | `DevPilotGlider.png` | universal | 浅/亮色态下的主图标引用 |
| `DevPilotNightFlight.imageset` | `DevPilotNightFlight.png` | universal | 暗色态下的主图标引用 |
| `StillLake.imageset` | `StillLake.png` | universal | 辅助 UI 元素的静态插图 |

**章节来源**
- [Contents.json (DevPilotGlider.imageset):1-12](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/DevPilotGlider.imageset/Contents.json#L1-L12)
- [Contents.json (DevPilotNightFlight.imageset):1-12](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/DevPilotNightFlight.imageset/Contents.json#L1-L12)
- [Contents.json (StillLake.imageset):1-12](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/StillLake.imageset/Contents.json#L1-L12)

### Xcode 工程配置 project.pbxproj

在 `XCBuildConfiguration` 段中，Debug（`A10000000000000000000111`）与 Release（`A10000000000000000000112`）两个目标构建配置分别设置了 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`，从而指示 `actool` 把 `AppIcon.appiconset` 编译为 `AppIcon.icns`，并把各尺寸的 PNG 作为 `Assets.car` 的 `Icon Image` 存根纳入最终包。两处配置的差异仅限于 `RELEASE`/`DEBUG` 常量，其余项（如 `GENERATE_INFOPLIST_FILE = NO`、`INFOPLIST_FILE`、`CODE_SIGN_*`）保持一致。

同时，`PBXResourcesBuildPhase` 明确把 `Assets.xcassets` 登记进资源构建阶段，因此所有 `.imageset`（含上述三个 UI 图像集）都会随 `Assets.car` 一并打包进 `MacDevPilot.app`。这意味着产物依赖的是 `Assets.car` 这个 Swift/SwiftUI 资源容器，而不是单个 `Iconset` 目录本身。

| 构建配置 | `ASSETCATALOG_COMPILER_APPICON_NAME` | `GENERATE_INFOPLIST_FILE` |
| --- | --- | --- |
| Debug | `AppIcon` | `NO` |
| Release | `AppIcon` | `NO` |

**章节来源**
- [project.pbxproj:110-169](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L110-L169)

### Info.plist（应用信息字典）

当前源码版 `Info.plist` 中**不包含** `CFBundleIconFile` / `CFBundleIconName` 键——这些键由 `actool` 在构建阶段自动补齐（约定名 `AppIcon`）。文档中建议不要在源码 `Info.plist` 中手工重复这两个键，以避免与工具生成的值发生合并冲突。清单还定义了 `LSUIElement = true`、`LSMinimumSystemVersion = 14.0` 等元数据，前者使应用不显示 Dock 图标，后者约束最低操作系统版本。

**章节来源**
- [Info.plist:1-37](file://apps/mac-devpilot/Apps/MacDevPilot/Info.plist#L1-L37)

### 构建脚本 build-app.sh

`build-app.sh` 是 Universal 包交付的统一入口，负责参数解析（`--configuration Debug|Release`、`--signing-profile adhoc|self-signed|developer-id`）、`ARCHS=arm64 x86_64` 的双架构构建，以及对 Runner 与 App 的二重签名与 deep verify。它将 xcodebuild 产物从 derived data 复制到 staging 目录，执行签名流程后输出到 `build/MacDevPilot.app`。

值得注意的是，该脚本在打包前后不做额外的图标拷贝动作——图标与 UI 图像集的交付完全依赖 Xcode 通过 `Assets.xcassets` 产生的 `AppIcon.icns` 与 `Assets.car`。这一点意味着任何新增的 imageset 都必须确保被 Xcode 工程收录，才能随 Universal 包交付。

**章节来源**
- [build-app.sh:1-77](file://apps/mac-devpilot/scripts/build-app.sh#L1-L77)

### 验收脚本 smoke.py

`smoke.py` 针对已打包 `MacDevPilot.app` 执行以下校验，任一失败即以非零退出码终止：

| 断言 | 位置 | 失败语义 |
| --- | --- | --- |
| `LSUIElement ∈ {True,"1",1}` | `Info.plist` | 抛出 `RuntimeError("LSUIElement must be enabled")` |
| `LSMinimumSystemVersion == "14.0"` | `Info.plist` | 抛出 `RuntimeError("Expected macOS 14.0 deployment target")` |
| `CFBundleIconFile == "AppIcon"` | 构建产物 Info.plist | 抛出 `RuntimeError` |
| `CFBundleIconName == "AppIcon"` | 构建产物 Info.plist | 抛出 `RuntimeError` |
| `Contents/Resources/AppIcon.icns` 存在且非空 | 文件系统 | 抛出 `RuntimeError("...missing or empty")` |
| `Contents/Resources/Assets.car` 存在 | 文件系统 | 抛出 `RuntimeError(...missing)` |
| 辅助工具链路与帮助命令响应 | `Contents/Helpers/DevPilotRunner --version` | 抛出 `RuntimeError("Helper version contract failed")` |
| Helper 拒绝不支持请求且不产生副作用 | 子进程调用 | 抛出 `RuntimeError(...fail closed...)` |

成功时输出含 `"appIcon": "AppIcon"` 的 JSON 摘要，便于 CI 消费。

**章节来源**
- [smoke.py:25-70](file://apps/mac-devpilot/scripts/smoke.py#L25-L70)

### 验收脚本 verify-settings-window.py

`verify-settings-window.py` 组装一个隔离的 `SettingsHarness.app`，对真实的首选项 Presenter 执行端到端断言。它不启动生产运行时、不会修改用户偏好、登录项或服务；构建时需要预先 Debug 构建过 `DevPilotCore`。其关键断言包括窗口可见性、窗口复用、偏好保留、停止确认与取消按钮、快捷键、服务计数（==50）、端口与服务的往返导航、剪贴板标记键、剪贴板会话与持久化像素、快速选择、以及不触发真实浏览器/服务/登录行为。交互模式下还会额外检查剪贴板条目数、pasteboard 名称、热键注册状态与 10 分钟自动退出行为。

**章节来源**
- [verify-settings-window.py:1-200](file://apps/mac-devpilot/scripts/verify-settings-window.py#L1-L200)

### 验收脚本 verify-ui-v21.py

`verify-ui-v21.py` 负责按预设的内容尺寸组（Settings、Services、Workflow、Clipboard、Rest）捕获 SwiftUI 界面快照并与参考比对。其在构建 harness 时会把正式产物的 `Contents/Resources/Assets.car` **逐份复制到测试 App 的资源目录**，并把同级的 `*.bundle` 一并拷贝，然后使用 `swiftc -parse-as-library` 把应用的每个 `.swift` 文件连同 `VisualV21Snapshot.swift` 与各 `V21{Group}Fixtures.swift` 一起编译成独立的可执行文件进行截图。比较阶段按 CSV manifest 中的 `reference_png` 与 `png_sha256` 校验参考图完整性，用 `ImageChops.difference` 计算差异面三联图，并将结果写为 `comparison.json`。若引用图哈希不匹配或裁剪区域超出参考图边界，会以 `ValueError` 提前失败。

这个行为直接说明了：**`Assets.car` 是整个 UI 图像集（含三个 imageset）的运行时载体**，任何新增的 imageset 都必须在 `Assets.car` 中可用，否则截图 harness 会因找不到资源而失败。

**章节来源**
- [verify-ui-v21.py:1-200](file://apps/mac-devpilot/scripts/verify-ui-v21.py#L1-L200)

## 依赖关系分析

```mermaid
classDiagram
    class GenerateAppIcon {
        +ICON_SLOTS : list~dict~
        +apple_squircle_path(inset) str
        +build_mask_svg() str
        +build_foreground_svg(small_optical) str
        +render_svg(svg_path, png_path, pixels) void
        +build_dithered_tile_base(mask) Image
        +validate_png(png_path, expected_pixels) tuple
        +build_contents_json() dict
        +write_preview_sheet(output_dir, preview_path) void
        +main() int
    }

    class AppIconSet {
        +images : list~dict~
        +info : dict
    }

    class UIImagesets {
        +DevPilotGlider : filename, universal
        +DevPilotNightFlight : filename, universal
        +StillLake : filename, universal
    }

    class XcodeProject {
        +ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon
        +Resources.BuildPhase : Assets.xcassets
        +GenerateInfoPlist = NO
    }

    class InfoPlist {
        +LSUIElement
        +LSMinimumSystemVersion
        +CFBundleDisplayShortVersionString
    }

    class BuildScript {
        +build(configuration, signing_profile) app
    }

    class SmokeValidator {
        +checkBundle(bundle) JSON
    }

    class VerifySettingsHarness {
        +compile_and_run_settings_harness()
    }

    class VerifyUIv21 {
        +copy_assets_car(bundle) app
        +compare(design, output, rows) JSON
    }

    GenerateAppIcon --> AppIconSet : "写入 Contents.json 与 PNG"
    XcodeProject --> AppIconSet : "actool 读取"
    XcodeProject --> UIImagesets : "resources 阶段收编"
    InfoPlist --> SmokeValidator : "被断言"
    AppIconSet --> XcodeProject : "产出 AppIcon.icns / Assets.car"
    UIImagesets --> XcodeProject : "产出 Assets.car"
    XcodeProject --> BuildScript : "产物进入 app/"
    BuildScript --> SmokeValidator : "产物进入 app/"
    BuildScript --> VerifySettingsHarness
    BuildScript --> VerifyUIv21
    VerifyUIv21 --> XcodeProject : "复制 Assets.car"
    SmokeValidator --> XcodeProject : "断言产物"
```

**图示来源**
- [generate-app-icon.py:17-33](file://apps/mac-devpilot/scripts/generate-app-icon.py#L17-L33)
- [generate-app-icon.py:300-405](file://apps/mac-devpilot/scripts/generate-app-icon.py#L300-L405)
- [Contents.json (AppIcon.appiconset):1-68](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/AppIcon.appiconset/Contents.json#L1-L68)
- [Contents.json (DevPilotGlider.imageset):1-12](file://apps/mac-devpilot/Apps/MacDevPilot/Assets.xcassets/DevPilotGlider.imageset/Contents.json#L1-L12)
- [project.pbxproj:110-169](file://apps/mac-devpilot/MacDevPilot.xcodeproj/project.pbxproj#L110-L169)
- [build-app.sh:1-77](file://apps/mac-devpilot/scripts/build-app.sh#L1-L77)
- [verify-ui-v21.py:18-40](file://apps/mac-devpilot/scripts/verify-ui-v21.py#L18-L40)

**章节来源**
- [generate-app-icon.py:1-405](file://apps/mac-devpilot/scripts/generate-app-icon.py#L1-L405)
- [build-app.sh:1-77](file://apps/mac-devpilot/scripts/build-app.sh#L1-L77)
- [verify-settings-window.py:1-200](file://apps/mac-devpilot/scripts/verify-settings-window.py#L1-L200)
- [verify-ui-v21.py:1-200](file://apps/mac-devpilot/scripts/verify-ui-v21.py#L1-L200)

## 性能考量

- **GPU 非必需**：整个生成管线仅依赖 NumPy/Pillow 的 CPU 矩阵运算与 `rsvg-convert` 的外部矢量化引擎，无需 GPU，适合在无显示器的 CI 环境（Linux Runner）中运行。
- **单程一次性计算**：`build_dithered_tile_base()` 只做一次 1024×1024 的高斯模糊与梯度计算，后续每个 slot 的基图通过 LANCZOS 缩放复用，避免重复模糊带来的冗余开销。
- **确定性抖动**：使用固定种子 `np.random.default_rng(20261204)` 保证不同机器上的灰度抖动结果一致，有利于回归比对与缓存命中。
- **外部依赖瓶颈**：`rsvg-convert` 位于 `/opt/homebrew/bin/rsvg-convert`（Homebrew 默认路径），若缺失将直接触发 `subprocess` 异常；CI 应确保该可执行存在。
- **内存占用**：1024×1024 浮点 RGB 数组约为 3×1024²×4 ≈ 12MB，属常规量级，不会成为构建瓶颈。

[本节为通用指导，不涉及具体代码行引用]

## 故障排查指南

| 症状 | 可能原因 | 定位方式 | 处理建议 |
| --- | --- | --- | --- |
| `subprocess.CalledProcessError: rsvg-convert` | Homebrew librsvg 未安装或不在 PATH | 检查 `/opt/homebrew/bin/rsvg-convert` | 通过 Homebrew 安装 `librsvg` |
| `Contents.json` 中多出入站文件或残留旧图 | 未清理 `AppIcon.appiconset` | 比较清单与磁盘实际 PNG 集合 | 重新运行脚本，确保其原子重写 `Contents.json` |
| `CFBundleIconFile` / `CFBundleIconName` 不等于 `AppIcon` | Xcode 配置未设置 `ASSETCATALOG_COMPILER_APPICON_NAME` | 搜索 `project.pbxproj` | 将 Debug 与 Release 配置同步设置为 `AppIcon` |
| `smoke.py` 报告 `AppIcon.icns is missing or empty` | `actool` 未收到有效 `.appiconset` | 检查 `.appiconset` 是否仍包含 `.py/.svg` 等非 PNG 文件 | 保持该目录仅含 `Contents.json` 与 10 个 PNG |
| `smoke.py` 报告 `CFBundleIcon*` 缺失 | 源码 `Info.plist` 手写了与工具冲突的键 | 打开 `Info.plist` | 移除 `CFBundleIcon*`，交由 `actool` 自动生成 |
| 图标边缘出现半透明白边或裁切过紧 | 1024px 图的 bbox 超出 macOS 安全阴影边界 | 查看 `validate_png` 抛出的 `bbox extends outside safe macOS shadow margin (60..964)` | 降低 inset 或调整阴影强度，重新生成 |
| CI 报 `unsupported` 或 `NotOpenSSLWarning` | Pillow/librsvg 二进制不兼容 | 升级 Pillow 与 `rsvg-convert` | 升级到匹配平台 ABI 的版本 |
| 预览接片无法写入 | 默认路径需写权限 | 检查 `DEFAULT_PREVIEW_PATH` 所在目录可写性 | 修改变量指向可写临时目录 |
| 新增 imageset 后运行期拿不到图片 | 未随 `Assets.car` 入包 | 检查 `project.pbxproj` 中 `Resources.BuildPhase` 是否包含 `Assets.xcassets` | 用 Xcode 重新加入，确保构建后 `Assets.car` 中有对应键 |
| `verify-ui-v21.py` 报 reference hash 不匹配 | Trellis manifest 与实际参考图不一致 | 查看 `csv.DictReader` 列与 `png_sha256` | 更新 manifest 或重新发布基准截图 |
| `verify-ui-v21.py` 报 content crop exceeds reference bounds | 视图内容区域超过参考图尺寸 | 查看 `comparison.json` 中对应 screen 行 | 对齐视图尺寸或重新录制参考图 |

**章节来源**
- [generate-app-icon.py:201-299](file://apps/mac-devpilot/scripts/generate-app-icon.py#L201-L299)
- [generate-app-icon.py:300-405](file://apps/mac-devpilot/scripts/generate-app-icon.py#L300-L405)
- [build-app.sh:1-77](file://apps/mac-devpilot/scripts/build-app.sh#L1-L77)
- [verify-ui-v21.py:18-40](file://apps/mac-devpilot/scripts/verify-ui-v21.py#L18-L40)

## 结论

本项目通过“脚本生成 — 资源清单 — Xcode 编译 — 运行期断言”的四段式结构，将 AppIcon 的设计意图（Apple 连续倒角、品牌 D + `>_` 徽章、Light/Dark 双视角）固化为可重复构建、可交叉验签的交付物，同时把菜单栏与首选项界面的配图收敛到 `Assets.xcassets` 内的独立 imageset。

- `generate-app-icon.py` 仍是应用图标设计意图的唯一真源，通过 `ICON_SLOTS` 与 Apple squircle 路径保证尺寸、透明度与安全边距；
- `AppIcon.appiconset/Contents.json` 与 `project.pbxproj` 的 `ASSETCATALOG_COMPILER_APPICON_NAME` 共同决定 `actool` 的输入与键名；`Info.plist` 中不应手工声明 `CFBundleIconFile` / `CFBundleIconName`，应交由构建阶段生成；
- `DevPilotGlider`、`DevPilotNightFlight`、`StillLake` 三个 `idiom: universal` 的 imageset 与 AppIcon 解耦，统一随 `Assets.car` 交付；
- `build-app.sh` 负责 Double-Arch（arm64+x86_64）构建与签名，不做图标拷贝，全部依赖 `Assets.car` 这一运行时载体；
- `smoke.py` 在包维度对 `Info.plist` 元数据与 `AppIcon.icns`/`Assets.car` 的存在性做强校验；`verify-settings-window.py` 与 `verify-ui-v21.py` 分别在首选项窗口与 V2.1 截图画面层面完成运行期验收。

这一结构使得新增尺寸只需扩展 `ICON_SLOTS`，即可联动更新清单、预览页与校验逻辑；而新增 UI 配图只需加入一个新的 imageset，并确保被 Xcode 资源的 `Assets.car` 收录，即可获得跨场景一致的运行期可用性。