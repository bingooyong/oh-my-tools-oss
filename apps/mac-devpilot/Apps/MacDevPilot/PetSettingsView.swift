import AppKit
import DevPilotPetCore
import DevPilotPetUI
import SwiftUI
import UniformTypeIdentifiers

/// Native macOS Settings pane for the standalone desktop pet & open-source pet marketplace.
///
/// The pane is a pure projection of `PetStageCoordinator` and `PetMarketController`:
/// - Zero network activity until the user explicitly opens the "宠物市场" tab or clicks Refresh/Install.
/// - Every preference edit writes back through `PetStageCoordinator`.
/// - Every imported/downloaded pack is pixel-only (cannot alter speech templates or click behavior).
struct PetSettingsView: View {
  @ObservedObject var stage: PetStageCoordinator
  @ObservedObject var market: PetMarketController
  @State private var previewPhase: PetPhase = .idle
  @State private var importErrorMessage: String?
  @State private var isDropTargeted = false
  @State private var didCopyRadarCommand = false

  private static let previewPhases: [(String, PetPhase)] = [
    ("待机", .idle),
    ("工作中", .working),
    ("待确认", .needsApproval),
    ("拦截密钥", .secretBlocked),
    ("异常", .errorUnhealthy),
    ("休息预警", .breakWarning),
    ("睡眠", .sleeping),
  ]

  @Environment(\.devPilotPalette) private var palette
  @Environment(\.devPilotDesign) private var design
  @Environment(\.devPilotSettingsGutter) private var settingsGutter

  var body: some View {
    ScrollViewReader { reader in
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          pageHeading
          overview {
            withAnimation(design.reduceMotion ? nil : .easeInOut(duration: 0.18)) {
              reader.scrollTo("devpilot.settings.pet.library", anchor: .top)
            }
          }
          .padding(.top, 20)
          packAndMarketCard.id("devpilot.settings.pet.library")
          preferencesCard
          radarCard
          recoveryCard
        }
        .frame(maxWidth: 996, alignment: .leading)
        .padding(.horizontal, settingsGutter)
        .padding(.top, 33)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .foregroundStyle(palette.text)
    .accessibilityIdentifier("devpilot.settings.pet")
  }

