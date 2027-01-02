import AppKit
import DevPilotCore
import SwiftUI

// MARK: - 4-Theme Accessible Syntax & Diff Palettes

/// Calibrated colors verified >= 4.5:1 (text) and >= 3:1 (borders) against both `panel` and `well`
/// across all four themes (`midnight`, `daylight`, `pine`, `dusk`), including composited diff tints.
struct HostsSyntaxPalette: Sendable {
  let plain: Color
  let comment: Color
  let ipAddress: Color
  let hostname: Color
  let marker: Color
  let invalid: Color

  let addedText: Color
  let removedText: Color
  let contextText: Color
  let lineNumber: Color
  let addedBackground: Color
  let removedBackground: Color
  let addedBorder: Color
  let removedBorder: Color

  static func resolve(
    for palette: DevPilotPalette,
    in environment: EnvironmentValues,
    increasedContrast: Bool = false
  ) -> HostsSyntaxPalette {
    let theme = detectTheme(for: palette, in: environment)
    return paletteFor(theme, increasedContrast: increasedContrast)
  }

  static func paletteFor(
    _ theme: DevPilotTheme,
    increasedContrast: Bool = false
  ) -> HostsSyntaxPalette {
    let rgb = DevPilotPalette.rgb
    switch theme {
    case .midnight:
      return HostsSyntaxPalette(
        plain: rgb(0xF2F5FF),
        comment: increasedContrast ? rgb(0xC2C9DC) : rgb(0x99A3BC),
        ipAddress: rgb(0x7EE7C8),
        hostname: rgb(0xAAB6FF),
        marker: rgb(0xFFCA7A),
        invalid: rgb(0xFF98A0),
        addedText: rgb(0x7EE7C8),
        removedText: rgb(0xFF9BA3),
        contextText: increasedContrast ? rgb(0xF2F5FF) : rgb(0xC2C9DC),
        lineNumber: increasedContrast ? rgb(0xC2C9DC) : rgb(0x939DB6),
        addedBackground: rgb(0x50DBAE).opacity(0.14),
        removedBackground: rgb(0xFF8891).opacity(0.14),
        addedBorder: rgb(0x50DBAE),
        removedBorder: rgb(0xFF8891)
      )
    case .daylight:
      return HostsSyntaxPalette(
        plain: rgb(0x19213A),
        comment: increasedContrast ? rgb(0x43516C) : rgb(0x53627D),
        ipAddress: rgb(0x00694E),
        hostname: rgb(0x1E4BC2),
        marker: rgb(0x8C4A00),
        invalid: rgb(0xB02A3E),
        addedText: rgb(0x006047),
        removedText: rgb(0x9E2235),
        contextText: increasedContrast ? rgb(0x19213A) : rgb(0x43516C),
        lineNumber: increasedContrast ? rgb(0x43516C) : rgb(0x53627D),
        addedBackground: rgb(0x007759).opacity(0.09),
        removedBackground: rgb(0xC33C4F).opacity(0.08),
        addedBorder: rgb(0x007759),
        removedBorder: rgb(0xC33C4F)
      )
    case .pine:
      return HostsSyntaxPalette(
        plain: rgb(0xF0FBF9),
        comment: increasedContrast ? rgb(0xB6D0D1) : rgb(0x94B3B3),
        ipAddress: rgb(0x79EAC0),
        hostname: rgb(0x88E0F0),
        marker: rgb(0xFFC882),
        invalid: rgb(0xFFA19B),
        addedText: rgb(0x82ECC4),
        removedText: rgb(0xFFA49F),
        contextText: increasedContrast ? rgb(0xF0FBF9) : rgb(0xB6D0D1),
        lineNumber: increasedContrast ? rgb(0xB6D0D1) : rgb(0x8BAAAA),
        addedBackground: rgb(0x67E6AE).opacity(0.14),
        removedBackground: rgb(0xFF958F).opacity(0.14),
        addedBorder: rgb(0x67E6AE),
        removedBorder: rgb(0xFF958F)
      )
    case .dusk:
      return HostsSyntaxPalette(
        plain: rgb(0xFBF3FF),
        comment: increasedContrast ? rgb(0xD4C2E0) : rgb(0xB6A5C7),
        ipAddress: rgb(0x82E5BC),
        hostname: rgb(0xE0B9FC),
        marker: rgb(0xFFC987),
        invalid: rgb(0xFFA0AD),
        addedText: rgb(0x8AE8C2),
        removedText: rgb(0xFFA6B2),
        contextText: increasedContrast ? rgb(0xFBF3FF) : rgb(0xD4C2E0),
        lineNumber: increasedContrast ? rgb(0xD4C2E0) : rgb(0xAD9BBE),
        addedBackground: rgb(0x6CDDAD).opacity(0.14),
        removedBackground: rgb(0xFF8F9E).opacity(0.14),
        addedBorder: rgb(0x6CDDAD),
        removedBorder: rgb(0xFF8F9E)
      )
    }
  }

  func color(for token: HostsSyntaxTokenKind) -> Color {
    switch token {
    case .plain: plain
    case .comment: comment
    case .ipAddress: ipAddress
    case .hostname: hostname
    case .marker: marker
    case .invalid: invalid
    }
  }

  private static func detectTheme(
    for palette: DevPilotPalette,
    in environment: EnvironmentValues
  ) -> DevPilotTheme {
    if palette.isLight { return .daylight }
    let target = palette.panel.resolve(in: environment)
    var bestTheme: DevPilotTheme = .midnight
    var bestDistance = Double.greatestFiniteMagnitude
    for candidate in [DevPilotTheme.midnight, .pine, .dusk] {
      let c = DevPilotPalette(candidate).panel.resolve(in: environment)
      let dr = Double(target.red - c.red)
      let dg = Double(target.green - c.green)
      let db = Double(target.blue - c.blue)
      let distance = dr * dr + dg * dg + db * db
      if distance < bestDistance {
        bestDistance = distance
        bestTheme = candidate
      }
    }
    return bestTheme
  }
}

// MARK: - Main Hosts Manager View (paneOwnsChrome)

struct HostsManagerView: View {
  @ObservedObject var controller: HostsManagerController

