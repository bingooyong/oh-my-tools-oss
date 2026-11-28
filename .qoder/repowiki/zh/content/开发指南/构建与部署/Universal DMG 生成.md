# Universal DMG 生成

<cite>
**本文引用的文件**   
- [scripts/build-macos-universal.sh](file://scripts/build-macos-universal.sh)
- [docs/05-release/macos-universal.md](file://docs/05-release/macos-universal.md)
- [docs/05-release/code-signing.md](file://docs/05-release/code-signing.md)
- [docs/05-release/notarization.md](file://docs/05-release/notarization.md)
- [.github/workflows/release.yml](file://.github/workflows/release.yml)
- [.github/workflows/mac-devpilot.yml](file://.github/workflows/mac-devpilot.yml)
- [.github/workflows/mac-devpilot-release.yml](file://.github/workflows/mac-devpilot-release.yml)
- [apps/desktop/src-tauri/tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
- [apps/desktop/src-tauri/Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- [apps/mac-devpilot/scripts/build-app.sh](file://apps/mac-devpilot/scripts/build-app.sh)
- [apps/mac-devpilot/scripts/package-release.py](file://apps/mac-devpilot/scripts/package-release.py)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构](#项目结构)
3. [核心组件](#核心组件)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能与体积特性](#性能与体积特性)
8. [故障排查指南](#故障排查指南)
9. [结论](#结论)
10. [附录：构建命令与 CI 配置](#附录构建命令与-ci-配置)

## 引言
本文件说明仓库中 macOS Universal（通用）应用的打包流程，重点解释以下两个发布面：
- ToolDock：基于 Tauri 2 的桌面应用，通过 `scripts/build-macos-universal.sh` 和 `.github/workflows/release.yml` 构建 arm64 与 x86_64 双架构 Universal DMG。
- Mac DevPilot：原生 Swift 菜单栏应用，通过 `apps/mac-devpilot/scripts/build-app.sh` 与 `package-release.py` 构建并验证 Universal DMG。

Universal 机制的核心是“一个 `.app` 或 `.dmg` 同时包含 Apple Silicon 与 Intel 二进制切片”，由 Rust/Tauri、Xcode 工具链以及 `lipo` 等系统工具协作完成；DMG 则通过 `hdiutil` 创建，并通过 `codesign`、可选的 Apple 公证流程完成签名与分发准备。

## 项目结构
与 Universal DMG 直接相关的代码和脚本主要分布在以下位置：
- `scripts/build-macos-universal.sh`：ToolDock 的本地 Universal 构建入口。
- `.github/workflows/release.yml`：ToolDock 的 GitHub Actions 发布流水线。
- `apps/desktop/src-tauri/tauri.conf.json`、`Cargo.toml`：Tauri 前端与 Rust 后端配置。
- `apps/mac-devpilot/scripts/build-app.sh`：Mac DevPilot 的 Xcode 双架构构建与 ad-hoc 签名脚本。
- `apps/mac-devpilot/scripts/package-release.py`：DMG 创建、挂载校验、架构检查与产物清单生成。
- `.github/workflows/mac-devpilot.yml`、`.github/workflows/mac-devpilot-release.yml`：Mac DevPilot 的测试与发布流水线。
- `docs/05-release/macos-universal.md`、`code-signing.md`、`notarization.md`：官方发布文档。

```mermaid
graph TB
    A["开发者工作站"] --> B["Universal 构建脚本<br/>scripts/build-macos-universal.sh"]
    A --> C["Mac DevPilot 构建脚本<br/>apps/mac-devpilot/scripts/build-app.sh"]
    B --> D["pnpm + Vite 前端构建"]
    B --> E["Rust + Tauri 双架构构建"]
    E --> F["ToolDock.app / ToolDock.dmg"]
    C --> G["Xcode 双架构编译"]
    G --> H["MacDevPilot.app"]
    H --> I["package-release.py<br/>DMG 创建与校验"]
    J[".github/workflows/release.yml"] --> E
    K[".github/workflows/mac-devpilot-release.yml"] --> I
```

**图示来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [apps/mac-devpilot/scripts/build-app.sh:1-42](file://apps/mac-devpilot/scripts/build-app.sh#L1-L42)
- [apps/mac-devpilot/scripts/package-release.py:1-262](file://apps/mac-devpilot/scripts/package-release.py#L1-L262)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [.github/workflows/mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

**章节来源**
- [docs/05-release/macos-universal.md:1-45](file://docs/05-release/macos-universal.md#L1-L45)

## 核心组件
- **ToolDock Universal 构建脚本**：负责安装 pnpm、添加 Rust 目标、构建前端、调用 Tauri 构建 Universal 应用，并使用 `lipo` 与 `file` 输出二进制架构信息。
- **Tauri 配置**：声明产品名称、标识符、前端路径、macOS 最低版本，并在 bundle 阶段启用所有平台目标。
- **Mac DevPilot 构建脚本**：使用 `xcodebuild` 以 `ARCHS=arm64 x86_64` 和 `ONLY_ACTIVE_ARCH=NO` 构建双架构 `.app`，然后对主程序和 Helper 执行 ad-hoc 签名。
- **Mac DevPilot 打包脚本**：校验 App 包结构、可执行文件签名与架构、创建只读 DMG、挂载验证、生成发布溯源 JSON 与 SHA-256 校验文件。
- **GitHub Actions 工作流**：分别在 ToolDock 和 Mac DevPilot 两条流水线中触发 Universal 构建、收集产物、生成 Release。

**章节来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/mac-devpilot/scripts/build-app.sh:1-42](file://apps/mac-devpilot/scripts/build-app.sh#L1-L42)
- [apps/mac-devpilot/scripts/package-release.py:1-262](file://apps/mac-devpilot/scripts/package-release.py#L1-L262)

## 架构总览
Universal DMG 的构建可以理解为一条“前端资源 + 多架构二进制 + 元数据 + DMG 容器”的流水线：

```mermaid
flowchart TD
    Start(["开始构建"]) --> Prepare["准备环境<br/>pnpm/rustup/Xcode"]
    Prepare --> Frontend["构建前端资源<br/>Vite 产出 web/dist"]
    Frontend --> NativeBuild["构建原生二进制<br/>Rust/Tauri 或 Xcode"]
    NativeBuild --> Universal["合并为 Universal 二进制<br/>lipo 或 ARCHS 双架构"]
    Universal --> Sign["代码签名<br/>ad-hoc 或 Developer ID"]
    Sign --> Notarize{"是否需要公证"}
    Notarize -->|需要| SubmitNotary["提交 Apple 公证"]
    Notarize -->|不需要| PackageDMG["创建 DMG<br/>hdiutil UDZO/HFS+"]
    SubmitNotary --> PackageDMG
    PackageDMG --> Verify["校验 DMG、签名、架构、清单"]
    Verify --> Artifact["上传制品与 Release"]
    Artifact --> End(["结束"])
```

**图示来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [apps/mac-devpilot/scripts/build-app.sh:1-42](file://apps/mac-devpilot/scripts/build-app.sh#L1-L42)
- [apps/mac-devpilot/scripts/package-release.py:1-262](file://apps/mac-devpilot/scripts/package-release.py#L1-L262)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [.github/workflows/mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

## 详细组件分析

### ToolDock Universal 构建流程
`scripts/build-macos-universal.sh` 的工作顺序如下：
1. 设置错误快速失败模式并定位仓库根目录。
2. 优先使用 `tooldock-pnpm`，否则回退到全局 `pnpm`；找不到包管理器时退出。
3. 使用 `rustup target add` 确保 `aarch64-apple-darwin` 与 `x86_64-apple-darwin` 目标可用。
4. 执行 `pnpm install` 安装依赖。
5. 使用 Vite 构建前端资源。
6. 调用 Tauri 以 `universal-apple-darwin` 目标构建，并传入空 `beforeBuildCommand` 以避免重复构建。
7. 查找生成的 `.dmg` 与 `ToolDock.app`。
8. 如果存在 `Contents/MacOS/tooldock` 可执行文件，则使用 `lipo -info` 和 `file` 输出其架构信息。

该脚本本身并不直接调用 `lipo` 合并二进制；它依赖 Tauri/Rust 工具链在构建阶段生成 Universal 二进制，脚本主要负责编排、验证与结果输出。

```mermaid
sequenceDiagram
    participant Dev as "开发者"
    participant Script as "build-macos-universal.sh"
    participant Pnpm as "pnpm"
    participant Rust as "rustup/Tauri"
    participant Lipo as "lipo/file"
    
    Dev->>Script: 运行脚本
    Script->>Script: 解析环境变量与 PATH
    Script->>Pnpm: 安装依赖
    Script->>Pnpm: 构建前端 dist
    Script->>Rust: tauri build --target universal-apple-darwin
    Rust-->>Script: 生成 ToolDock.app / .dmg
    Script->>Lipo: lipo -info tooldock
    Script->>Lipo: file tooldock
    Script-->>Dev: 输出产物路径与架构信息
```

**图示来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [.github/workflows/release.yml:33-65](file://.github/workflows/release.yml#L33-L65)

**章节来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [docs/05-release/macos-universal.md:1-45](file://docs/05-release/macos-universal.md#L1-L45)

#### Tauri 与 Rust 在 Universal 中的作用
- `tauri.conf.json` 定义产品名称、标识符、前端构建命令、macOS 最低版本，并启用 bundle 目标。
- `Cargo.toml` 声明 Rust crate、Tauri 插件、Release profile 中的 LTO 与 codegen-units，影响最终二进制的优化与链接行为。
- 工作流中通过 `dtolnay/rust-toolchain@stable` 安装 Rust 工具链，并显式注册 `aarch64-apple-darwin` 与 `x86_64-apple-darwin` 目标，随后执行 `tauri build --target universal-apple-darwin`。

**章节来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [.github/workflows/release.yml:19-65](file://.github/workflows/release.yml#L19-L65)

### Mac DevPilot 双架构构建与 DMG 打包
Mac DevPilot 的构建与打包分为两步：
1. `build-app.sh`：使用 `xcodebuild` 以 `ARCHS=arm64 x86_64` 和 `ONLY_ACTIVE_ARCH=NO` 构建 Debug/Release 双架构 App，并对 Helper 与主 App 执行 ad-hoc 签名。
2. `package-release.py`：校验版本、Bundle Identifier、签名、架构、DMG 内容，并创建只读 DMG。

```mermaid
flowchart TD
    A["输入: MacDevPilot.xcodeproj"] --> B["xcodebuild<br/>ARCHS=arm64 x86_64<br/>ONLY_ACTIVE_ARCH=NO"]
    B --> C["生成 MacDevPilot.app"]
    C --> D["codesign Helper 与 App<br/>ad-hoc"]
    D --> E["package-release.py"]
    E --> F["校验 Info.plist 与版本号"]
    F --> G["校验签名与架构"]
    G --> H["hdiutil 创建 UDZO/HFS+ DMG"]
    H --> I["挂载并校验 payload"]
    I --> J["生成 release-provenance.json 与 SHA256SUMS.txt"]
```

**图示来源**
- [apps/mac-devpilot/scripts/build-app.sh:1-42](file://apps/mac-devpilot/scripts/build-app.sh#L1-L42)
- [apps/mac-devpilot/scripts/package-release.py:1-262](file://apps/mac-devpilot/scripts/package-release.py#L1-L262)

**章节来源**
- [apps/mac-devpilot/scripts/build-app.sh:1-42](file://apps/mac-devpilot/scripts/build-app.sh#L1-L42)
- [apps/mac-devpilot/scripts/package-release.py:1-262](file://apps/mac-devpilot/scripts/package-release.py#L1-L262)

#### package-release.py 的关键校验逻辑
该脚本在打包过程中实现严格的发布门禁：
- 禁止输出目录为符号链接。
- 校验源 Info.plist 与已构建 App 的版本号、构建号、Bundle Identifier。
- 校验 Executables 中的主程序与 Helper 均为 ad-hoc 签名且架构为 `arm64` 与 `x86_64`。
- 使用 `ditto` 复制 App，确保 staged App 与输入 App 一致。
- 将文档复制到 payload，并创建指向 `/Applications` 的 `Applications` 快捷方式。
- 使用 `hdiutil create` 创建 UDZO 格式、HFS+ 文件系统的 DMG。
- 挂载 DMG 后再次校验 payload 内容与签名。
- 生成 `release-provenance.json`，记录产品、版本、源码提交、签名方式、是否公证、可执行文件架构与 SHA-256、payload 列表、DMG 名称与哈希。
- 生成 `SHA256SUMS.txt`，并将受信任资产复制到最终输出目录。

```mermaid
flowchart TD
    Start(["package-release.py 启动"]) --> CheckOutput["检查输出目录"]
    CheckOutput --> ReadInfo["读取 Info.plist 与版本号"]
    ReadInfo --> ValidateVersion{"版本与标识符合法？"}
    ValidateVersion -->|否| Error["报错退出"]
    ValidateVersion -->|是| VerifyBundle["校验 App 签名与架构"]
    VerifyBundle --> SmokeTest["执行 smoke 测试"]
    SmokeTest --> StageApp["ditto 复制 App"]
    StageApp --> CopyDocs["复制文档与快捷方式"]
    CopyDocs --> CreateDMG["hdiutil 创建 DMG"]
    CreateDMG --> MountVerify["挂载并验证 payload"]
    MountVerify --> GenerateProvenance["生成 provenance 与 checksums"]
    GenerateProvenance --> CopyAssets["复制受信任产物"]
    CopyAssets --> End(["PASS"])
```

**图示来源**
- [apps/mac-devpilot/scripts/package-release.py:1-262](file://apps/mac-devpilot/scripts/package-release.py#L1-L262)

**章节来源**
- [apps/mac-devpilot/scripts/package-release.py:1-262](file://apps/mac-devpilot/scripts/package-release.py#L1-L262)

### lipo 的使用与二进制合并
在本仓库中，`lipo` 主要用于“查看 Universal 二进制架构”，而不是作为独立合并工具被脚本直接调用：
- ToolDock 构建脚本在工作流与本地构建中通过 `lipo -info` 检查 `ToolDock.app/Contents/MacOS/tooldock` 是否包含 `x86_64` 与 `arm64`。
- Mac DevPilot 的打包脚本使用 `lipo -archs` 获取可执行文件架构列表，并断言必须等于 `arm64` 与 `x86_64`。
- 实际的双架构合并由底层工具链完成：
  - Tauri 在 `--target universal-apple-darwin` 下构建 Universal 二进制。
  - Xcode 在 `ARCHS=arm64 x86_64` 与 `ONLY_ACTIVE_ARCH=NO` 下构建双架构 App。

这意味着，如果出现架构不匹配问题，应首先检查上游构建步骤是否正确生成了 Universal 二进制，而不是修改 `lipo` 调用。

**章节来源**
- [scripts/build-macos-universal.sh:26-39](file://scripts/build-macos-universal.sh#L26-L39)
- [.github/workflows/release.yml:75-99](file://.github/workflows/release.yml#L75-L99)
- [apps/mac-devpilot/scripts/package-release.py:54-80](file://apps/mac-devpilot/scripts/package-release.py#L54-L80)

### DMG 创建、签名与公证流程
- **创建 DMG**：Mac DevPilot 使用 `hdiutil create`，指定卷名、UDZO 压缩格式、HFS+ 文件系统，并以 payload 目录为源创建 DMG。
- **签名**：
  - ToolDock：文档允许在没有密钥时使用 ad-hoc 或 unsigned 构建；CI 也支持可选的 Apple Developer ID 签名与 Tauri updater 私钥。
  - Mac DevPilot：默认使用 ad-hoc 签名，打包脚本会强制校验签名类型。
- **公证**：
  - 需要 Apple Developer Program 成员身份及 App Store Connect API 或专用密码。
  - 若缺少密钥，可从 CI 产物中发布未签名的 DMG/App，并在发布说明中记录风险。

```mermaid
sequenceDiagram
    participant Builder as "构建器"
    participant Signer as "codesign"
    participant Notary as "Apple Notary Service"
    participant DMG as "hdiutil"
    participant Verifier as "校验脚本"
    
    Builder->>Signer: 对 App 与 Helper 签名
    Signer-->>Builder: 返回签名状态
    alt 需要公证
        Builder->>Notary: 提交 DMG/App 进行公证
        Notary-->>Builder: 返回公证结果
    end
    Builder->>DMG: 创建 UDZO/HFS+ DMG
    DMG-->>Verifier: 提供可挂载镜像
    Verifier->>Verifier: 校验签名、架构、payload、provenance
```

**图示来源**
- [docs/05-release/code-signing.md:1-19](file://docs/05-release/code-signing.md#L1-L19)
- [docs/05-release/notarization.md:1-5](file://docs/05-release/notarization.md#L1-L5)
- [apps/mac-devpilot/scripts/package-release.py:110-262](file://apps/mac-devpilot/scripts/package-release.py#L110-L262)
- [.github/workflows/release.yml:66-116](file://.github/workflows/release.yml#L66-L116)

**章节来源**
- [docs/05-release/code-signing.md:1-19](file://docs/05-release/code-signing.md#L1-L19)
- [docs/05-release/notarization.md:1-5](file://docs/05-release/notarization.md#L1-L5)
- [apps/mac-devpilot/scripts/package-release.py:110-262](file://apps/mac-devpilot/scripts/package-release.py#L110-L262)

### 不同架构下的依赖库与资源处理
- **前端资源**：Vite 构建产物位于 web 目录，被 Tauri 配置引用；资源与 HTML/CSS/JS 通常按架构无关方式打包进 `.app`。
- **Rust 与 Tauri 二进制**：Rust 目标需分别针对 `aarch64-apple-darwin` 与 `x86_64-apple-darwin` 编译，再由 Tauri 合并为 Universal 二进制。
- **原生依赖库**：仓库 Cargo 配置中未引入明显的外部系统依赖库；若未来加入 native dependency，需确保其提供双架构静态库或动态库，并在构建前正确安装对应 SDK 与依赖。
- **Mac DevPilot 资源**：Swift 项目通过 Xcode 构建，Helper 程序同样需要双架构编译并签名。

当前仓库的实现更强调“构建阶段生成双架构二进制”，而非在打包阶段手动拷贝或替换架构相关资源。

**章节来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [scripts/build-macos-universal.sh:12-39](file://scripts/build-macos-universal.sh#L12-L39)
- [apps/mac-devpilot/scripts/build-app.sh:19-42](file://apps/mac-devpilot/scripts/build-app.sh#L19-L42)

## 依赖关系分析
Universal DMG 构建依赖多个层次的工具与配置：

```mermaid
graph LR
    PNPM["pnpm"] --> Vite["Vite 前端构建"]
    Rustup["rustup"] --> Targets["Apple 双架构目标"]
    Targets --> Tauri["Tauri 构建"]
    Tauri --> App["ToolDock.app"]
    App --> DMG1["ToolDock.dmg"]
    Xcode["Xcode / xcodebuild"] --> SwiftApp["MacDevPilot.app"]
    SwiftApp --> Package["package-release.py"]
    Package --> DMG2["MacDevPilot.dmg"]
    Codesign["codesign"] --> DMG1
    Codesign --> DMG2
    Lipo["lipo"] --> Verify["架构校验"]
    HDI["hdiutil"] --> DMG2
```

**图示来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [apps/mac-devpilot/scripts/build-app.sh:1-42](file://apps/mac-devpilot/scripts/build-app.sh#L1-L42)
- [apps/mac-devpilot/scripts/package-release.py:1-262](file://apps/mac-devpilot/scripts/package-release.py#L1-L262)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

**章节来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [apps/mac-devpilot/scripts/package-release.py:1-262](file://apps/mac-devpilot/scripts/package-release.py#L1-L262)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

## 性能与体积特性
- **并行构建**：仓库没有显式并行执行 arm64 与 x86_64 两个 `cargo build` 或 `xcodebuild` 任务；并行性主要来自 Tauri/Rust 或 Xcode 内部的编译任务。
- **链接优化**：Tauri Rust 项目启用 LTO 与较少 codegen-units，有助于减少二进制体积并提升运行期性能，但可能增加单次构建时间。
- **Universal 体积**：Universal 二进制同时包含两份 CPU 指令集，因此比单架构二进制更大；这是换取“一次分发、两类硬件”运行的必要代价。
- **DMG 压缩**：Mac DevPilot 使用 UDZO 压缩，有利于减小下载体积；同时要求 HFS+ 文件系统以便 macOS 挂载体验。

[本节为通用性能讨论，不直接分析具体代码行]

## 故障排查指南

### 常见问题一：架构不匹配
**现象**
- `lipo -info` 只显示 `arm64` 或 `x86_64` 之一。
- 打包脚本报出架构列表不是 `arm64` 与 `x86_64`。

**原因**
- Rust 未安装对应 Apple 目标。
- Tauri 未使用 `universal-apple-darwin`。
- Xcode 构建时 `ONLY_ACTIVE_ARCH=YES` 或未设置 `ARCHS=arm64 x86_64`。

**解决步骤**
1. 确认 rustup 已添加 `aarch64-apple-darwin` 与 `x86_64-apple-darwin`。
2. 确认 Tauri 构建命令包含 `--target universal-apple-darwin`。
3. 确认 Xcode 构建命令包含 `ARCHS=arm64 x86_64` 与 `ONLY_ACTIVE_ARCH=NO`。
4. 重新构建后再次运行 `lipo -info` 或 `lipo -archs`。

**章节来源**
- [scripts/build-macos-universal.sh:16-18](file://scripts/build-macos-universal.sh#L16-L18)
- [scripts/build-macos-universal.sh:26-39](file://scripts/build-macos-universal.sh#L26-L39)
- [apps/mac-devpilot/scripts/build-app.sh:27-34](file://apps/mac-devpilot/scripts/build-app.sh#L27-L34)
- [apps/mac-devpilot/scripts/package-release.py:66-78](file://apps/mac-devpilot/scripts/package-release.py#L66-L78)

### 常见问题二：符号链接超出 App 包
**现象**
- 打包脚本抛出“App contains a symlink outside its bundle”。

**原因**
- App 内部存在指向包外绝对路径或其他目录的符号链接。
- 发布安全策略要求 DMG 内的符号链接只能指向 App 包内部。

**解决步骤**
1. 检查 App 内符号链接目标是否为绝对路径。
2. 将外部依赖改为内置文件或相对路径。
3. 避免在 CI 中意外将临时目录或用户目录链接进 App。

**章节来源**
- [apps/mac-devpilot/scripts/package-release.py:31-53](file://apps/mac-devpilot/scripts/package-release.py#L31-L53)

### 常见问题三：签名不符合预期
**现象**
- 打包脚本提示签名不是 ad-hoc。
- 用户首次打开时提示未签名或未公证。

**原因**
- 构建时未正确设置 `CODE_SIGNING_ALLOWED` 或 signing identity。
- CI 缺少 Apple Developer ID 证书与公证密钥。

**解决步骤**
1. 本地开发可使用 ad-hoc 签名。
2. 正式发布需配置 `APPLE_CERTIFICATE`、`APPLE_SIGNING_IDENTITY` 等密钥。
3. 如需 Gatekeeper 放行，应执行 Apple 公证流程。
4. 若确实无法公证，应在发布说明中明确风险。

**章节来源**
- [docs/05-release/code-signing.md:1-19](file://docs/05-release/code-signing.md#L1-L19)
- [docs/05-release/notarization.md:1-5](file://docs/05-release/notarization.md#L1-L5)
- [apps/mac-devpilot/scripts/build-app.sh:35-42](file://apps/mac-devpilot/scripts/build-app.sh#L35-L42)
- [apps/mac-devpilot/scripts/package-release.py:54-64](file://apps/mac-devpilot/scripts/package-release.py#L54-L64)

### 常见问题四：DMG 挂载后内容不一致
**现象**
- 校验脚本报告 mounted payload 与 staging payload 不一致。
- DMG 中包含未预期的隐藏文件或多余文件。

**原因**
- payload 目录中存在额外文件。
- 文档复制或快捷方式写入过程出现问题。
- DMG 挂载点权限或文件系统差异导致比较异常。

**解决步骤**
1. 清理 staging 目录并重新运行打包脚本。
2. 检查 `package-release.py` 中复制文档与创建 `Applications` 符号链接的逻辑。
3. 确认 DMG 使用 UDZO 与 HFS+ 格式。
4. 检查 CI 是否保留了旧产物或污染了输出目录。

**章节来源**
- [apps/mac-devpilot/scripts/package-release.py:110-200](file://apps/mac-devpilot/scripts/package-release.py#L110-L200)
- [apps/mac-devpilot/scripts/package-release.py:201-262](file://apps/mac-devpilot/scripts/package-release.py#L201-L262)

### 常见问题五：CI 中 Universal 构建失败
**现象**
- GitHub Actions 中 Tauri 构建失败或找不到 Rust 目标。
- Mac DevPilot 构建阶段因缺少工具链或 Node 环境失败。

**解决步骤**
1. 确认 ToolDock 流水线使用 `macos-14` 并安装 Rust 双架构目标。
2. 确认 Mac DevPilot 流水线使用 `macos-15` 并安装 tmux、node 等工具。
3. 检查 secrets 是否配置完整，尤其是签名与公证所需密钥。
4. 将构建日志与 evidence artifact 下载到本地排查。

**章节来源**
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [.github/workflows/mac-devpilot.yml:1-47](file://.github/workflows/mac-devpilot.yml#L1-L47)
- [.github/workflows/mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)

## 结论
本仓库的 Universal DMG 构建围绕两条清晰路径展开：
- ToolDock 通过 Tauri 2 的 `universal-apple-darwin` 目标，将 Rust 与前端资源打包为双架构应用。
- Mac DevPilot 通过 Xcode 的 `ARCHS=arm64 x86_64` 构建原生双架构应用，并由 Python 打包脚本完成严格校验与 DMG 封装。

两者的共同点是：
- 都依赖系统级工具链（Rust、Xcode、`codesign`、`lipo`、`hdiutil`）。
- 都在构建完成后进行架构与签名校验。
- 都支持在无密钥情况下生成 ad-hoc 或 unsigned 产物，并在正式发布时可选择 Developer ID 签名与 Apple 公证。

对于团队维护者，建议：
- 保持 Rust 目标与 Tauri 构建目标一致。
- 保持 Xcode 构建参数为双架构。
- 将签名与公证密钥纳入 CI secrets 管理。
- 在发布说明中明确签名状态、最低 macOS 版本与已知限制。

[本节为总结性内容，不直接分析具体代码行]

## 附录：构建命令与 CI 配置

### 本地构建命令
- ToolDock：
  - 运行 Universal 构建脚本。
  - 或使用 pnpm 命令（如项目顶层脚本存在）。
- Mac DevPilot：
  - 使用 `build-app.sh` 构建 Debug 或 Release 双架构 App。
  - 使用 `package-release.py` 生成 DMG 与发布产物。

**章节来源**
- [docs/05-release/macos-universal.md:10-45](file://docs/05-release/macos-universal.md#L10-L45)
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [apps/mac-devpilot/scripts/build-app.sh:1-42](file://apps/mac-devpilot/scripts/build-app.sh#L1-L42)
- [apps/mac-devpilot/scripts/package-release.py:180-262](file://apps/mac-devpilot/scripts/package-release.py#L180-L262)

### GitHub Actions 集成要点
- ToolDock：
  - 在 `v*` 标签推送时触发。
  - 安装 pnpm、Node、Rust 工具链与双架构目标。
  - 执行 Tauri Universal 构建。
  - 收集 DMG、zip 与 `ARCH.txt`。
  - 生成 SHA-256SUMS 并发布 GitHub Release。
- Mac DevPilot：
  - PR 与 main 分支更新时执行 native scaffold 与架构构建验证。
  - 发布流水线校验 tag、版本、commit 与 source tree clean state。
  - 构建 Universal Release 并打包 DMG。
  - 上传 verified assets 与 verification evidence。
  - 在 Ubuntu runner 上发布 draft Release，并校验资产集合。

**章节来源**
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [.github/workflows/mac-devpilot.yml:1-47](file://.github/workflows/mac-devpilot.yml#L1-L47)
- [.github/workflows/mac-devpilot-release.yml:1-162](file://.github/workflows/mac-devpilot-release.yml#L1-L162)