  private var pageHeading: some View {
    HStack(spacing: 16) {
      Image(systemName: "pawprint")
        .font(.system(size: 26, weight: .medium))
        .frame(width: 54, height: 54)
        .foregroundStyle(.white)
        .background(
          LinearGradient(
            colors: [.purple.opacity(0.75), .purple], startPoint: .topLeading,
            endPoint: .bottomTrailing),
          in: RoundedRectangle(cornerRadius: 14)
        )
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 5) {
        Text("桌宠").font(.system(size: 28, weight: .semibold)).accessibilityAddTraits(.isHeader)
        Text("调整桌面助手的显示和提醒。")
          .font(.system(size: 13)).foregroundStyle(palette.muted)
      }
      Spacer()
    }
  }

  private func overview(openLibrary: @escaping () -> Void) -> some View {
    ViewThatFits(in: .horizontal) {
      HStack(alignment: .top, spacing: 26) {
        displayCard(openLibrary: openLibrary).frame(minWidth: 365, maxWidth: .infinity)
        previewCard(openLibrary: openLibrary).frame(width: 356)
      }
      VStack(alignment: .leading, spacing: 24) {
        displayCard(openLibrary: openLibrary)
        previewCard(openLibrary: openLibrary)
      }
    }
  }

  private func displayCard(openLibrary: @escaping () -> Void) -> some View {
    paneGroup("桌面助手") {
      VStack(spacing: 0) {
        overviewRow("显示桌宠", subtitle: "在桌面显示助手。", symbol: "pawprint") {
          Toggle("启用桌面宠物", isOn: preferenceBinding(\.enabled))
            .labelsHidden().toggleStyle(.switch)
            .accessibilityIdentifier("devpilot.settings.pet.enabled")
        }
        Divider()
        overviewRow("显示比例", subtitle: "调整桌宠在桌面上的大小。", symbol: "arrow.up.left.and.arrow.down.right")
        {
          Picker("缩放比例", selection: preferenceBinding(\.scale)) {
            Text("2×").tag(2)
            Text("3×").tag(3)
            Text("4×").tag(4)
          }
          .labelsHidden().pickerStyle(.menu).frame(width: 130)
          .accessibilityIdentifier("devpilot.settings.pet.scale")
        }
        Divider()
        overviewRow("静音（仅角标）", subtitle: "关闭气泡提醒，保留状态角标。", symbol: "speaker.slash") {
          Toggle("静音（仅角标）", isOn: preferenceBinding(\.muted))
            .labelsHidden().toggleStyle(.switch)
            .accessibilityIdentifier("devpilot.settings.pet.muted")
        }
        Divider()
        overviewRow("全屏自动隐藏", subtitle: "全屏使用其他应用时隐藏桌宠。", symbol: "display") {
          Toggle("全屏自动隐藏", isOn: preferenceBinding(\.hideInFullscreen))
            .labelsHidden().toggleStyle(.switch)
            .accessibilityIdentifier("devpilot.settings.pet.hideInFullscreen")
        }
        Divider()
        Button(action: openLibrary) {
          overviewRow("界面皮肤", subtitle: "查看已安装的角色和皮肤。", symbol: "paintpalette") {
            Image(systemName: "chevron.right").foregroundStyle(palette.muted).accessibilityHidden(
              true)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("devpilot.settings.pet.openLibrary")
      }
      .padding(.horizontal, 22)
      .padding(.vertical, 1)
    }
  }

  private func previewCard(openLibrary: @escaping () -> Void) -> some View {
    paneGroup("桌宠外观") {
      VStack(spacing: 16) {
        ZStack {
          Circle().fill(palette.primary.opacity(0.12)).frame(width: 184, height: 184)
            .accessibilityHidden(true)
          livePreview(animated: false).accessibilityHidden(true)
        }
        Spacer(minLength: 0)
        Text(stage.activePack?.displayName ?? "桌面助手")
          .font(.system(size: 19, weight: .semibold))
          .lineLimit(1)
        phaseBadge
        Button(action: openLibrary) {
          Label("查看外观", systemImage: "arrow.up.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 200, height: 38)
            .background(palette.primary, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .padding(.top, 18)
      }
      .frame(maxWidth: .infinity)
      .frame(minHeight: 364)
      .padding(.horizontal, 24)
      .padding(.top, 42)
      .padding(.bottom, 49)
    }
  }

  private var animationPreview: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("状态预览").font(.system(size: 13, weight: .semibold))
      Text("选择状态可预览当前角色的动画与气泡。")
        .font(.caption).foregroundStyle(palette.muted)
        .fixedSize(horizontal: false, vertical: true)
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
        ForEach(Self.previewPhases, id: \.1) { title, phase in
          Button(title) { previewPhase = phase }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .background(
              previewPhase == phase ? palette.selection : Color.clear,
              in: RoundedRectangle(cornerRadius: 6)
            )
            .accessibilityIdentifier("devpilot.settings.pet.preview.\(phase.rawValue)")
        }
      }
    }
  }

  private func paneGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content)
    -> some View
  {
    VStack(alignment: .leading, spacing: 19) {
      Text(title).font(.system(size: 16, weight: .semibold)).accessibilityAddTraits(.isHeader)
      content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator) }
    }
  }

  private func overviewRow<Control: View>(
    _ title: String, subtitle: String, symbol: String, @ViewBuilder control: () -> Control
  ) -> some View {
    HStack(spacing: 16) {
      Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(palette.accent)
        .frame(width: 24)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 5) {
        Text(title).font(.system(size: 14, weight: .semibold))
        Text(subtitle).font(.system(size: 12)).foregroundStyle(palette.muted)
          .fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      control()
    }
    .frame(minHeight: 90)
  }

  @ViewBuilder
  private func livePreview(animated: Bool) -> some View {
    if let pack = stage.activePack {
      PetPackPreviewView(pack: pack, phase: previewPhase, animated: animated)
        .frame(width: 104, height: 104)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("devpilot.settings.pet.preview")
    } else {
      Text("未找到可用皮肤包")
        .font(.caption).foregroundStyle(.secondary)
        .frame(width: 104, height: 104)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
    }
  }

  private var phaseBadge: some View {
    let phase = stage.state.phase
    return Text(phaseTitle(phase))
      .font(.system(size: 10, weight: .semibold, design: .monospaced))
      .padding(.horizontal, 7)
      .padding(.vertical, 2)
      .background(phaseTint(phase).opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
      .foregroundStyle(phaseTint(phase))
      .accessibilityIdentifier("devpilot.settings.pet.phase")
  }

  private func phaseTitle(_ phase: PetPhase) -> String {
    switch phase {
    case .disabled: "已关闭"
    case .sleeping: "睡眠"
    case .idle: "待机"
    case .celebrating: "完成"
    case .working: "工作中"
    case .resting: "休息中"
    case .breakWarning: "休息预警"
    case .secretBlocked: "已拦截密钥"
    case .errorUnhealthy: "服务异常"
    case .needsApproval: "待确认"
    }
  }

  private func phaseTint(_ phase: PetPhase) -> Color {
    switch phase {
    case .needsApproval: .orange
    case .errorUnhealthy: .red
    case .secretBlocked: .green
    case .breakWarning: .orange
    case .working: .blue
    case .celebrating: .green
    default: .secondary
    }
  }

  // MARK: - Packs & Open-Source Marketplace

  private var packAndMarketCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Label("角色库与开源宠物市场", systemImage: "square.grid.2x2")
          .font(.system(size: 12, weight: .semibold))
        Spacer()
        Picker(
          "",
          selection: Binding(
            get: { market.selectedTab },
            set: { market.selectTab($0) }
          )
        ) {
          ForEach(PetSettingsTab.allCases) { tab in
            Text(tab.title).tag(tab)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(maxWidth: 270)
        .accessibilityIdentifier("devpilot.settings.pet.tabPicker")
      }

      if market.selectedTab == .installed {
        HStack(alignment: .top, spacing: 16) {
          livePreview(animated: true)
          animationPreview
        }
      }
      if let msg = market.installMessage {
        Label(msg, systemImage: "checkmark.circle.fill")
          .font(.caption)
          .foregroundStyle(.green)
          .accessibilityIdentifier("devpilot.settings.pet.installMessage")
      }
      if let err = market.installError ?? importErrorMessage {
        Label(err, systemImage: "exclamationmark.triangle")
          .font(.caption)
          .foregroundStyle(.orange)
          .accessibilityIdentifier("devpilot.settings.pet.importError")
      }

      switch market.selectedTab {
      case .installed:
        installedPacksSection
      case .market:
        marketBrowseSection
      case .sources:
        sourcesAndImportSection
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
    .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator) }
  }

  // MARK: - Tab 1: Installed Packs

  private var installedPacksSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("已安装 \(stage.availablePacks.count) 个角色（含 4 个内置原创角色）")
          .font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button("逛宠物市场…") { market.openMarketTab() }
          .controlSize(.small)
          .buttonStyle(.borderedProminent)
          .accessibilityIdentifier("devpilot.settings.pet.openMarket")
        Button("本地导入…") { importPack() }
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.settings.pet.import")
      }

      LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 12)], spacing: 12) {
        ForEach(stage.availablePacks) { pack in
          packTile(pack)
        }
      }

      dropImportBanner

      Text("支持原生 .petpack 与 Codex v1/v2 宠物目录；所有导入素材均会净化重编码为纯像素 PNG，永不改写气泡或点击行为。")
        .font(.caption).foregroundStyle(.secondary)
    }
  }

  private var dropImportBanner: some View {
    HStack(spacing: 8) {
      Image(systemName: "arrow.down.doc")
        .foregroundStyle(isDropTargeted ? Color.accentColor : Color.secondary)
      Text("可将 .petpack 或 Codex 宠物目录直接拖放到此处导入")
        .font(.caption)
        .foregroundStyle(isDropTargeted ? Color.primary : Color.secondary)
      Spacer()
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
    .background(
      RoundedRectangle(cornerRadius: 8)
        .strokeBorder(
          isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.28),
          style: StrokeStyle(lineWidth: 1, dash: [4, 3])
        )
    )
    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
      handleDroppedProviders(providers)
    }
  }

  private func packTile(_ pack: PetPack) -> some View {
    let isActive = stage.preferences.selectedPackID == pack.id
    return VStack(spacing: 6) {
      PetPackPreviewView(pack: pack, phase: .idle, animated: false)
        .frame(width: 72, height: 72)
      Text(pack.displayName)
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
      Text(pack.manifest.author)
        .font(.system(size: 9.5))
        .foregroundStyle(.secondary)
        .lineLimit(1)
      HStack(spacing: 6) {
        Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(isActive ? Color.green : Color.secondary)
          .accessibilityHidden(true)
        Button(isActive ? "使用中" : "使用") { select(pack) }
          .controlSize(.small)
          .disabled(isActive)
          .accessibilityIdentifier("devpilot.settings.pet.pack.\(pack.id)")
        if !pack.isBuiltIn {
          Button("移除") { stage.removeImportedPack(id: pack.id) }
            .controlSize(.small)
            .accessibilityIdentifier("devpilot.settings.pet.pack.remove.\(pack.id)")
        }
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
    .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator) }
    .overlay {
      if isActive {
        RoundedRectangle(cornerRadius: 10)
          .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
      }
    }
  }

  // MARK: - Tab 2: Open-Source Pet Market

  private var marketBrowseSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      // Source selector + Refresh
      HStack(spacing: 8) {
        Picker(
          "市场源",
          selection: Binding(
            get: { market.selectedSourceID },
            set: { market.selectSource($0) }
          )
        ) {
          ForEach(market.enabledSources) { source in
            Text(source.name).tag(source.id)
          }
        }
        .labelsHidden()
        .frame(maxWidth: 210)
        .accessibilityIdentifier("devpilot.settings.pet.marketSourcePicker")

        TextField("搜索角色名 / 英文名 / 作者…", text: $market.searchText)
          .textFieldStyle(.roundedBorder)
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.settings.pet.marketSearch")

        Button {
          market.refreshActiveCatalog()
        } label: {
          if market.isLoadingCatalog {
            ProgressView().controlSize(.small)
          } else {
            Label("刷新", systemImage: "arrow.clockwise")
          }
        }
        .controlSize(.small)
        .disabled(market.isLoadingCatalog)
        .accessibilityIdentifier("devpilot.settings.pet.marketRefresh")
      }

      // Status / Error line
      if let status = market.catalogStatusText {
        Text(status)
          .font(.caption)
          .foregroundStyle(.secondary)
          .accessibilityIdentifier("devpilot.settings.pet.marketStatus")
      }
      if let error = market.catalogError {
        HStack(spacing: 6) {
          Image(systemName: "wifi.exclamationmark").foregroundStyle(.orange)
          Text(error).font(.caption).foregroundStyle(.orange)
        }
        .accessibilityIdentifier("devpilot.settings.pet.marketError")
      }

      // Category chips
      if !market.currentPageModel.categories.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            categoryChip(title: "全部", value: nil)
            ForEach(market.currentPageModel.categories, id: \.self) { category in
              categoryChip(title: category, value: category)
            }
          }
          .padding(.vertical, 2)
        }
      }

      // Market grid
      if market.isLoadingCatalog && market.currentPageModel.items.isEmpty {
        HStack(spacing: 8) {
          ProgressView().controlSize(.small)
          Text("正在从开源市场拉取宠物目录…")
            .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 140)
      } else if market.currentPageModel.items.isEmpty {
        VStack(spacing: 6) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 18))
            .foregroundStyle(.secondary)
          Text(market.searchText.isEmpty ? "当前市场源暂无可展示宠物" : "未找到匹配的宠物，请尝试其他关键词")
            .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
      } else {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 10)], spacing: 10) {
          ForEach(market.currentPageModel.items) { entry in
            marketCard(entry)
          }
        }

        // Pagination footer
        HStack {
          Button("上一页") { market.goToPage(market.currentPage - 1) }
            .controlSize(.small)
            .disabled(market.currentPage <= 0)
          Spacer()
          Text(
            "第 \(market.currentPageModel.page + 1) / \(market.currentPageModel.totalPages) 页 · 共 \(market.currentPageModel.totalMatches) 个"
          )
          .font(.caption)
          .foregroundStyle(.secondary)
          .monospacedDigit()
          Spacer()
          Button("下一页") { market.goToPage(market.currentPage + 1) }
            .controlSize(.small)
            .disabled(market.currentPage + 1 >= market.currentPageModel.totalPages)
        }
        .padding(.top, 4)
      }
    }
    .accessibilityIdentifier("devpilot.settings.pet.marketView")
  }

  private func categoryChip(title: String, value: String?) -> some View {
    let selected = market.selectedCategory == value
    return Button(title) {
      market.selectedCategory = value
    }
    .controlSize(.small)
    .buttonStyle(.bordered)
    .background(
      selected ? Color.accentColor.opacity(0.2) : Color.clear,
      in: RoundedRectangle(cornerRadius: 6)
    )
  }

  private func marketCard(_ entry: PetMarketEntry) -> some View {
    let installed = market.isInstalled(entry)
    let active = market.isActive(entry)
    let installing = market.installingIDs.contains(entry.id)
    let thumbKey = entry.previewURLString ?? entry.spritesheetURLString
    let thumbImage = market.thumbnails[thumbKey]
    let loadingThumb = market.loadingThumbnailURLs.contains(thumbKey)

    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 8) {
        ZStack {
          RoundedRectangle(cornerRadius: 8)
            .fill(.quaternary.opacity(0.35))
          if let thumbImage {
            Image(nsImage: thumbImage)
              .resizable()
              .interpolation(.high)
              .aspectRatio(contentMode: .fit)
              .padding(4)
          } else if loadingThumb {
            ProgressView().controlSize(.small)
          } else {
            VStack(spacing: 2) {
              Image(systemName: "pawprint")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
              if entry.previewURLString == nil {
                Button("预览") { market.loadOnDemandPreview(for: entry) }
                  .font(.system(size: 9))
                  .buttonStyle(.borderless)
              }
            }
          }
        }
        .frame(width: 56, height: 60)

        VStack(alignment: .leading, spacing: 3) {
          Text(entry.displayName)
            .font(.system(size: 11.5, weight: .semibold))
            .lineLimit(2)
          Text(entry.author)
            .font(.system(size: 9.5))
            .foregroundStyle(.secondary)
            .lineLimit(1)
          HStack(spacing: 4) {
            Text(entry.category)
              .font(.system(size: 9))
              .padding(.horizontal, 5)
              .padding(.vertical, 1)
              .background(.quaternary.opacity(0.6), in: Capsule())
            Text("v\(entry.spriteVersion)")
              .font(.system(size: 9, design: .monospaced))
              .foregroundStyle(.secondary)
          }
        }
      }

      if !entry.summary.isEmpty {
        Text(entry.summary)
          .font(.system(size: 9.5))
          .foregroundStyle(.secondary)
          .lineLimit(2)
      }

      HStack(spacing: 6) {
        Text(entry.license)
          .font(.system(size: 9))
          .foregroundStyle(.tertiary)
          .lineLimit(1)
        Spacer()
        if installing {
          ProgressView().controlSize(.small)
        } else if active {
          Button("使用中") {}
            .controlSize(.small)
            .disabled(true)
        } else if installed {
          Button("使用") { market.activateInstalled(entry) }
            .controlSize(.small)
            .buttonStyle(.borderedProminent)
        } else {
          Button("下载安装") { market.downloadAndInstall(entry) }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .accessibilityIdentifier("devpilot.settings.pet.market.install.\(entry.id)")
        }
      }
    }
    .padding(9)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 9))
    .overlay {
      if active {
        RoundedRectangle(cornerRadius: 9)
          .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
      }
    }
  }

  // MARK: - Tab 3: Local ~/.codex/pets & Custom Registry Taps

  private var sourcesAndImportSection: some View {
    VStack(alignment: .leading, spacing: 14) {
      // 1. Read-only ~/.codex/pets scanner (Q-11 compliant)
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Label("本机 Codex 宠物目录（只读导入）", systemImage: "folder.badge.gearshape")
            .font(.system(size: 11.5, weight: .semibold))
          Spacer()
          Button("扫描本机目录") { market.scanLocalCodexPets() }
            .controlSize(.small)
            .accessibilityIdentifier("devpilot.settings.pet.scanLocalCodex")
        }
        Text(verbatim: "仅只读扫描 ~/.codex/pets 并将角色安全转码复制到 MacDevPilot 私有目录，绝不修改 ~/.codex。")
          .font(.caption).foregroundStyle(.secondary)

        if market.hasScannedLocalCodex {
          if market.localCodexPets.isEmpty {
            Text(verbatim: "未在 ~/.codex/pets 中发现可导入的 Codex 宠物包。")
              .font(.caption).foregroundStyle(.secondary)
          } else {
            ForEach(market.localCodexPets) { pet in
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(pet.displayName).font(.system(size: 11, weight: .medium))
                  Text("\(pet.folderName) · v\(pet.spriteVersion)")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Button("只读导入") { market.importLocalCodexPet(pet) }
                  .controlSize(.small)
              }
              .padding(8)
              .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
            }
          }
        }
      }

      Divider()

      // 2. Local manual/drag import
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Label("本地目录导入", systemImage: "tray.and.arrow.down")
            .font(.system(size: 11.5, weight: .semibold))
          Spacer()
          Button("选择 .petpack 或 Codex 目录…") { importPack() }
            .controlSize(.small)
        }
        dropImportBanner
      }

      Divider()

      // 3. Registry Taps
      VStack(alignment: .leading, spacing: 8) {
        Label("开源市场源（Tap）管理", systemImage: "globe")
          .font(.system(size: 11.5, weight: .semibold))
        if market.registriesRequireRecovery {
          HStack {
            Text("市场源配置损坏，已保留原始数据。")
              .font(.caption).foregroundStyle(.orange)
            Spacer()
            Button("重置市场源配置") { market.resetCorruptRegistries() }
              .controlSize(.small)
          }
        }
        ForEach(market.sources) { source in
          HStack(spacing: 8) {
            Toggle(
              "",
              isOn: Binding(
                get: { source.enabled },
                set: { market.toggleSourceEnabled(sourceID: source.id, enabled: $0) }
              )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            VStack(alignment: .leading, spacing: 2) {
              HStack(spacing: 6) {
                Text(source.name).font(.system(size: 11, weight: .medium))
                if source.isBuiltIn {
                  Text("内置").font(.system(size: 9))
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.quaternary.opacity(0.6), in: Capsule())
                }
              }
              Text(source.catalogURLString)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            }
            Spacer()
            if !source.isBuiltIn {
              Button("移除") { market.removeCustomTap(id: source.id) }
                .controlSize(.small)
            }
          }
          .padding(8)
          .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        }

        // Add custom HTTPS tap
        HStack(spacing: 6) {
          TextField("名称（可选）", text: $market.customTapName)
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .frame(width: 110)
          TextField("https://example.org/pets.json", text: $market.customTapURL)
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
          Button("添加源") { market.addCustomTap() }
            .controlSize(.small)
            .disabled(market.customTapURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if let err = market.customTapError {
          Text(err).font(.caption).foregroundStyle(.orange)
        }
        Text("仅允许公网 HTTPS JSON 源（兼容 Awesome Codex Pet、Petdex 与自定义 pets[] 清单）；自动阻断内网/本地 SSRF。")
          .font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private func select(_ pack: PetPack) {
    var next = stage.preferences
    next.selectedPackID = pack.id
    stage.setPreferences(next)
  }

  private func importPack() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = "导入"
    panel.message = "请选择一个 .petpack 目录或 Codex 宠物目录（含 pet.json 与 spritesheet.webp/png）"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    importDirectoryURL(url)
  }

  private func importDirectoryURL(_ url: URL) {
    if stage.importPack(from: url, allowReplace: false) {
      importErrorMessage = nil
    } else if stage.lastImportError?.contains("已安装") == true {
      // Explicit user re-import: bind replacement to the currently installed pack's SHA-256 digest (`PET-MKT-C3`).
      let candidateID = inferExistingPackID(for: url)
      let digest = candidateID.flatMap { stage.installedPackDigest(id: $0) }
      if let digest,
        stage.importPack(from: url, allowReplace: true, expectedExistingDigest: digest)
      {
        importErrorMessage = nil
      } else {
        importErrorMessage = stage.lastImportError ?? "导入皮肤包失败。"
      }
    } else {
      importErrorMessage = stage.lastImportError ?? "导入皮肤包失败。"
    }
  }

  private func inferExistingPackID(for directory: URL) -> String? {
    let petJSONURL = directory.appendingPathComponent("pet.json")
    guard let data = try? Data(contentsOf: petJSONURL),
      data.count <= PetMarketURLPolicy.maxPetJSONBytes
    else { return nil }
    if let native = try? JSONDecoder().decode(PetPackManifest.self, from: data) {
      return native.id
    }
    if let codex = try? JSONDecoder().decode(CodexPetMetadata.self, from: data) {
      let slug = (codex.id?.isEmpty == false ? codex.id! : directory.lastPathComponent)
      return PetMarketCatalogParser.canonicalPackID(sourceID: "local-codex", slug: slug)
    }
    return nil
  }

  private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
    guard let provider = providers.first(where: { $0.canLoadObject(ofClass: URL.self) }) else {
      return false
    }
    _ = provider.loadObject(ofClass: URL.self) { url, _ in
      guard let url, url.isFileURL else { return }
      Task { @MainActor in
        importDirectoryURL(url)
      }
    }
    return true
  }

  // MARK: - Preferences

  private var preferencesCard: some View {
    VStack(alignment: .leading, spacing: 12) {
      Label("显示与交互偏好", systemImage: "slider.horizontal.3")
        .font(.system(size: 12, weight: .semibold))
      Picker("默认边角", selection: preferenceBinding(\.anchorCorner)) {
        Text("右下").tag(PetAnchorCorner.bottomRight)
        Text("左下").tag(PetAnchorCorner.bottomLeft)
        Text("右上").tag(PetAnchorCorner.topRight)
        Text("左上").tag(PetAnchorCorner.topLeft)
      }
      .pickerStyle(.segmented)
      .accessibilityIdentifier("devpilot.settings.pet.corner")
      Toggle("边缘微露 Mini 模式", isOn: preferenceBinding(\.miniEdgePeek))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.miniEdgePeek")
      Toggle("拖到屏幕边缘自动隐藏", isOn: preferenceBinding(\.autoHideAtEdge))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.autoHideAtEdge")
      Toggle("待机点击穿透（开启后待机态不可拖拽）", isOn: preferenceBinding(\.clickThroughWhenIdle))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.clickThrough")
      Toggle("减少动画（0 fps）", isOn: preferenceBinding(\.reducedMotion))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.reducedMotion")
      Text("桌宠只导航到既有面板，不会代替你停止服务、结束进程或确认操作。")
        .font(.caption).foregroundStyle(.secondary)
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
    .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator) }
  }

  // MARK: - Radar bridge

  private var radarCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      Label("外部 Agent 只读雷达桥", systemImage: "antenna.radiowaves.left.and.right")
        .font(.system(size: 12, weight: .semibold))
      Toggle("启用只读雷达桥", isOn: preferenceBinding(\.radarBridgeEnabled))
        .toggleStyle(.switch)
        .accessibilityIdentifier("devpilot.settings.pet.radarBridge")
      Text(verbatim: "~/Library/Application Support/MacDevPilot/AgentStatus/radar.v1.json")
        .font(.system(size: 10, design: .monospaced))
        .textSelection(.enabled)
        .accessibilityIdentifier("devpilot.settings.pet.radarPath")
      Text("外部 Agent 只能写入这一个只读状态文件。桌宠不会修改任何 Agent 的配置文件。")
        .font(.caption).foregroundStyle(.secondary)
      HStack {
        Button("复制测试命令") { copyRadarCommand() }
          .controlSize(.small)
          .accessibilityIdentifier("devpilot.settings.pet.copyRadarCommand")
        if didCopyRadarCommand {
          Text("已复制到剪贴板。")
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.panel, in: RoundedRectangle(cornerRadius: 13))
    .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(palette.separator) }
  }

  private func copyRadarCommand() {
    let command =
      #"python3 "<MacDevPilot>/apps/mac-devpilot/scripts/devpilot-pet-emit.py" --agent codex --task demo --state working"#
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(command, forType: .string)
    let transientType = NSPasteboard.PasteboardType(
      "org.nspasteboard.transient.devpilot.pet.command")
    pasteboard.setString(
      transientType.rawValue,
      forType: NSPasteboard.PasteboardType("org.nspasteboard.transienttype"))
    didCopyRadarCommand = true
  }

  // MARK: - Recovery

  @ViewBuilder
  private var recoveryCard: some View {
    let status = stage.preferencesStorageStatus
    if status == .corrupt || status == .unsupportedVersion {
      VStack(alignment: .leading, spacing: 10) {
        Label("桌宠偏好无法读取", systemImage: "exclamationmark.triangle")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.orange)
        Text(
          status == .corrupt
            ? "桌宠偏好已损坏，原始字节已保留且未被覆盖。桌宠保持关闭，直到你明确重置。"
            : "桌宠偏好来自更高版本的格式，已按只读方式保留。桌宠保持关闭，直到你明确重置。"
        )
        .font(.caption).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        Button("重置桌宠偏好") {
          stage.resetPreferences()
          importErrorMessage = nil
        }
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.settings.pet.resetPreferences")
      }
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
  }

  // MARK: - Binding helper

  private func preferenceBinding<Value>(_ keyPath: WritableKeyPath<PetPreferences, Value>)
    -> Binding<Value>
  {
    Binding(
      get: { stage.preferences[keyPath: keyPath] },
      set: { newValue in
        var next = stage.preferences
        next[keyPath: keyPath] = newValue
        stage.setPreferences(next)
      }
    )
  }
}