  @Environment(\.devPilotPalette) private var palette
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.self) private var environmentValues

  @State private var editorMode: LocalEditorMode = .edit
  @State private var selectedLineRange: ClosedRange<Int> = 1...1
  @State private var expandedFolderIDs: Set<UUID> = []

  @State private var activeModal: HostsModalKind?
  @State private var modalTextInput: String = ""
  @State private var modalFolderMode: HostsFolderMode = .multiple
  @State private var modalParentID: UUID?
  @State private var pendingDeleteNode: HostsProfileNode?
  @State private var showsResetConfirm = false

  private enum LocalEditorMode: String, CaseIterable, Identifiable {
    case edit
    case preview
    var id: Self { self }
    var title: String {
      switch self {
      case .edit: DevPilotLanguage.text("编辑", "Edit")
      case .preview: DevPilotLanguage.text("高亮预览", "Preview")
      }
    }
  }

  private enum HostsModalKind: Identifiable {
    case addLocal(parentID: UUID?)
    case addFolder
    case rename(HostsProfileNode)

    var id: String {
      switch self {
      case .addLocal(let parentID): "addLocal:\(parentID?.uuidString ?? "root")"
      case .addFolder: "addFolder"
      case .rename(let node): "rename:\(node.id.uuidString)"
      }
    }
  }

  private var syntaxPalette: HostsSyntaxPalette {
    HostsSyntaxPalette.resolve(
      for: palette,
      in: environmentValues,
      increasedContrast: contrast == .increased
    )
  }

  var body: some View {
    VStack(spacing: 0) {
      if controller.storeNeedsReset {
        corruptStoreBanner
        DevPilotSettingsDivider()
      }

      HSplitView {
        sidebarPane
          .frame(minWidth: 230, idealWidth: 250, maxWidth: 300)
        workspacePane
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)

      DevPilotSettingsDivider()
      statusBar
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    .background(palette.window)
    .task {
      await controller.refresh()
      syncExpandedFolders()
    }
    .onChange(of: controller.selectedNodeID) { _, _ in
      selectedLineRange = 1...1
      editorMode = .edit
    }
    .sheet(item: $activeModal) { modal in
      modalView(for: modal)
    }
    .sheet(
      item: Binding(
        get: { controller.pendingConfirmation },
        set: { newValue in
          if newValue == nil {
            controller.cancelPendingConfirmation()
          }
        }
      )
    ) { pending in
      HostsDiffConfirmationSheet(
        pending: pending,
        syntaxPalette: syntaxPalette,
        isBusy: controller.isBusy,
        onCancel: { controller.cancelPendingConfirmation() },
        onConfirm: {
          Task { await controller.confirmPendingApply() }
        }
      )
      .interactiveDismissDisabled(controller.isBusy)
    }
    .alert(
      DevPilotLanguage.text(
        "确认删除“\(pendingDeleteNode?.title ?? "")”？", "Delete “\(pendingDeleteNode?.title ?? "")”?"),
      isPresented: Binding(
        get: { pendingDeleteNode != nil },
        set: { if !$0 { pendingDeleteNode = nil } }
      ),
      presenting: pendingDeleteNode
    ) { node in
      Button(DevPilotLanguage.text("取消", "Cancel"), role: .cancel) {
        pendingDeleteNode = nil
      }
      Button(DevPilotLanguage.text("删除", "Delete"), role: .destructive) {
        controller.deleteProfile(id: node.id)
        pendingDeleteNode = nil
      }
    } message: { node in
      if node.kind == .folder {
        Text(
          DevPilotLanguage.text(
            "删除文件夹后，其中的本地配置将保留并移动到顶层。此修改需点击“预览差异并应用”后写入系统。",
            "Profiles in this folder will move to the top level. Review and apply the draft to update the system file."
          ))
      } else {
        Text(
          DevPilotLanguage.text(
            "此修改仅更新当前草稿，需点击“预览差异并应用”后才会写入系统 /etc/hosts。",
            "This only changes the draft. Review and apply it to update /etc/hosts."))
      }
    }
    .alert(
      DevPilotLanguage.text("确认重置 Hosts 工作区？", "Reset the hosts workspace?"),
      isPresented: $showsResetConfirm
    ) {
      Button(DevPilotLanguage.text("取消", "Cancel"), role: .cancel) {}
      Button(DevPilotLanguage.text("重置工作区", "Reset Workspace"), role: .destructive) {
        Task { await controller.resetStore() }
      }
    } message: {
      Text(
        DevPilotLanguage.text(
          "重置会用空白配置替换损坏的数据文件，不会修改当前的系统 /etc/hosts 或已有的只读原始备份。",
          "Reset replaces damaged workspace data with an empty workspace. The current /etc/hosts and original backup stay unchanged."
        ))
    }
  }

  // MARK: - Corrupt Store Recovery Banner

  private var corruptStoreBanner: some View {
    DevPilotSettingsCardBox(
      horizontalPadding: DevPilotMetrics.cardHorizontalPadding,
      verticalPadding: 14
    ) {
      HStack(spacing: DevPilotMetrics.rowHorizontalSpacing) {
        DevPilotStatusBadge(
          text: DevPilotLanguage.text("配置异常", "Workspace Issue"),
          systemImage: "exclamationmark.triangle.fill",
          color: syntaxPalette.marker
        )
        Text(
          DevPilotLanguage.text(
            "本地 Hosts 配置数据已损坏或版本不受支持。原文件已保留未被覆盖，确认后可重置为空白工作区。",
            "The hosts workspace is damaged or uses an unsupported version. The original data is preserved until you confirm a reset."
          )
        )
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.sub)
        Spacer(minLength: DevPilotMetrics.controlTrailingGap)
        Button(DevPilotLanguage.text("重置工作区", "Reset Workspace")) {
          showsResetConfirm = true
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .accessibilityIdentifier("devpilot.hosts.resetStore")
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .background(palette.window)
  }

  // MARK: - Left Sidebar

  private var sidebarPane: some View {
    VStack(spacing: 0) {
      Label(DevPilotLanguage.text("主机映射", "Hosts Manager"), systemImage: "signpost.right.and.left")
        .font(DevPilotTypography.sectionTitle)
        .foregroundStyle(palette.text)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("devpilot.hosts.title")

      HStack(spacing: 8) {
        Button {
          presentAddLocal(parentID: nil)
        } label: {
          Label(DevPilotLanguage.text("新建配置", "New Profile"), systemImage: "plus")
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .disabled(controller.storeNeedsReset || controller.isBusy)
        .help(DevPilotLanguage.text("新建本地配置", "New Local Profile"))
        .accessibilityLabel(DevPilotLanguage.text("新建本地配置", "New Local Profile"))
        .accessibilityIdentifier("devpilot.hosts.addLocal")

        Spacer(minLength: 4)

        Button {
          presentAddFolder()
        } label: {
          Image(systemName: "folder.badge.plus")
            .font(.system(size: 13, weight: .medium))
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.plain)
        .disabled(controller.storeNeedsReset || controller.isBusy)
        .foregroundStyle(palette.sub)
        .help(DevPilotLanguage.text("新建文件夹", "New Folder"))
        .accessibilityLabel(DevPilotLanguage.text("新建文件夹", "New Folder"))
        .accessibilityIdentifier("devpilot.hosts.addFolder")
      }
      .padding(.horizontal, 14)
      .frame(height: 48)

      DevPilotSettingsDivider()

      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 2) {
            systemRow
            DevPilotSettingsDivider()
              .padding(.vertical, 6)

            let folders = controller.orderedFolders()
            let rootProfiles = controller.orderedRootLocalProfiles()

            if folders.isEmpty && rootProfiles.isEmpty {
              VStack(alignment: .leading, spacing: 6) {
                Text(DevPilotLanguage.text("尚未添加本地配置", "No local profiles yet"))
                  .font(DevPilotTypography.rowSubtitle)
                  .foregroundStyle(palette.muted)
                Text(
                  DevPilotLanguage.text(
                    "点击“新建配置”，输入名称后即可编辑。启用配置并预览差异后才会写入系统。",
                    "Choose New Profile, enter a name, then edit. Enable the profile and review changes before applying."
                  )
                )
                .font(DevPilotTypography.monoSmall)
                .foregroundStyle(palette.muted)
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 12)
            } else {
              ForEach(folders) { folder in
                folderSection(folder)
              }
              ForEach(rootProfiles) { profile in
                localProfileRow(profile, indented: false)
              }
            }
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 10)
        }
        .onChange(of: controller.selectedNodeID) { _, selectedID in
          proxy.scrollTo(selectedID, anchor: .center)
        }
      }
    }
    .background(palette.sidebar)
  }

  private var systemRow: some View {
    let selected = controller.isSystemSelected
    return Button {
      controller.selectNode(hostsSystemNodeID)
    } label: {
      HStack(spacing: 10) {
        Image(systemName: "lock.shield")
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(selected ? palette.accent : palette.muted)
          .frame(width: 18)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
          Text(DevPilotLanguage.text("系统 Hosts（只读）", "System Hosts (Read Only)"))
            .font(DevPilotTypography.rowTitle)
            .foregroundStyle(palette.text)
            .lineLimit(1)
          if let baseline = controller.systemBaseline {
            Text("\(baseline.detectedEncoding) · \(Self.formatBytes(baseline.byteCount))")
              .font(DevPilotTypography.monoSmall)
              .foregroundStyle(selected ? palette.sub : palette.muted)
              .lineLimit(1)
          } else {
            Text("/etc/hosts")
              .font(DevPilotTypography.monoSmall)
              .foregroundStyle(selected ? palette.sub : palette.muted)
          }
        }
        Spacer(minLength: 4)
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 8)
      .background(
        selected ? palette.selection : Color.clear,
        in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay {
        if selected {
          RoundedRectangle(cornerRadius: 8)
            .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1)
            .allowsHitTesting(false)
        }
      }
      .contentShape(RoundedRectangle(cornerRadius: 8))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("devpilot.hosts.systemRow")
    .id(hostsSystemNodeID)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }

  private func folderSection(_ folder: HostsProfileNode) -> some View {
    let isExpanded = expandedFolderIDs.contains(folder.id)
    let isSelected = controller.selectedNodeID == folder.id.uuidString
    let children = controller.orderedChildren(of: folder.id)

    return VStack(alignment: .leading, spacing: 2) {
      HStack(spacing: 6) {
        Button {
          if isExpanded {
            expandedFolderIDs.remove(folder.id)
          } else {
            expandedFolderIDs.insert(folder.id)
          }
        } label: {
          Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(palette.muted)
            .frame(width: 14, height: 22)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
          isExpanded
            ? DevPilotLanguage.text("收起文件夹", "Collapse Folder")
            : DevPilotLanguage.text("展开文件夹", "Expand Folder"))

        Button {
          controller.selectNode(folder.id.uuidString)
        } label: {
          HStack(spacing: 7) {
            Image(systemName: isExpanded ? "folder.fill" : "folder")
              .font(.system(size: 13.5, weight: .medium))
              .foregroundStyle(isSelected ? palette.accent : palette.muted)
              .frame(width: 16)
              .accessibilityHidden(true)
            Text(folder.title)
              .font(DevPilotTypography.rowTitle)
              .foregroundStyle(palette.text)
              .lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 3) {
              Image(systemName: folder.folderMode == .single ? "circle.circle" : "checklist")
                .font(.system(size: 10, weight: .medium))
                .accessibilityHidden(true)
              Text(
                folder.folderMode == .single
                  ? DevPilotLanguage.text("单选", "Exclusive")
                  : DevPilotLanguage.text("多选", "Multiple")
              )
              .font(DevPilotTypography.badge)
            }
            .foregroundStyle(palette.sub)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(palette.raised, in: RoundedRectangle(cornerRadius: 5))
            .fixedSize(horizontal: true, vertical: false)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        Toggle(
          folder.title,
          isOn: Binding(
            get: { folder.isEnabled },
            set: { _ in controller.toggleProfile(id: folder.id) }
          )
        )
        .toggleStyle(.switch)
        .controlSize(.mini)
        .labelsHidden()
        .tint(palette.primary)
        .accessibilityLabel(
          DevPilotLanguage.text("启用文件夹 \(folder.title)", "Enable folder \(folder.title)"))
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(
        isSelected ? palette.selection : Color.clear,
        in: RoundedRectangle(cornerRadius: 8)
      )
      .overlay {
        if isSelected {
          RoundedRectangle(cornerRadius: 8)
            .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1)
            .allowsHitTesting(false)
        }
      }
      .contextMenu {
        Button(DevPilotLanguage.text("在此文件夹新建配置", "New Profile in Folder")) {
          expandedFolderIDs.insert(folder.id)
          presentAddLocal(parentID: folder.id)
        }
        Button(
          folder.folderMode == .single
            ? DevPilotLanguage.text("切换为多选共存", "Allow Multiple Profiles")
            : DevPilotLanguage.text("切换为单选互斥", "Allow One Profile")
        ) {
          controller.setFolderMode(
            id: folder.id,
            mode: folder.folderMode == .single ? .multiple : .single
          )
        }
        Divider()
        Button(DevPilotLanguage.text("重命名", "Rename")) { presentRename(folder) }
        Button(DevPilotLanguage.text("删除文件夹", "Delete Folder"), role: .destructive) {
          pendingDeleteNode = folder
        }
      }

      if isExpanded {
        ForEach(children) { child in
          localProfileRow(child, indented: true)
        }
      }
    }
    .id(folder.id.uuidString)
  }

  private func localProfileRow(_ profile: HostsProfileNode, indented: Bool) -> some View {
    let isSelected = controller.selectedNodeID == profile.id.uuidString
    let parentDisabled = controller.isParentFolderDisabled(for: profile)

    return HStack(spacing: 8) {
      Button {
        controller.selectNode(profile.id.uuidString)
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "doc.text")
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(isSelected ? palette.accent : palette.muted)
            .frame(width: 16)
            .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 1) {
            Text(profile.title)
              .font(DevPilotTypography.body)
              .foregroundStyle(
                parentDisabled ? (isSelected ? palette.sub : palette.muted) : palette.text
              )
              .lineLimit(1)
            if parentDisabled && profile.isEnabled {
              Text(DevPilotLanguage.text("父文件夹已停用", "Parent folder disabled"))
                .font(DevPilotTypography.monoSmall)
                .foregroundStyle(isSelected ? palette.sub : palette.muted)
                .lineLimit(1)
            }
          }
          Spacer(minLength: 4)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Toggle(
        profile.title,
        isOn: Binding(
          get: { profile.isEnabled },
          set: { _ in controller.toggleProfile(id: profile.id) }
        )
      )
      .toggleStyle(.switch)
      .controlSize(.mini)
      .labelsHidden()
      .tint(palette.primary)
      .accessibilityLabel(
        DevPilotLanguage.text("启用配置 \(profile.title)", "Enable profile \(profile.title)"))
    }
    .padding(.leading, indented ? 28 : 12)
    .padding(.trailing, 8)
    .padding(.vertical, 6)
    .background(
      isSelected ? palette.selection : Color.clear,
      in: RoundedRectangle(cornerRadius: 8)
    )
    .overlay {
      if isSelected {
        RoundedRectangle(cornerRadius: 8)
          .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1)
          .allowsHitTesting(false)
      }
    }
    .contextMenu {
      Button(DevPilotLanguage.text("重命名", "Rename")) { presentRename(profile) }
      Button(DevPilotLanguage.text("删除", "Delete"), role: .destructive) {
        pendingDeleteNode = profile
      }
    }
    .accessibilityIdentifier("devpilot.hosts.profile.\(profile.id.uuidString)")
    .id(profile.id.uuidString)
  }

  // MARK: - Right Workspace

  private var workspacePane: some View {
    VStack(spacing: 0) {
      workspaceHeader
      DevPilotSettingsDivider()

      if controller.isSystemSelected {
        systemHostsBody
      } else if let profile = controller.selectedProfile {
        switch profile.kind {
        case .local:
          localEditorBody(profile)
        case .folder:
          folderOverviewBody(profile)
        case .group, .remote:
          unsupportedNodeBody(profile)
        }
      } else {
        systemHostsBody
      }

      if !controller.diagnostics.isEmpty
        && (controller.isSystemSelected || controller.selectedProfile?.kind == .local)
      {
        DevPilotSettingsDivider()
        diagnosticBar
      }
    }
    .background(palette.panel)
  }

  private var workspaceHeader: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 12) {
        workspaceTitleBlock
        Spacer(minLength: DevPilotMetrics.controlTrailingGap)
        workspaceControlsSingleRow
      }

      VStack(alignment: .leading, spacing: 10) {
        workspaceTitleBlock
        ViewThatFits(in: .horizontal) {
          workspaceControlsSingleRow
          workspaceControlsTwoRows
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
  }

  private var workspaceTitleBlock: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 8) {
        Text(currentTitle)
          .font(DevPilotTypography.sectionTitle)
          .lineLimit(1)
          .accessibilityAddTraits(.isHeader)
        currentKindBadge
          .fixedSize(horizontal: true, vertical: false)
        if controller.isSystemSelected || controller.selectedProfile?.kind == .local {
          diagnosticSummaryBadge
            .fixedSize(horizontal: true, vertical: false)
        }
      }
      Text(currentSubtitle)
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.sub)
        .lineLimit(1)
    }
  }

  private var workspaceControlsSingleRow: some View {
    HStack(spacing: 12) {
      toggleCommentButton
      writeModeControl
      flushDNSControl
      refreshButton
    }
  }

  private var workspaceControlsTwoRows: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 12) {
        writeModeControl
        Spacer(minLength: 8)
        refreshButton
      }
      HStack(spacing: 12) {
        toggleCommentButton
        Spacer(minLength: 8)
        flushDNSControl
      }
    }
  }

  @ViewBuilder
  private var toggleCommentButton: some View {
    if controller.selectedProfile?.kind == .local {
      Button {
        controller.toggleComment(lineRange: selectedLineRange)
      } label: {
        Label(DevPilotLanguage.text("切换注释", "Toggle Comment"), systemImage: "number")
          .lineLimit(1)
      }
      .buttonStyle(DevPilotButtonStyle(prominent: false))
      .fixedSize(horizontal: true, vertical: false)
      .keyboardShortcut("/", modifiers: .command)
      .help(
        DevPilotLanguage.text(
          "切换选中行或当前行的 # 注释（⌘/）", "Toggle # comments on selected lines or the current line (⌘/)")
      )
      .accessibilityIdentifier("devpilot.hosts.toggleComment")
    }
  }

  private var writeModeControl: some View {
    HStack(spacing: 6) {
      Text(DevPilotLanguage.text("写入模式", "Write mode"))
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.sub)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
      Picker(
        DevPilotLanguage.text("写入模式", "Write mode"),
        selection: Binding(
          get: { controller.draftDocument.writeMode },
          set: { controller.setWriteMode($0) }
        )
      ) {
        Text(DevPilotLanguage.text("追加到托管区", "Append Managed Block")).tag(HostsWriteMode.append)
        Text(DevPilotLanguage.text("覆盖整个文件", "Replace Entire File")).tag(HostsWriteMode.overwrite)
      }
      .pickerStyle(.menu)
      .labelsHidden()
      .frame(width: 180)
      .accessibilityIdentifier("devpilot.hosts.writeMode")
    }
  }

  private var flushDNSControl: some View {
    HStack(spacing: 6) {
      Text(DevPilotLanguage.text("刷新 DNS", "Flush DNS"))
        .font(DevPilotTypography.rowSubtitle)
        .foregroundStyle(palette.sub)
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
      Toggle(
        DevPilotLanguage.text("应用后刷新 DNS 缓存", "Flush the DNS cache after applying"),
        isOn: Binding(
          get: { controller.draftDocument.flushDNSOnApply },
          set: { controller.setFlushDNS($0) }
        )
      )
      .toggleStyle(.switch)
      .labelsHidden()
      .tint(palette.primary)
      .accessibilityIdentifier("devpilot.hosts.flushDNS")
    }
  }

  private var refreshButton: some View {
    Button {
      Task { await controller.refresh() }
    } label: {
      Image(systemName: "arrow.clockwise")
    }
    .buttonStyle(DevPilotButtonStyle(prominent: false))
    .disabled(controller.isBusy)
    .help(DevPilotLanguage.text("重新读取系统 /etc/hosts", "Reload system /etc/hosts"))
    .accessibilityLabel(DevPilotLanguage.text("重新读取系统 Hosts", "Reload System Hosts"))
    .accessibilityIdentifier("devpilot.hosts.refresh")
  }

  private var systemHostsBody: some View {
    VStack(spacing: 0) {
      DevPilotSettingsRow(
        title: DevPilotLanguage.text("从本地配置开始编辑", "Start with a local profile"),
        subtitle: DevPilotLanguage.text(
          "系统 Hosts 为只读预览。新建配置后编辑内容、启用，再预览差异并应用。",
          "System Hosts is read only. Create a profile, edit and enable it, then review and apply the changes."
        ),
        symbol: "square.and.pencil"
      ) {
        Button(DevPilotLanguage.text("新建配置", "New Profile")) { presentAddLocal(parentID: nil) }
          .buttonStyle(DevPilotButtonStyle(prominent: false))
          .disabled(controller.storeNeedsReset || controller.isBusy)
          .accessibilityIdentifier("devpilot.hosts.newFromSystem")
      }
      .padding(.horizontal, DevPilotMetrics.cardHorizontalPadding)
      .background(palette.panel)
      DevPilotSettingsDivider()

      if let baseline = controller.systemBaseline {
        HStack(spacing: 12) {
          Text(
            DevPilotLanguage.text(
              "编码：\(baseline.detectedEncoding)", "Encoding: \(baseline.detectedEncoding)")
          )
          .font(DevPilotTypography.monoSmall)
          .foregroundStyle(palette.sub)
          Text(
            DevPilotLanguage.text(
              "换行：\(baseline.hadCRLF ? "CRLF" : "LF")", "Lines: \(baseline.hadCRLF ? "CRLF" : "LF")"
            )
          )
          .font(DevPilotTypography.monoSmall)
          .foregroundStyle(palette.sub)
          Text(
            DevPilotLanguage.text(
              "大小：\(Self.formatBytes(baseline.byteCount))",
              "Size: \(Self.formatBytes(baseline.byteCount))")
          )
          .font(DevPilotTypography.monoSmall)
          .foregroundStyle(palette.sub)
          if baseline.isImmutable {
            DevPilotStatusBadge(
              text: DevPilotLanguage.text("不可变锁定", "Immutable"),
              systemImage: "lock.fill",
              color: syntaxPalette.invalid
            )
          }
          if baseline.byteCount > HostsSizeCaps.maxRealtimeHighlightBytes {
            DevPilotStatusBadge(
              text: DevPilotLanguage.text("大文件纯文本显示", "Large File: Plain Text"),
              systemImage: "doc.plaintext",
              color: syntaxPalette.marker
            )
          }
          Spacer()
          Text("SHA-256 \(baseline.sha256Hex.prefix(12))…")
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(palette.muted)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(palette.list)

        DevPilotSettingsDivider()

        HostsSyntaxScrollView(
          text: baseline.decodedText,
          syntaxPalette: syntaxPalette
        )
      } else {
        VStack(spacing: 10) {
          Image(systemName: "exclamationmark.shield")
            .font(.system(size: 28, weight: .light))
            .foregroundStyle(palette.muted)
            .accessibilityHidden(true)
          Text(DevPilotLanguage.text("无法读取当前系统 /etc/hosts", "Cannot read system /etc/hosts"))
            .font(DevPilotTypography.rowTitle)
          Text(
            controller.statusMessage
              ?? DevPilotLanguage.text(
                "请检查文件权限后点击右上角刷新。", "Check file permissions, then reload using the button above.")
          )
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background(palette.well)
  }

  private func localEditorBody(_ profile: HostsProfileNode) -> some View {
    VStack(spacing: 0) {
      DevPilotSettingsRow(
        title: DevPilotLanguage.text("启用此配置", "Enable this profile"),
        subtitle: controller.isParentFolderDisabled(for: profile)
          ? DevPilotLanguage.text(
            "所属文件夹已停用；需先启用文件夹，此配置才会参与应用。",
            "The parent folder is disabled. Enable it to include this profile.")
          : DevPilotLanguage.text(
            "启用后参与差异预览；编辑与切换开关只更新草稿。",
            "Include in the next preview. Edits and switches only update the draft."),
        symbol: "doc.text"
      ) {
        Toggle(
          DevPilotLanguage.text("启用此配置", "Enable this profile"),
          isOn: Binding(
            get: { profile.isEnabled },
            set: { _ in controller.toggleProfile(id: profile.id) }
          )
        )
        .toggleStyle(.switch)
        .labelsHidden()
        .tint(palette.primary)
        .accessibilityIdentifier("devpilot.hosts.enableSelected")
      }
      .padding(.horizontal, DevPilotMetrics.cardHorizontalPadding)
      .background(palette.panel)
      DevPilotSettingsDivider()

      HStack(spacing: 12) {
        Picker(DevPilotLanguage.text("编辑视图", "Editor view"), selection: $editorMode) {
          ForEach(LocalEditorMode.allCases) { mode in
            Text(mode.title).tag(mode)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 170)
        .accessibilityIdentifier("devpilot.hosts.editorMode")

        let byteCount = profile.content.utf8.count
        Text("\(Self.formatBytes(byteCount)) / 1 MiB")
          .font(DevPilotTypography.monoSmall)
          .foregroundStyle(
            byteCount > HostsSizeCaps.maxEntryBytes * 9 / 10 ? syntaxPalette.marker : palette.muted)

        if byteCount > HostsSizeCaps.maxRealtimeHighlightBytes {
          DevPilotStatusBadge(
            text: DevPilotLanguage.text("超过 128 KiB 已降级为纯文本预览", "Over 128 KiB: Plain Text Preview"),
            systemImage: "speedometer",
            color: syntaxPalette.marker
          )
        }

        Spacer()

      }
      .padding(.horizontal, 18)
      .padding(.vertical, 8)
      .background(palette.list)

      DevPilotSettingsDivider()

      if editorMode == .edit {
        HostsLineAwareTextEditor(
          text: Binding(
            get: {
              controller.draftDocument.profiles.first(where: { $0.id == profile.id })?.content ?? ""
            },
            set: { newValue in
              controller.updateProfileContent(id: profile.id, content: newValue)
            }
          ),
          selectedLineRange: $selectedLineRange,
          palette: palette
        )
        .id(profile.id)
        .accessibilityIdentifier("devpilot.hosts.editor")
      } else {
        HostsSyntaxScrollView(
          text: profile.content,
          syntaxPalette: syntaxPalette
        )
        .accessibilityIdentifier("devpilot.hosts.syntaxPreview")
      }
    }
    .background(palette.well)
  }

  private func folderOverviewBody(_ folder: HostsProfileNode) -> some View {
    let children = controller.orderedChildren(of: folder.id)
    return ScrollView {
      VStack(alignment: .leading, spacing: DevPilotMetrics.sectionSpacing) {
        DevPilotSettingsCardBox(
          horizontalPadding: DevPilotMetrics.cardHorizontalPadding,
          verticalPadding: 0
        ) {
          VStack(spacing: 0) {
            DevPilotSettingsRow(
              title: DevPilotLanguage.text("启用此文件夹", "Enable this folder"),
              subtitle: DevPilotLanguage.text(
                "关闭后，文件夹内的所有配置都会暂时停用。",
                "Turning this off temporarily disables all profiles in the folder."),
              symbol: "folder"
            ) {
              Toggle(
                DevPilotLanguage.text("启用文件夹", "Enable folder"),
                isOn: Binding(
                  get: { folder.isEnabled },
                  set: { _ in controller.toggleProfile(id: folder.id) }
                )
              )
              .toggleStyle(.switch)
              .labelsHidden()
              .tint(palette.primary)
            }
            DevPilotSettingsDivider()
            DevPilotSettingsRow(
              title: DevPilotLanguage.text("选择模式", "Selection mode"),
              subtitle: DevPilotLanguage.text(
                "单选互斥会确保文件夹内同一时间最多只有一个配置处于启用状态。",
                "Exclusive mode allows only one enabled profile in this folder at a time."),
              symbol: "square.stack"
            ) {
              Picker(
                DevPilotLanguage.text("文件夹选择模式", "Folder selection mode"),
                selection: Binding(
                  get: { folder.folderMode },
                  set: { controller.setFolderMode(id: folder.id, mode: $0) }
                )
              ) {
                Text(DevPilotLanguage.text("多选共存", "Multiple")).tag(HostsFolderMode.multiple)
                Text(DevPilotLanguage.text("单选互斥", "Exclusive")).tag(HostsFolderMode.single)
              }
              .pickerStyle(.segmented)
              .labelsHidden()
              .frame(width: 190)
            }
          }
        }

        DevPilotSettingsSection(
          title: DevPilotLanguage.text(
            "文件夹内配置（\(children.count)）", "Profiles in Folder (\(children.count))")
        ) {
          DevPilotSettingsCardBox(
            horizontalPadding: DevPilotMetrics.cardHorizontalPadding,
            verticalPadding: children.isEmpty ? DevPilotMetrics.cardFreeformPadding : 0
          ) {
            if children.isEmpty {
              HStack {
                Text(
                  DevPilotLanguage.text("此文件夹下还没有本地配置。", "This folder has no local profiles yet.")
                )
                .font(DevPilotTypography.body)
                .foregroundStyle(palette.sub)
                Spacer()
                Button {
                  expandedFolderIDs.insert(folder.id)
                  presentAddLocal(parentID: folder.id)
                } label: {
                  Label(DevPilotLanguage.text("新建配置", "New Profile"), systemImage: "plus")
                }
                .buttonStyle(DevPilotButtonStyle(prominent: false))
              }
            } else {
              VStack(spacing: 0) {
                ForEach(Array(children.enumerated()), id: \.element.id) { index, child in
                  if index > 0 { DevPilotSettingsDivider() }
                  DevPilotSettingsRow(
                    title: child.title,
                    subtitle: "\(Self.formatBytes(child.content.utf8.count))",
                    symbol: "doc.text"
                  ) {
                    HStack(spacing: 10) {
                      Button(DevPilotLanguage.text("编辑", "Edit")) {
                        controller.selectNode(child.id.uuidString)
                      }
                      .buttonStyle(DevPilotButtonStyle(prominent: false))
                      Toggle(
                        child.title,
                        isOn: Binding(
                          get: { child.isEnabled },
                          set: { _ in controller.toggleProfile(id: child.id) }
                        )
                      )
                      .toggleStyle(.switch)
                      .labelsHidden()
                      .tint(palette.primary)
                    }
                  }
                }
              }
            }
          }
        }
      }
      .padding(20)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(palette.window)
  }

  private func unsupportedNodeBody(_ node: HostsProfileNode) -> some View {
    VStack(spacing: 10) {
      Image(systemName: "tray")
        .font(.system(size: 28, weight: .light))
        .foregroundStyle(palette.muted)
        .accessibilityHidden(true)
      Text(
        DevPilotLanguage.text(
          "“\(node.title)”暂不支持在此版本编辑", "“\(node.title)” cannot be edited in this version")
      )
      .font(DevPilotTypography.rowTitle)
      Text(
        DevPilotLanguage.text(
          "当前仅开放本地配置、单层文件夹和只读系统 Hosts 视图。",
          "This version supports local profiles, one-level folders, and read-only System Hosts.")
      )
      .font(DevPilotTypography.rowSubtitle)
      .foregroundStyle(palette.sub)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(palette.well)
  }

  // MARK: - Inline Diagnostics Bar

  private var diagnosticBar: some View {
    let preview = Array(controller.diagnostics.prefix(5))
    let remaining = controller.diagnostics.count - preview.count
    return VStack(alignment: .leading, spacing: 5) {
      ForEach(preview) { item in
        HStack(spacing: 8) {
          let isSyntax = item.kind == .invalidSyntax
          Image(systemName: isSyntax ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(isSyntax ? syntaxPalette.invalid : syntaxPalette.marker)
            .accessibilityHidden(true)
          Text("L\(item.lineNumber)")
            .font(DevPilotTypography.monoSmall)
            .foregroundStyle(syntaxPalette.lineNumber)
            .frame(width: 44, alignment: .leading)
          Text(HostsManagerController.diagnosticMessage(item))
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(isSyntax ? syntaxPalette.invalid : palette.text)
            .lineLimit(1)
          Spacer(minLength: 0)
        }
      }
      if remaining > 0 {
        Text(
          DevPilotLanguage.text(
            "另有 \(remaining) 处格式或重复记录提示。", "\(remaining) more format or duplicate-record notices.")
        )
        .font(DevPilotTypography.monoSmall)
        .foregroundStyle(palette.muted)
      }
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 10)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette.list)
    .accessibilityIdentifier("devpilot.hosts.diagnostics")
  }

  // MARK: - Persistent Bottom Status Bar

  private var statusBar: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        if controller.hasPendingDraft {
          DevPilotStatusBadge(
            text: DevPilotLanguage.text("待应用", "Pending"),
            systemImage: "clock.fill",
            color: syntaxPalette.marker
          )
        } else {
          DevPilotStatusBadge(
            text: DevPilotLanguage.text("已同步", "In Sync"),
            systemImage: "checkmark.circle.fill",
            color: syntaxPalette.addedText
          )
        }

        if let message = controller.statusMessage, !message.isEmpty {
          Text(message)
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(controller.statusIsError ? syntaxPalette.invalid : palette.sub)
            .lineLimit(2)
        } else {
          let summary = controller.quickSummary()
          Text(
            DevPilotLanguage.text(
              "已启用 \(summary.activeCount) 个本地配置", "\(summary.activeCount) local profiles enabled")
          )
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        }

        Spacer(minLength: 0)
      }

      HStack(spacing: 12) {

        Button(DevPilotLanguage.text("放弃草稿", "Discard Draft")) {
          controller.discardDraft()
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .disabled(!controller.hasPendingDraft || controller.isBusy)
        .accessibilityIdentifier("devpilot.hosts.discardDraft")

        Spacer(minLength: 0)

        Button(DevPilotLanguage.text("恢复原始 /etc/hosts", "Restore Original Hosts")) {
          Task { await controller.prepareRestoreOriginalDiff() }
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .disabled(!controller.hasOriginalBackup || controller.isBusy)
        .accessibilityIdentifier("devpilot.hosts.restoreOriginal")

        Button(DevPilotLanguage.text("预览差异并应用", "Review & Apply")) {
          Task { await controller.prepareApplyDiff() }
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .disabled(controller.isBusy || controller.storeNeedsReset)
        .accessibilityIdentifier("devpilot.hosts.apply")
      }
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 12)
    .background(palette.sidebar)
  }

  // MARK: - Computed Header Labels

  private var currentTitle: String {
    if controller.isSystemSelected {
      return DevPilotLanguage.text("系统 Hosts", "System Hosts")
    }
    return controller.selectedProfile?.title ?? DevPilotLanguage.text("系统 Hosts", "System Hosts")
  }

  private var currentSubtitle: String {
    if controller.isSystemSelected {
      return DevPilotLanguage.text(
        "当前生效的 /etc/hosts 内容（只读预览，不会直接编辑）。", "Active /etc/hosts content. Read-only preview.")
    }
    guard let profile = controller.selectedProfile else {
      return DevPilotLanguage.text("当前生效的 /etc/hosts 内容。", "Active /etc/hosts content.")
    }
    switch profile.kind {
    case .local:
      return DevPilotLanguage.text(
        "本地配置草稿，支持 ⌘/ 注释切换与格式校验，确认差异后写入系统。",
        "Local draft with ⌘/ comments and validation. Review changes before applying.")
    case .folder:
      return profile.folderMode == .single
        ? DevPilotLanguage.text("单选互斥文件夹", "Exclusive profile folder")
        : DevPilotLanguage.text("多选共存文件夹", "Multiple-profile folder")
    case .group, .remote:
      return DevPilotLanguage.text(
        "当前版本暂不支持编辑此类节点。", "This profile type cannot be edited in this version.")
    }
  }

  @ViewBuilder
  private var currentKindBadge: some View {
    if controller.isSystemSelected {
      DevPilotStatusBadge(
        text: DevPilotLanguage.text("只读", "Read Only"), systemImage: "lock", color: palette.muted)
    } else if let profile = controller.selectedProfile {
      switch profile.kind {
      case .local:
        DevPilotStatusBadge(
          text: DevPilotLanguage.text("本地", "Local"), systemImage: "doc.text", color: palette.accent
        )
      case .folder:
        DevPilotStatusBadge(
          text: profile.folderMode == .single
            ? DevPilotLanguage.text("单选文件夹", "Exclusive Folder")
            : DevPilotLanguage.text("多选文件夹", "Multiple Folder"),
          systemImage: "folder",
          color: palette.accent
        )
      case .group, .remote:
        DevPilotStatusBadge(
          text: DevPilotLanguage.text("只读", "Read Only"), systemImage: "tray", color: palette.muted)
      }
    }
  }

  private var diagnosticSummaryBadge: some View {
    let syntaxCount = controller.diagnostics.filter { $0.kind == .invalidSyntax }.count
    let dupCount = controller.diagnostics.filter {
      $0.kind == .duplicateIPv4 || $0.kind == .duplicateIPv6
    }.count

    return Group {
      if syntaxCount > 0 {
        DevPilotStatusBadge(
          text: DevPilotLanguage.text("\(syntaxCount) 处语法错误", "\(syntaxCount) Syntax Errors"),
          systemImage: "xmark.octagon.fill",
          color: syntaxPalette.invalid
        )
      } else if dupCount > 0 {
        DevPilotStatusBadge(
          text: DevPilotLanguage.text("\(dupCount) 处重复域名", "\(dupCount) Duplicate Hosts"),
          systemImage: "exclamationmark.triangle.fill",
          color: syntaxPalette.marker
        )
      } else {
        DevPilotStatusBadge(
          text: DevPilotLanguage.text("格式正常", "Valid"),
          systemImage: "checkmark.seal.fill",
          color: syntaxPalette.addedText
        )
      }
    }
  }

  // MARK: - Modal Sheets

  private func presentAddLocal(parentID: UUID?) {
    modalTextInput = ""
    modalParentID = parentID
    activeModal = .addLocal(parentID: parentID)
  }

  private func presentAddFolder() {
    modalTextInput = ""
    modalFolderMode = .multiple
    activeModal = .addFolder
  }

  private func presentRename(_ node: HostsProfileNode) {
    modalTextInput = node.title
    activeModal = .rename(node)
  }

  @ViewBuilder
  private func modalView(for modal: HostsModalKind) -> some View {
    VStack(alignment: .leading, spacing: 18) {
      switch modal {
      case .addLocal:
        Text(DevPilotLanguage.text("新建本地配置", "New Local Profile"))
          .font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
        TextField(
          DevPilotLanguage.text("配置名称，例如：本地开发环境", "Profile name, e.g. Local Development"),
          text: $modalTextInput
        )
        .textFieldStyle(.roundedBorder)
        .accessibilityIdentifier("devpilot.hosts.profileName")
        if !controller.orderedFolders().isEmpty {
          HStack(spacing: 10) {
            Text(DevPilotLanguage.text("所属文件夹", "Parent folder"))
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.sub)
            Picker(DevPilotLanguage.text("所属文件夹", "Parent folder"), selection: $modalParentID) {
              Text(DevPilotLanguage.text("无（顶层）", "None (Top Level)")).tag(UUID?.none)
              ForEach(controller.orderedFolders()) { folder in
                Text(folder.title).tag(Optional(folder.id))
              }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 210)
          }
        }
      case .addFolder:
        Text(DevPilotLanguage.text("新建文件夹", "New Folder"))
          .font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
        TextField(
          DevPilotLanguage.text("文件夹名称，例如：环境切换", "Folder name, e.g. Environments"),
          text: $modalTextInput
        )
        .textFieldStyle(.roundedBorder)
        HStack(spacing: 10) {
          Text(DevPilotLanguage.text("选择模式", "Selection mode"))
            .font(DevPilotTypography.rowSubtitle)
            .foregroundStyle(palette.sub)
          Picker(DevPilotLanguage.text("选择模式", "Selection mode"), selection: $modalFolderMode) {
            Text(DevPilotLanguage.text("多选共存", "Multiple")).tag(HostsFolderMode.multiple)
            Text(DevPilotLanguage.text("单选互斥", "Exclusive")).tag(HostsFolderMode.single)
          }
          .pickerStyle(.segmented)
          .labelsHidden()
          .frame(width: 200)
        }
      case .rename(let node):
        Text(DevPilotLanguage.text("重命名“\(node.title)”", "Rename “\(node.title)”"))
          .font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
        TextField(DevPilotLanguage.text("请输入新名称", "Enter a new name"), text: $modalTextInput)
          .textFieldStyle(.roundedBorder)
      }

      HStack {
        Spacer()
        Button(DevPilotLanguage.text("取消", "Cancel")) {
          activeModal = nil
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .keyboardShortcut(.cancelAction)

        Button(DevPilotLanguage.text("确定", "Confirm")) {
          commitModal(modal)
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .disabled(modalTextInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier("devpilot.hosts.confirmName")
      }
    }
    .padding(22)
    .frame(width: 390)
    .background(palette.panel)
  }

  private func commitModal(_ modal: HostsModalKind) {
    switch modal {
    case .addLocal:
      controller.addLocalProfile(title: modalTextInput, parentID: modalParentID)
      if let parentID = modalParentID {
        expandedFolderIDs.insert(parentID)
      }
    case .addFolder:
      controller.addFolder(title: modalTextInput, mode: modalFolderMode)
    case .rename(let node):
      controller.renameProfile(id: node.id, title: modalTextInput)
    }
    activeModal = nil
  }

  private func syncExpandedFolders() {
    for folder in controller.orderedFolders() {
      expandedFolderIDs.insert(folder.id)
    }
  }

  private static func formatBytes(_ count: Int) -> String {
    if count < 1024 { return "\(count) B" }
    if count < 1024 * 1024 {
      return String(format: "%.1f KiB", Double(count) / 1024.0)
    }
    return String(format: "%.2f MiB", Double(count) / (1024.0 * 1024.0))
  }
}

// MARK: - Syntax-Highlighted Scroll Viewer (Read-Only)

private struct HostsSyntaxScrollView: View {
  let text: String
  let syntaxPalette: HostsSyntaxPalette
  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    ScrollView([.vertical, .horizontal]) {
      Text(attributedText)
        .font(DevPilotTypography.mono)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(14)
    }
    .background(palette.well)
  }

  private var attributedText: AttributedString {
    guard !text.isEmpty else {
      var empty = AttributedString(DevPilotLanguage.text("（空内容）", "(Empty)"))
      empty.foregroundColor = syntaxPalette.comment
      return empty
    }
    let tokens = HostsSyntaxHighlighter.highlight(text)
    var output = AttributedString()
    for token in tokens {
      var segment = AttributedString(token.text)
      segment.foregroundColor = syntaxPalette.color(for: token.kind)
      output.append(segment)
    }
    return output
  }
}

// MARK: - Line-Aware Plain Text Editor (NSTextView)

private final class HostsEditorScrollView: NSScrollView {
  override func layout() {
    super.layout()
    guard let editor = documentView as? NSTextView else { return }
    let viewport = contentSize
    editor.minSize = viewport
    let size = NSSize(
      width: max(editor.frame.width, viewport.width),
      height: max(editor.frame.height, viewport.height)
    )
    if editor.frame.size != size { editor.setFrameSize(size) }
  }
}

private struct HostsLineAwareTextEditor: NSViewRepresentable {
  @Binding var text: String
  @Binding var selectedLineRange: ClosedRange<Int>
  let palette: DevPilotPalette

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeNSView(context: Context) -> NSScrollView {
    let scrollView = HostsEditorScrollView()
    scrollView.hasVerticalScroller = true
    scrollView.hasHorizontalScroller = true
    scrollView.borderType = .noBorder
    scrollView.drawsBackground = true
    scrollView.backgroundColor = NSColor(palette.well)

    let textView = NSTextView()
    textView.setAccessibilityIdentifier("devpilot.hosts.editor.text")
    textView.setAccessibilityLabel(DevPilotLanguage.text("Hosts 配置内容", "Hosts profile content"))
    textView.minSize = .zero
    textView.maxSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    textView.isVerticallyResizable = true
    textView.isEditable = true
    textView.isSelectable = true
    textView.isRichText = false
    textView.importsGraphics = false
    textView.allowsUndo = true
    textView.usesFindBar = true
    textView.isAutomaticQuoteSubstitutionEnabled = false
    textView.isAutomaticDashSubstitutionEnabled = false
    textView.isAutomaticSpellingCorrectionEnabled = false
    textView.isAutomaticTextReplacementEnabled = false
    textView.isAutomaticLinkDetectionEnabled = false
    textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    textView.textColor = NSColor(palette.text)
    textView.backgroundColor = NSColor(palette.well)
    textView.insertionPointColor = NSColor(palette.accent)

    textView.textContainerInset = NSSize(width: 12, height: 12)
    textView.isHorizontallyResizable = true
    textView.textContainer?.widthTracksTextView = false
    textView.textContainer?.containerSize = NSSize(
      width: CGFloat.greatestFiniteMagnitude,
      height: CGFloat.greatestFiniteMagnitude
    )
    textView.delegate = context.coordinator
    textView.string = text

    scrollView.documentView = textView
    context.coordinator.textView = textView
    return scrollView
  }

  func updateNSView(_ scrollView: NSScrollView, context: Context) {
    context.coordinator.parent = self
    guard let textView = context.coordinator.textView else { return }

    scrollView.backgroundColor = NSColor(palette.well)
    textView.backgroundColor = NSColor(palette.well)
    textView.textColor = NSColor(palette.text)
    textView.insertionPointColor = NSColor(palette.accent)

    if textView.string != text {
      let previousRange = textView.selectedRange()
      context.coordinator.isUpdatingFromSwiftUI = true
      textView.string = text
      let maxLoc = (text as NSString).length
      let clampedLoc = min(previousRange.location, maxLoc)
      let clampedLen = min(previousRange.length, maxLoc - clampedLoc)
      textView.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
      context.coordinator.isUpdatingFromSwiftUI = false
    }
  }

  @MainActor
  final class Coordinator: NSObject, NSTextViewDelegate {
    var parent: HostsLineAwareTextEditor
    weak var textView: NSTextView?
    var isUpdatingFromSwiftUI = false

    init(parent: HostsLineAwareTextEditor) {
      self.parent = parent
    }

    func textDidChange(_ notification: Notification) {
      guard !isUpdatingFromSwiftUI, let textView else { return }
      parent.text = textView.string
      parent.selectedLineRange = Self.lineRange(
        for: textView.selectedRange(),
        in: textView.string as NSString
      )
    }

    func textViewDidChangeSelection(_ notification: Notification) {
      guard !isUpdatingFromSwiftUI, let textView else { return }
      let range = Self.lineRange(for: textView.selectedRange(), in: textView.string as NSString)
      if parent.selectedLineRange != range {
        parent.selectedLineRange = range
      }
    }

    private static func lineRange(for selection: NSRange, in text: NSString) -> ClosedRange<Int> {
      let length = text.length
      guard length > 0 else { return 1...1 }

      let clampedStart = min(max(0, selection.location), length)
      var clampedEnd = min(max(clampedStart, selection.location + selection.length), length)
      // When selection ends right after a trailing newline, exclude the empty next line.
      if selection.length > 0, clampedEnd > clampedStart,
        text.character(at: clampedEnd - 1) == 0x0A
      {
        clampedEnd -= 1
      }

      var line = 1
      var startLine = 1
      var endLine = 1
      var idx = 0
      while idx < length {
        if idx == clampedStart { startLine = line }
        if idx == clampedEnd { endLine = line }
        if text.character(at: idx) == 0x0A {
          line += 1
        }
        idx += 1
      }
      if clampedStart == length { startLine = line }
      if clampedEnd == length { endLine = line }
      return min(startLine, endLine)...max(startLine, endLine)
    }
  }
}

// MARK: - Pre-Apply Unified Diff Confirmation Sheet

private struct HostsDiffConfirmationSheet: View {
  let pending: HostsPendingApply
  let syntaxPalette: HostsSyntaxPalette
  let isBusy: Bool
  let onCancel: () -> Void
  let onConfirm: () -> Void

  @Environment(\.devPilotPalette) private var palette

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        Image(
          systemName: pending.mode == .apply
            ? "doc.text.magnifyingglass" : "arrow.uturn.backward.circle"
        )
        .font(.system(size: 20, weight: .medium))
        .foregroundStyle(.white)
        .frame(width: 40, height: 40)
        .background(palette.primary.gradient, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 3) {
          Text(
            pending.mode == .apply
              ? DevPilotLanguage.text("确认应用 /etc/hosts 变更", "Confirm /etc/hosts Changes")
              : DevPilotLanguage.text("确认恢复原始 /etc/hosts", "Confirm Original Hosts Restore")
          )
          .font(DevPilotTypography.sectionTitle)
          .accessibilityAddTraits(.isHeader)
          Text(
            DevPilotLanguage.text(
              "请逐行核对以下 Unified Diff 差异，确认后需通过 macOS 管理员授权完成替换。",
              "Review the unified diff below. Applying requires macOS administrator authorization.")
          )
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        }
        Spacer()
      }

      HStack(spacing: 8) {
        DevPilotStatusBadge(
          text: DevPilotLanguage.text(
            "+\(pending.diff.addedCount) 新增", "+\(pending.diff.addedCount) Added"),
          systemImage: "plus.circle.fill",
          color: syntaxPalette.addedText
        )
        DevPilotStatusBadge(
          text: DevPilotLanguage.text(
            "-\(pending.diff.removedCount) 删除", "-\(pending.diff.removedCount) Removed"),
          systemImage: "minus.circle.fill",
          color: syntaxPalette.removedText
        )
        if pending.diff.wasSummarized {
          DevPilotStatusBadge(
            text: DevPilotLanguage.text("已摘要显示", "Summary Shown"),
            systemImage: "ellipsis.circle.fill",
            color: syntaxPalette.marker
          )
        }
        Spacer()
        if pending.flushDNS {
          DevPilotStatusBadge(
            text: DevPilotLanguage.text("应用后刷新 DNS", "Flush DNS After Applying"),
            systemImage: "arrow.clockwise",
            color: palette.accent
          )
        }
      }

      if let notice = pending.notice, !notice.isEmpty {
        DevPilotSettingsCardBox(horizontalPadding: 14, verticalPadding: 10) {
          HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
              .foregroundStyle(palette.accent)
              .accessibilityHidden(true)
            Text(notice)
              .font(DevPilotTypography.rowSubtitle)
              .foregroundStyle(palette.sub)
          }
        }
      }

      ScrollView([.vertical, .horizontal]) {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(pending.diff.lines) { line in
            diffRow(line)
          }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
      }
      .frame(minHeight: 240, maxHeight: 380)
      .background(palette.well, in: RoundedRectangle(cornerRadius: 10))
      .overlay {
        RoundedRectangle(cornerRadius: 10)
          .strokeBorder(palette.separator, lineWidth: 1)
          .allowsHitTesting(false)
      }

      DevPilotSettingsCardBox(horizontalPadding: 14, verticalPadding: 10) {
        HStack(spacing: 8) {
          Image(systemName: "lock.shield")
            .foregroundStyle(palette.muted)
            .accessibilityHidden(true)
          Text(
            DevPilotLanguage.text(
              "将通过 macOS 管理员授权原子替换 /etc/hosts，并保留原始只读备份（0400）。",
              "Administrator authorization will replace /etc/hosts atomically and preserve the original read-only backup (0400)."
            )
          )
          .font(DevPilotTypography.rowSubtitle)
          .foregroundStyle(palette.sub)
        }
      }

      HStack(spacing: 10) {
        Spacer()
        Button(DevPilotLanguage.text("取消", "Cancel")) {
          onCancel()
        }
        .buttonStyle(DevPilotButtonStyle(prominent: false))
        .keyboardShortcut(.cancelAction)
        .disabled(isBusy)

        // Intentionally NO .defaultAction shortcut: Return key MUST NOT auto-submit elevation.
        Button(DevPilotLanguage.text("确认并授权应用", "Confirm & Authorize")) {
          onConfirm()
        }
        .buttonStyle(DevPilotButtonStyle(prominent: true))
        .disabled(isBusy)
        .accessibilityIdentifier("devpilot.hosts.confirmApply")
      }
    }
    .padding(22)
    .frame(width: 720)
    .background(palette.panel)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("devpilot.hosts.diffConfirmSheet")
  }

  private func diffRow(_ line: HostsDiffLine) -> some View {
    let fgColor: Color
    let bgColor: Color
    let borderColor: Color
    let prefix: String

    switch line.kind {
    case .added:
      fgColor = syntaxPalette.addedText
      bgColor = syntaxPalette.addedBackground
      borderColor = syntaxPalette.addedBorder
      prefix = "+"
    case .removed:
      fgColor = syntaxPalette.removedText
      bgColor = syntaxPalette.removedBackground
      borderColor = syntaxPalette.removedBorder
      prefix = "-"
    case .context:
      fgColor = syntaxPalette.contextText
      bgColor = Color.clear
      borderColor = Color.clear
      prefix = " "
    }

    return HStack(spacing: 8) {
      Rectangle()
        .fill(borderColor)
        .frame(width: 3)
      Text(line.oldLineNumber.map(String.init) ?? "")
        .font(DevPilotTypography.monoSmall)
        .foregroundStyle(syntaxPalette.lineNumber)
        .frame(width: 38, alignment: .trailing)
        .monospacedDigit()
      Text(line.newLineNumber.map(String.init) ?? "")
        .font(DevPilotTypography.monoSmall)
        .foregroundStyle(syntaxPalette.lineNumber)
        .frame(width: 38, alignment: .trailing)
        .monospacedDigit()
      Text(prefix)
        .font(DevPilotTypography.mono)
        .foregroundStyle(fgColor)
        .frame(width: 12, alignment: .center)
      Text(line.text.isEmpty ? " " : line.text)
        .font(DevPilotTypography.mono)
        .foregroundStyle(fgColor)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, 2)
    .padding(.trailing, 10)
    .background(bgColor)
  }
}
