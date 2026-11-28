# Universal 应用构建

<cite>
**本文引用的文件**   
- [scripts/build-macos-universal.sh](file://scripts/build-macos-universal.sh)
- [docs/05-release/macos-universal.md](file://docs/05-release/macos-universal.md)
- [apps/desktop/src-tauri/Cargo.toml](file://apps/desktop/src-tauri/Cargo.toml)
- [apps/desktop/src-tauri/tauri.conf.json](file://apps/desktop/src-tauri/tauri.conf.json)
- [apps/desktop/src-tauri/build.rs](file://apps/desktop/src-tauri/build.rs)
- [.github/workflows/release.yml](file://.github/workflows/release.yml)
- [.github/workflows/ci.yml](file://.github/workflows/ci.yml)
- [.github/workflows/mac-devpilot.yml](file://.github/workflows/mac-devpilot.yml)
- [package.json](file://package.json)
- [README.md](file://README.md)
</cite>

## 目录
1. [引言](#引言)
2. [项目结构与通用构建入口](#项目结构与通用构建入口)
3. [核心组件与职责](#核心组件与职责)
4. [架构总览](#架构总览)
5. [详细组件分析](#详细组件分析)
6. [依赖关系分析](#依赖关系分析)
7. [性能考量与优化](#性能考量与优化)
8. [产物验证与二进制分析](#产物验证与二进制分析)
9. [常见问题排查](#常见问题排查)
10. [结论](#结论)

## 引言
本文面向需要在 macOS 上构建同时支持 Apple Silicon（arm64）和 Intel（x86_64）的 oh-my-tools / ToolDock 通用应用的开发者。文档围绕 Tauri 2、Rust target triple、`universal-apple-darwin` 目标以及 `lipo` 产物校验展开，覆盖本地构建、CI 构建、产物验证、跨平台注意事项、性能差异和优化建议。

## 项目结构与通用构建入口
本仓库采用 monorepo 布局：Web 前端位于 `apps/web`，Tauri 桌面壳位于 `apps/desktop/src-tauri`，通用构建脚本位于 `scripts/build-macos-universal.sh`，发布说明位于 `docs/05-release/macos-universal.md`，CI 构建定义在 `.github/workflows/release.yml`。

```mermaid
graph TB
    Root["仓库根目录"] --> Scripts["scripts/build-macos-universal.sh"]
    Root --> Docs["docs/05-release/macos-universal.md"]
    Root --> Desktop["apps/desktop/src-tauri"]
    Root --> Web["apps/web"]
    Root --> CI[".github/workflows/release.yml"]
    Root --> Pkg["package.json"]
    Root --> Readme["README.md"]

    Desktop --> Cargo["Cargo.toml"]
    Desktop --> TauriConf["tauri.conf.json"]
    Desktop --> BuildRs["build.rs"]

    CI --> ReleaseJob["macOS 通用构建任务"]
    Scripts --> PNPM["pnpm 工作区命令"]
    Scripts --> Rustup["rustup 目标安装"]
    Scripts --> TauriBuild["tauri build --target universal-apple-darwin"]
    Scripts --> Lipo["lipo 产物检查"]
```

**图示来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [docs/05-release/macos-universal.md:1-45](file://docs/05-release/macos-universal.md#L1-L45)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [package.json:31-31](file://package.json#L31-L31)
- [README.md:1-117](file://README.md#L1-L117)

**章节来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [docs/05-release/macos-universal.md:1-45](file://docs/05-release/macos-universal.md#L1-L45)
- [package.json:31-31](file://package.json#L31-L31)
- [README.md:1-117](file://README.md#L1-L117)

## 核心组件与职责
- 通用构建脚本：负责准备 Rust target、安装依赖、构建前端、执行 Tauri 通用构建，并输出可执行文件路径及基础架构信息。
- Tauri 配置：声明产品名、标识符、最小系统版本、图标、安全策略和打包目标。
- Rust 包配置：定义 Tauri 2 依赖、静态库与动态库 crate 类型、发布优化选项。
- CI 发布流程：在 macOS 环境安装双 target、构建通用应用、收集产物、生成摘要并上传 GitHub Release。
- 文档与说明：提供本地构建命令、产物路径、验证方法和非目标平台说明。

**章节来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)
- [docs/05-release/macos-universal.md:1-45](file://docs/05-release/macos-universal.md#L1-L45)

## 架构总览
通用构建过程由脚本驱动，串联 Node.js/pnpm、Vite、Rust toolchain 和 Tauri bundler，最终产出包含两个 CPU 架构切片的双架构 `.app` 与 `.dmg`。

```mermaid
sequenceDiagram
    participant Dev as "开发者"
    participant Script as "通用构建脚本"
    participant PNPM as "pnpm"
    participant Vite as "Vite 前端构建"
    participant Rust as "Rust toolchain"
    participant Tauri as "Tauri 构建器"
    participant Lipo as "lipo"
    participant Artifacts as "构建产物"

    Dev->>Script: 执行通用构建脚本
    Script->>Rust: 添加 arm64 与 x86_64 目标
    Script->>PNPM: 安装工作区依赖
    PNPM-->>Script: 依赖就绪
    Script->>PNPM: 构建 Web 前端
    PNPM->>Vite: 生产构建
    Vite-->>PNPM: 输出 dist
    Script->>Tauri: tauri build --target universal-apple-darwin
    Tauri->>Rust: 编译 aarch64 + x86_64
    Tauri-->>Artifacts: 生成 .app 与 .dmg
    Script->>Lipo: 检查二进制架构
    Lipo-->>Dev: 输出架构信息
```

**图示来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

## 详细组件分析

### 通用构建脚本
该脚本是本地通用构建的主入口，按顺序完成以下工作：
1. 设置 PATH，优先使用 `tooldock-pnpm`，否则回退到系统 `pnpm`。
2. 通过 `rustup target add` 确保 `aarch64-apple-darwin` 与 `x86_64-apple-darwin` 目标可用。
3. 安装 pnpm workspace 依赖。
4. 调用前端项目的 Vite 构建。
5. 调用 Tauri 以 `universal-apple-darwin` 目标进行构建，并通过命令行配置覆盖 `beforeBuildCommand`，避免重复构建前端。
6. 查找并打印 bundle 产物路径。
7. 若主程序存在，则用 `lipo -info` 和 `file` 展示架构信息。

```mermaid
flowchart TD
    Start(["开始"]) --> PathSetup["设置 PATH<br/>选择 pnpm 或 tooldock-pnpm"]
    PathSetup --> AddTargets["rustup target add<br/>aarch64-apple-darwin x86_64-apple-darwin"]
    AddTargets --> InstallDeps["pnpm install"]
    InstallDeps --> FrontendBuild["pnpm exec vite build"]
    FrontendBuild --> TauriUniversal["tauri build<br/>--target universal-apple-darwin"]
    TauriUniversal --> FindArtifacts["查找 .app 与 .dmg"]
    FindArtifacts --> CheckBinary{"二进制是否存在？"}
    CheckBinary -->|是| LipoInfo["lipo -info 检查架构"]
    LipoInfo --> Done(["结束"])
    CheckBinary -->|否| Done
```

**图示来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)

**章节来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)

### Tauri 配置与 Rust 包
- `tauri.conf.json` 定义产品名称、版本号、标识符、开发服务器端口、前端资源路径、窗口参数、内容安全策略、图标列表以及 macOS 最低系统版本。
- `Cargo.toml` 声明 Rust 版本、Tauri 2 相关插件依赖、serde 序列化依赖，并在 release profile 中启用 LTO、减少 codegen-units 以提升优化效果。
- `build.rs` 委托给 `tauri_build::build()`，用于处理 Tauri 构建期代码生成。

```mermaid
classDiagram
    class TauriConfig {
        +productName
        +version
        +identifier
        +build.beforeDevCommand
        +build.devUrl
        +build.frontendDist
        +bundle.macOS.minimumSystemVersion
        +security.csp
    }

    class CargoPackage {
        +name
        +version
        +edition
        +rustVersion
        +dependencies.tauri
        +profile.release.lto
        +profile.release.codegenUnites
    }

    class BuildScript {
        +main()
    }

    TauriConfig <.. CargoPackage : "共同决定桌面应用行为"
    BuildScript --> TauriConfig : "读取配置"
```

**图示来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)

**章节来源**
- [apps/desktop/src-tauri/tauri.conf.json:1-41](file://apps/desktop/src-tauri/tauri.conf.json#L1-L41)
- [apps/desktop/src-tauri/Cargo.toml:1-28](file://apps/desktop/src-tauri/Cargo.toml#L1-L28)
- [apps/desktop/src-tauri/build.rs:1-3](file://apps/desktop/src-tauri/build.rs#L1-L3)

### CI 发布流程
CI 发布工作流在 `macos-14` 上执行，关键步骤包括：
- 安装 pnpm 与 Node.js。
- 使用 `dtolnay/rust-toolchain@stable` 并显式指定 `targets: aarch64-apple-darwin,x86_64-apple-darwin`。
- 构建 Web 前端。
- 执行 `tauri build --target universal-apple-darwin --ci`，并根据环境变量决定是否签名与公证。
- 收集 `.dmg`、`.tar.gz`、`.zip` 等产物，并对 `ToolDock.app/Contents/MacOS/tooldock` 执行 `lipo -info` 和 `file`，写入 `ARCH.txt`。
- 计算 SHA256 摘要并上传 GitHub Release。

```mermaid
flowchart TD
    Trigger["触发条件：推送标签 v* 或手动触发"] --> Setup["安装 pnpm、Node.js、Rust toolchain<br/>并注册双 target"]
    Setup --> InstallDeps["pnpm install"]
    InstallDeps --> WebBuild["vite build"]
    WebBuild --> TauriBuild["tauri build --target universal-apple-darwin"]
    TauriBuild --> Collect["收集 .dmg/.tar.gz/.zip 与 .app.zip"]
    Collect --> Verify["lipo -info + file 记录架构"]
    Verify --> Sum["生成 SHA256SUMS.txt"]
    Sum --> Publish["创建 GitHub Release"]
```

**图示来源**
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

**章节来源**
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

### 通用构建命令与工作区入口
根 `package.json` 暴露了 `desktop:build:universal` 命令，内部调用 `pnpm --filter @tooldock/desktop build:universal`。README 也明确说明可通过脚本或该命令构建通用 macOS 应用。

**章节来源**
- [package.json:31-31](file://package.json#L31-L31)
- [README.md:1-117](file://README.md#L1-L117)

## 依赖关系分析
通用构建依赖链如下：

```mermaid
graph LR
    Script["通用构建脚本"] --> PNPM["pnpm"]
    Script --> Rustup["rustup"]
    Script --> Tauri["tauri-cli"]
    PNPM --> Vite["vite"]
    Tauri --> Rustc["rustc + cargo"]
    Tauri --> Lipo["lipo"]
    Tauri --> Bundle[".app/.dmg"]
```

**图示来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

**章节来源**
- [scripts/build-macos-universal.sh:1-39](file://scripts/build-macos-universal.sh#L1-L39)
- [.github/workflows/release.yml:1-116](file://.github/workflows/release.yml#L1-L116)

## 性能考量与优化
- **Rust 发布优化**：Cargo release profile 已启用 LTO 并将 `codegen-units` 设为 1，有助于减小体积并提升运行期性能；这会增加单次编译时间，适合发布构建而非频繁迭代。
- **前端构建缓存**：脚本先执行一次 Vite 构建，再通过 Tauri 构建时传入空 `beforeBuildCommand`，避免重复构建。本地开发时可复用此模式以减少构建时间。
- **多架构编译成本**：`universal-apple-darwin` 会分别编译 arm64 与 x86_64 两个 slice，因此编译时间和产物体积都会显著增加。CI 应启用工具链缓存和依赖缓存。
- **内存压力**：双架构 Rust 编译、前端构建和 Tauri bundling 可能在高负载下占用大量内存；建议在独立构建环境中执行完整通用构建，或适当限制并发任务。
- **平台差异**：Apple Silicon 通常具备更高能效和更强单核性能；Intel Mac 仍可运行通用应用，但相同代码路径的性能表现取决于硬件能力。测试时应覆盖两种架构的真实用例。

[本节为通用指导，不直接分析具体文件]

## 产物验证与二进制分析
通用构建成功后，应验证 `.app` 内主二进制是否确实包含两个架构切片。

推荐验证步骤：
1. 定位产物路径：
   - 本地：`apps/desktop/src-tauri/target/universal-apple-darwin/release/bundle/macos/ToolDock.app`
   - CI：同一路径或由脚本收集到的 `dist-release/ToolDock.app.zip`。
2. 检查二进制架构：
   - 使用 `lipo -info` 查看 `ToolDock.app/Contents/MacOS/tooldock` 的架构列表，预期包含 `x86_64` 与 `arm64`。
   - 使用 `file` 命令确认二进制类型为 macOS 可执行文件，并显示架构信息。
3. 运行验证：
   - 在 Apple Silicon Mac 上启动，确认使用原生 arm64 二进制。
   - 在 Intel Mac 上启动，确认使用原生 x86_64 二进制。
   - 可在 Rosetta 环境下运行，观察兼容性行为。

```mermaid
flowchart TD
    Locate["定位 ToolDock.app"] --> Binary["读取 Contents/MacOS/tooldock"]
    Binary --> LipoCheck["lipo -info"]
    LipoCheck --> HasBoth{"包含 x86_64 与 arm64？"}
    HasBoth -->|是| RunTest["在不同 Mac 架构上运行"]
    HasBoth -->|否| FixTarget["检查 rustup targets 与构建命令"]
    RunTest --> Report["记录测试结果"]
    FixTarget --> Rebuild["重新执行通用构建"]
```

**图示来源**
- [scripts/build-macos-universal.sh:28-39](file://scripts/build-macos-universal.sh#L28-L39)
- [docs/05-release/macos-universal.md:23-45](file://docs/05-release/macos-universal.md#L23-L45)
- [.github/workflows/release.yml:62-95](file://.github/workflows/release.yml#L62-L95)

**章节来源**
- [scripts/build-macos-universal.sh:28-39](file://scripts/build-macos-universal.sh#L28-L39)
- [docs/05-release/macos-universal.md:23-45](file://docs/05-release/macos-universal.md#L23-L45)
- [.github/workflows/release.yml:62-95](file://.github/workflows/release.yml#L62-L95)

## 常见问题排查

### 目标平台缺失
- 现象：构建时报找不到 `aarch64-apple-darwin` 或 `x86_64-apple-darwin`。
- 原因：未执行 `rustup target add` 或目标安装失败。
- 解决：
  - 本地：先执行 `rustup target add aarch64-apple-darwin x86_64-apple-darwin`，再运行通用构建脚本。
  - CI：确保 `dtolnay/rust-toolchain@stable` 配置中包含 `targets: aarch64-apple-darwin,x86_64-apple-darwin`。

**章节来源**
- [scripts/build-macos-universal.sh:12-16](file://scripts/build-macos-universal.sh#L12-L16)
- [.github/workflows/release.yml:19-24](file://.github/workflows/release.yml#L19-L24)

### pnpm 或 Node 环境问题
- 现象：脚本提示找不到 pnpm，或前端依赖安装失败。
- 原因：PATH 中未包含正确 pnpm 路径，或 Corepack 下载缓慢。
- 解决：
  - 使用 `tooldock-pnpm` 或系统 `pnpm`。
  - 如 Corepack 卡住，可使用独立安装的 pnpm 二进制。
  - CI 已通过 `pnpm/action-setup@v4` 固定版本，本地可参考该方式。

**章节来源**
- [scripts/build-macos-universal.sh:6-15](file://scripts/build-macos-universal.sh#L6-L15)
- [README.md:79-117](file://README.md#L79-L117)

### 前端构建重复或阻塞
- 现象：Tauri 构建再次触发前端构建，导致耗时翻倍。
- 原因：默认 `beforeBuildCommand` 会执行 Vite 构建。
- 解决：
  - 通用构建脚本通过命令行配置将 `beforeBuildCommand` 置空，避免重复构建。
  - 本地也可先手动执行 `pnpm --filter it-tools exec vite build`，再以空命令方式调用 Tauri。

**章节来源**
- [scripts/build-macos-universal.sh:20-27](file://scripts/build-macos-universal.sh#L20-L27)
- [apps/desktop/src-tauri/tauri.conf.json:5-11](file://apps/desktop/src-tauri/tauri.conf.json#L5-L11)

### 构建产物不包含双架构
- 现象：`lipo -info` 只显示一个架构。
- 原因：
  - 使用了普通 `tauri build` 而非 `--target universal-apple-darwin`。
  - 只构建了某一架构的目标。
- 解决：
  - 始终使用 `tauri build --target universal-apple-darwin`。
  - 确保 Rust toolchain 已安装双 target。
  - 在 CI 中检查 `ARCH.txt` 与 `lipo -info` 输出。

**章节来源**
- [scripts/build-macos-universal.sh:24-39](file://scripts/build-macos-universal.sh#L24-L39)
- [.github/workflows/release.yml:33-45](file://.github/workflows/release.yml#L33-L45)
- [.github/workflows/release.yml:62-95](file://.github/workflows/release.yml#L62-L95)

### 内存不足或构建中断
- 现象：Rust 或 Tauri 构建过程中出现 OOM 或被系统终止。
- 原因：同时编译多个架构、链接大型静态库或前端构建占用过多内存。
- 解决：
  - 在独立构建机或 CI 中执行完整通用构建。
  - 关闭其他高内存进程。
  - 利用 CI 缓存减少重复下载和编译开销。
  - 如需调试，可暂时切换到单一架构构建以缩小问题范围。

[本节为通用指导，结合仓库现有构建逻辑进行分析]

### 签名与公证相关问题
- 现象：首次运行提示“无法打开”，或在 App Store Connect 流程失败。
- 原因：缺少 Developer ID 证书、App Store Connect API 凭据或环境变量未配置。
- 解决：
  - 本地无签名时，可构建 ad-hoc 或未签名版本用于测试。
  - CI 中配置 `TAURI_SIGNING_PRIVATE_KEY`、`APPLE_CERTIFICATE`、`APPLE_SIGNING_IDENTITY`、`APPLE_ID`、`APPLE_PASSWORD`、`APPLE_TEAM_ID` 等密钥。
  - 无密钥时，CI 仍应成功，但产物为未签名版本，需在发布说明中注明。

**章节来源**
- [docs/05-release/code-signing.md:1-19](file://docs/05-release/code-signing.md#L1-L19)
- [docs/05-release/notarization.md:1-5](file://docs/05-release/notarization.md#L1-L5)
- [.github/workflows/release.yml:33-45](file://.github/workflows/release.yml#L33-L45)

## 结论
oh-my-tools 的 ToolDock 桌面应用通过 `rustup target add`、Tauri 的 `universal-apple-darwin` 目标和 `lipo` 产物检查，实现了在同一 macOS 应用中同时支持 Apple Silicon 与 Intel 架构。本地构建推荐使用 `scripts/build-macos-universal.sh` 或 `pnpm desktop:build:universal`，CI 则在 `macos-14` 上执行完整通用构建并上传产物。构建时应关注目标平台完整性、前端构建去重、内存占用、签名与公证流程，并通过 `lipo -info` 和实际运行验证双架构可用性。