/// Compact single-row desktop-pet bar for the menu bar popover.
struct PetMenuQuickBarView: View {
  @ObservedObject var stage: PetStageCoordinator
  let onOpenPetSettings: @MainActor () -> Void

  private var preferences: PetPreferences { stage.preferences }

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "pawprint.fill")
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
      Text(statusText)
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .lineLimit(1)
      Spacer(minLength: 4)
      Button {
        toggleEnabled()
      } label: {
        Image(systemName: preferences.enabled ? "pause.circle" : "play.circle")
          .font(.system(size: 12))
      }
      .buttonStyle(.borderless)
      .help(preferences.enabled ? "关闭桌宠" : "启用桌宠")
      .accessibilityLabel(preferences.enabled ? "关闭桌宠" : "启用桌宠")
      .accessibilityIdentifier("devpilot.pet.toggleEnabled")
      Button {
        toggleMute()
      } label: {
        Image(systemName: preferences.muted ? "bell.slash" : "bell")
          .font(.system(size: 12))
      }
      .buttonStyle(.borderless)
      .help(preferences.muted ? "取消静音" : "静音（仅保留角标）")
      .accessibilityLabel(preferences.muted ? "取消静音" : "静音")
      .accessibilityIdentifier("devpilot.pet.toggleMute")
      Button {
        toggleMiniEdgePeek()
      } label: {
        Image(systemName: preferences.miniEdgePeek ? "arrow.left.to.line" : "arrow.left.and.right")
          .font(.system(size: 12))
      }
      .buttonStyle(.borderless)
      .help(preferences.miniEdgePeek ? "退出边缘微露模式" : "边缘微露 Mini 模式")
      .accessibilityLabel(preferences.miniEdgePeek ? "退出边缘微露模式" : "边缘微露 Mini 模式")
      .accessibilityIdentifier("devpilot.pet.toggleMiniEdgePeek")
      Button("设置") { onOpenPetSettings() }
        .controlSize(.small)
        .accessibilityIdentifier("devpilot.pet.openSettings")
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.pet.quickBar")
  }

  private var statusText: String {
    guard preferences.enabled else { return "桌宠已关闭" }
    switch stage.state.phase {
    case .disabled: return "桌宠已关闭"
    case .sleeping: return "桌宠休眠中"
    case .idle: return "桌宠待机"
    case .celebrating: return "后台任务完成"
    case .working: return "本机服务工作中"
    case .resting: return "休息中"
    case .breakWarning: return "即将休息"
    case .secretBlocked: return "已拦截疑似凭据"
    case .errorUnhealthy: return "有服务异常"
    case .needsApproval: return "有操作待确认"
    }
  }

  private func toggleEnabled() {
    var next = stage.preferences
    next.enabled.toggle()
    stage.setPreferences(next)
  }

  private func toggleMute() {
    var next = stage.preferences
    next.muted.toggle()
    stage.setPreferences(next)
  }

  private func toggleMiniEdgePeek() {
    var next = stage.preferences
    next.miniEdgePeek.toggle()
    stage.setPreferences(next)
  }
}
