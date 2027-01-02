import Combine
import DevPilotCore
import Foundation

/// Immutable snapshot of a pending `/etc/hosts` apply or rollback confirmation.
struct HostsPendingApply: Identifiable, Equatable, Sendable {
  enum Mode: Equatable, Sendable {
    case apply
    case restoreOriginal
  }

  let id: UUID
  let mode: Mode
  let proposedContent: String
  let expectedBeforeHash: String
  let diff: HostsUnifiedDiff
  let flushDNS: Bool
  let proposalID: UUID
  let notice: String?

  init(
    mode: Mode,
    proposedContent: String,
    expectedBeforeHash: String,
    diff: HostsUnifiedDiff,
    flushDNS: Bool,
    proposalID: UUID = UUID(),
    notice: String? = nil
  ) {
    self.id = proposalID
    self.mode = mode
    self.proposedContent = proposedContent
    self.expectedBeforeHash = expectedBeforeHash
    self.diff = diff
    self.flushDNS = flushDNS
    self.proposalID = proposalID
    self.notice = notice
  }
}

/// View-model controller for the native `/etc/hosts` manager Settings pane.
///
/// Strict no-polling design: reads `/etc/hosts` and private storage only on explicit `refresh()`
/// calls, pane appearance, or right before preparing an apply/rollback diff.
@MainActor
final class HostsManagerController: ObservableObject {
  static let confirmationOwner = "hosts"

  @Published private(set) var savedDocument: HostsWorkspaceDocument = HostsWorkspaceDocument()
  @Published var draftDocument: HostsWorkspaceDocument = HostsWorkspaceDocument()
  @Published private(set) var storeNeedsReset: Bool = false
  @Published private(set) var systemBaseline: HostsBaselineSnapshot?
  @Published private(set) var hasOriginalBackup: Bool = false
  @Published var selectedNodeID: String = hostsSystemNodeID
  @Published private(set) var diagnostics: [HostsLineDiagnostic] = []
  @Published var statusMessage: String?
  @Published var statusIsError: Bool = false
  @Published private(set) var isBusy: Bool = false
  @Published private(set) var pendingConfirmation: HostsPendingApply?

  var hasPendingDraft: Bool {
    draftDocument != savedDocument
  }

  var selectedProfile: HostsProfileNode? {
    guard selectedNodeID != hostsSystemNodeID,
      let uuid = UUID(uuidString: selectedNodeID)
    else {
      return nil
    }
    return draftDocument.profiles.first(where: { $0.id == uuid })
  }

  var isSystemSelected: Bool {
    selectedNodeID == hostsSystemNodeID
  }

  private let store: HostsStore
  private let writer: HostsPrivilegedWriter
  private let targetURL: URL
  private let confirmationStore: ConfirmationArbiterStore?
  private var diagnosticGeneration: UInt64 = 0
  private var diagnosticTask: Task<Void, Never>?

  init(
    store: HostsStore = HostsStore(),
    writer: HostsPrivilegedWriter = HostsPrivilegedWriter(),
    targetURL: URL = URL(fileURLWithPath: "/etc/hosts"),
    confirmationStore: ConfirmationArbiterStore? = nil
  ) {
    self.store = store
    self.writer = writer
    self.targetURL = targetURL
    self.confirmationStore = confirmationStore
  }

  // MARK: - Lifecycle & Refresh

  func refresh() async {
    guard !isBusy else { return }
    isBusy = true
    defer { isBusy = false }

    let loadResult = await store.load()
    let hadDraft = hasPendingDraft
    savedDocument = loadResult.document
    storeNeedsReset = loadResult.needsReset
    hasOriginalBackup = loadResult.hasOriginalBackup

    if !hadDraft || loadResult.needsReset {
      draftDocument = loadResult.document
    }

    ensureValidSelection()
    await reloadSystemBaseline(reportError: true)
    recomputeDiagnostics()
  }

  // MARK: - Tree & Draft Editing

  func addLocalProfile(title: String, parentID: UUID? = nil) {
    guard !storeNeedsReset else {
      setStatus(
        DevPilotLanguage.text(
          "请先重置已损坏的工作区后再新建配置。", "Reset the damaged workspace before creating a profile."),
        isError: true)
      return
    }
    guard let cleanTitle = validatedTitle(title) else { return }
    guard draftDocument.profiles.count < HostsSizeCaps.maxProfileCount else {
      setStatus(
        DevPilotLanguage.text(
          "配置数量已达上限（\(HostsSizeCaps.maxProfileCount)）。",
          "The profile limit (\(HostsSizeCaps.maxProfileCount)) has been reached."), isError: true)
      return
    }
    if let parentID {
      guard let parent = draftDocument.profiles.first(where: { $0.id == parentID }),
        parent.kind == .folder
      else {
        setStatus(
          DevPilotLanguage.text("所选父级文件夹不存在。", "The selected parent folder no longer exists."),
          isError: true)
        return
      }
    }

    let nextOrder = (draftDocument.profiles.map(\.sortOrder).max() ?? -1) + 1
    let node = HostsProfileNode(
      title: cleanTitle,
      kind: .local,
      isEnabled: false,
      parentID: parentID,
      sortOrder: nextOrder,
      content: ""
    )
    draftDocument.profiles.append(node)
    selectedNodeID = node.id.uuidString
    setStatus(
      DevPilotLanguage.text(
        "已新建本地配置“\(cleanTitle)”，应用后生效。",
        "Created local profile “\(cleanTitle)”. Review and apply it to take effect."),
      isError: false)
    recomputeDiagnostics()
  }

  func addFolder(title: String, mode: HostsFolderMode = .multiple) {
    guard !storeNeedsReset else {
      setStatus(
        DevPilotLanguage.text(
          "请先重置已损坏的工作区后再新建文件夹。", "Reset the damaged workspace before creating a folder."),
        isError: true)
      return
    }
    guard let cleanTitle = validatedTitle(title) else { return }
    guard draftDocument.profiles.count < HostsSizeCaps.maxProfileCount else {
      setStatus(
        DevPilotLanguage.text(
          "配置数量已达上限（\(HostsSizeCaps.maxProfileCount)）。",
          "The profile limit (\(HostsSizeCaps.maxProfileCount)) has been reached."), isError: true)
      return
    }

    let nextOrder = (draftDocument.profiles.map(\.sortOrder).max() ?? -1) + 1
    let node = HostsProfileNode(
      title: cleanTitle,
      kind: .folder,
      isEnabled: true,
      folderMode: mode,
      parentID: nil,
      sortOrder: nextOrder,
      content: ""
    )
    draftDocument.profiles.append(node)
    selectedNodeID = node.id.uuidString
    setStatus(
      DevPilotLanguage.text(
        "已新建\(mode == .single ? "单选" : "多选")文件夹“\(cleanTitle)”。",
        "Created \(mode == .single ? "exclusive" : "multiple-profile") folder “\(cleanTitle)”."),
      isError: false
    )
    recomputeDiagnostics()
  }

  func renameProfile(id: UUID, title: String) {
    guard let index = draftDocument.profiles.firstIndex(where: { $0.id == id }) else {
      return
    }
    guard let cleanTitle = validatedTitle(title) else { return }
    draftDocument.profiles[index].title = cleanTitle
    draftDocument.profiles[index].updatedAt = Date()
    setStatus(
      DevPilotLanguage.text("已重命名为“\(cleanTitle)”。", "Renamed to “\(cleanTitle)”."), isError: false)
  }

  /// Deletes a node from the draft. Deleting a folder promotes its direct children to root
  /// (`parentID = nil`) so user entries are preserved rather than silently discarded.
  func deleteProfile(id: UUID) {
    guard let index = draftDocument.profiles.firstIndex(where: { $0.id == id }) else {
      return
    }
    let removed = draftDocument.profiles.remove(at: index)
    var promotedCount = 0
    if removed.kind == .folder {
      let now = Date()
      for idx in draftDocument.profiles.indices where draftDocument.profiles[idx].parentID == id {
        draftDocument.profiles[idx].parentID = nil
        draftDocument.profiles[idx].updatedAt = now
        promotedCount += 1
      }
    }
    ensureValidSelection()
    recomputeDiagnostics()

    if promotedCount > 0 {
      setStatus(
        DevPilotLanguage.text(
          "已删除文件夹“\(removed.title)”，并将其中 \(promotedCount) 个配置移至顶层。",
          "Deleted folder “\(removed.title)” and moved \(promotedCount) profiles to the top level."),
        isError: false)
    } else {
      setStatus(
        DevPilotLanguage.text(
          "已删除“\(removed.title)”，应用后生效。",
          "Deleted “\(removed.title)”. Apply the draft to take effect."), isError: false)
    }
  }

  func toggleProfile(id: UUID) {
    guard draftDocument.profiles.contains(where: { $0.id == id }) else { return }
    draftDocument = HostsAggregator.togglingProfile(id, in: draftDocument)
    recomputeDiagnostics()
  }

  func setFolderMode(id: UUID, mode: HostsFolderMode) {
    guard let index = draftDocument.profiles.firstIndex(where: { $0.id == id }),
      draftDocument.profiles[index].kind == .folder
    else {
      return
    }
    draftDocument.profiles[index].folderMode = mode
    let now = Date()
    draftDocument.profiles[index].updatedAt = now

    if mode == .single {
      // Keep only the first enabled child (by sortOrder, then UUID) active in single-select mode.
      let enabledChildren = draftDocument.profiles
        .filter { $0.parentID == id && $0.isEnabled }
        .sorted { lhs, rhs in
          if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
          return lhs.id.uuidString < rhs.id.uuidString
        }
      if enabledChildren.count > 1 {
        let keepID = enabledChildren[0].id
        for idx in draftDocument.profiles.indices
        where draftDocument.profiles[idx].parentID == id
          && draftDocument.profiles[idx].id != keepID
          && draftDocument.profiles[idx].isEnabled
        {
          draftDocument.profiles[idx].isEnabled = false
          draftDocument.profiles[idx].updatedAt = now
        }
      }
    }
  }

  func updateProfileContent(id: UUID, content: String) {
    guard let index = draftDocument.profiles.firstIndex(where: { $0.id == id }),
      draftDocument.profiles[index].kind == .local
    else {
      return
    }
    if content.utf8.contains(0) {
      setStatus(
        DevPilotLanguage.text(
          "配置内容包含非法控制字符（NUL），已忽略本次输入。", "Input contains a NUL control character and was ignored."),
        isError: true)
      return
    }
    if content.utf8.count > HostsSizeCaps.maxEntryBytes {
      let truncated = Self.truncateUTF8(content, maxBytes: HostsSizeCaps.maxEntryBytes)
      draftDocument.profiles[index].content = truncated
      draftDocument.profiles[index].updatedAt = Date()
      setStatus(
        DevPilotLanguage.text(
          "单个配置超过 1 MiB 上限，已按安全边界截断。",
          "The profile exceeded 1 MiB and was truncated at the safety limit."), isError: true)
      recomputeDiagnostics()
      return
    }
    if draftDocument.profiles[index].content == content {
      return
    }
    draftDocument.profiles[index].content = content
    draftDocument.profiles[index].updatedAt = Date()
    if statusIsError {
      setStatus(nil, isError: false)
    }
    recomputeDiagnostics()
  }

  func setWriteMode(_ mode: HostsWriteMode) {
    guard draftDocument.writeMode != mode else { return }
    draftDocument.writeMode = mode
  }

  func setFlushDNS(_ enabled: Bool) {
    guard draftDocument.flushDNSOnApply != enabled else { return }
    draftDocument.flushDNSOnApply = enabled
  }

  func toggleComment(lineRange: ClosedRange<Int>) {
    guard let index = selectedLocalProfileIndex() else { return }
    let current = draftDocument.profiles[index].content
    let updated = HostsAggregator.toggleComment(in: current, lineRange: lineRange)
    updateProfileContent(id: draftDocument.profiles[index].id, content: updated)
  }

  func discardDraft() {
    draftDocument = savedDocument
    ensureValidSelection()
    recomputeDiagnostics()
    setStatus(
      DevPilotLanguage.text("已放弃未应用的草稿修改。", "Discarded unapplied draft changes."), isError: false)
  }

  func resetStore() async {
    guard !isBusy else { return }
    isBusy = true
    defer { isBusy = false }

    do {
      let empty = try await store.reset()
      savedDocument = empty
      draftDocument = empty
      storeNeedsReset = false
      selectedNodeID = hostsSystemNodeID
      recomputeDiagnostics()
      setStatus(
        DevPilotLanguage.text("已重置 Hosts 工作区。", "Reset the hosts workspace."), isError: false)
    } catch {
      setStatus(Self.errorMessage(error), isError: true)
    }
  }

  func selectNode(_ id: String) {
    guard selectedNodeID != id else { return }
    selectedNodeID = id
    recomputeDiagnostics()
  }

  // MARK: - Apply & Rollback Confirmation Flow

  func prepareApplyDiff() async {
    guard !isBusy else { return }
    guard !storeNeedsReset else {
      setStatus(
        DevPilotLanguage.text(
          "工作区数据异常，请先重置工作区后再应用。", "The workspace is damaged. Reset it before applying."),
        isError: true)
      return
    }
    guard pendingConfirmation == nil else {
      setStatus(
        DevPilotLanguage.text(
          "当前已有待确认的 Hosts 变更，请先处理。", "Review or cancel the pending hosts confirmation first."),
        isError: true)
      return
    }

    isBusy = true
    defer { isBusy = false }

    let baseline: HostsBaselineSnapshot
    do {
      baseline = try await Self.readBaseline(from: targetURL)
      systemBaseline = baseline
    } catch {
      setStatus(Self.errorMessage(error), isError: true)
      return
    }

    if baseline.isImmutable {
      setStatus(
        DevPilotLanguage.text(
          "目标 Hosts 文件设置了不可变标志，无法写入。", "The target hosts file is immutable and cannot be written."),
        isError: true)
      return
    }

    let proposedContent: String
    do {
      proposedContent = try HostsAggregator.aggregate(
        baselineText: baseline.decodedText,
        document: draftDocument
      )
    } catch {
      setStatus(Self.errorMessage(error), isError: true)
      return
    }

    var noticeParts: [String] = []
    if baseline.detectedEncoding != "UTF-8" || baseline.hadCRLF {
      let label = "preconv-\(baseline.sha256Hex.prefix(16))"
      do {
        try await store.savePreConversionBackupIfMissing(
          rawBytes: baseline.rawBytes,
          label: label
        )
        noticeParts.append(
          DevPilotLanguage.text(
            "检测到原始文件为 \(baseline.detectedEncoding)\(baseline.hadCRLF ? " / CRLF" : "")，已保留转换前原始备份。",
            "The original uses \(baseline.detectedEncoding)\(baseline.hadCRLF ? " / CRLF" : ""). A backup was saved before conversion."
          ))
      } catch {
        setStatus(
          DevPilotLanguage.text(
            "无法保存转换前原始备份，已中止应用。", "Could not save the pre-conversion backup. Applying was stopped."),
          isError: true)
        return
      }
    }

    do {
      let captured = try await store.captureOriginalBaselineIfMissing(
        rawBytes: baseline.rawBytes,
        sha256Hex: baseline.sha256Hex
      )
      hasOriginalBackup = await store.hasOriginalBackup()
      if captured {
        noticeParts.append(
          DevPilotLanguage.text(
            "首次写入前已建立只读原始基线备份。", "A read-only original backup was created before the first write."))
      }
    } catch {
      setStatus(
        DevPilotLanguage.text(
          "无法建立原始基线备份，已中止应用。", "Could not create the original backup. Applying was stopped."),
        isError: true)
      return
    }

    let proposedBytes = Data(proposedContent.utf8)
    if proposedBytes == baseline.rawBytes {
      do {
        try await store.save(draftDocument)
        savedDocument = draftDocument
        setStatus(
          DevPilotLanguage.text(
            "当前 /etc/hosts 已与方案一致，已保存配置（无需管理员授权）。",
            "/etc/hosts already matches the profiles. The workspace was saved without administrator authorization."
          ), isError: false)
      } catch {
        setStatus(Self.errorMessage(error), isError: true)
      }
      return
    }

    let diff = HostsAggregator.unifiedDiff(before: baseline.decodedText, after: proposedContent)
    let proposalID = UUID()
    let summary = DevPilotLanguage.text(
      "应用 Hosts 方案（+\(diff.addedCount) / -\(diff.removedCount)）",
      "Apply hosts profiles (+\(diff.addedCount) / -\(diff.removedCount))")
    if let confirmationStore {
      do {
        _ = try confirmationStore.present(
          owner: Self.confirmationOwner,
          proposal: summary,
          id: proposalID
        )
      } catch ConfirmationArbiterError.occupied {
        setStatus(
          DevPilotLanguage.text(
            "当前有其他待确认操作，请先完成或取消。", "Complete or cancel the other pending confirmation first."),
          isError: true)
        return
      } catch ConfirmationArbiterError.coolingDown {
        setStatus(
          DevPilotLanguage.text("操作过于频繁，请稍候再试。", "Please wait a moment before trying again."),
          isError: true)
        return
      } catch {
        setStatus(
          DevPilotLanguage.text("无法创建确认请求，请重试。", "Could not create the confirmation. Try again."),
          isError: true)
        return
      }
    }

    pendingConfirmation = HostsPendingApply(
      mode: .apply,
      proposedContent: proposedContent,
      expectedBeforeHash: baseline.sha256Hex,
      diff: diff,
      flushDNS: draftDocument.flushDNSOnApply,
      proposalID: proposalID,
      notice: noticeParts.isEmpty ? nil : noticeParts.joined(separator: " ")
    )
  }

  func prepareRestoreOriginalDiff() async {
    guard !isBusy else { return }
    guard pendingConfirmation == nil else {
      setStatus(
        DevPilotLanguage.text(
          "当前已有待确认的 Hosts 变更，请先处理。", "Review or cancel the pending hosts confirmation first."),
        isError: true)
      return
    }

    isBusy = true
    defer { isBusy = false }

    let original: HostsBaselineSnapshot?
    do {
      original = try await store.readOriginalBaseline()
    } catch {
      setStatus(Self.errorMessage(error), isError: true)
      return
    }
    guard let original else {
      hasOriginalBackup = false
      setStatus(
        DevPilotLanguage.text(
          "未找到原始 /etc/hosts 基线备份。", "The original /etc/hosts backup was not found."), isError: true)
      return
    }

    let live: HostsBaselineSnapshot
    do {
      live = try await Self.readBaseline(from: targetURL)
      systemBaseline = live
    } catch {
      setStatus(Self.errorMessage(error), isError: true)
      return
    }

    if live.isImmutable {
      setStatus(
        DevPilotLanguage.text(
          "目标 Hosts 文件设置了不可变标志，无法恢复。", "The target hosts file is immutable and cannot be restored."),
        isError: true)
      return
    }

    let proposedContent = original.decodedText
    if Data(proposedContent.utf8) == live.rawBytes {
      setStatus(
        DevPilotLanguage.text(
          "当前 /etc/hosts 已与原始备份一致（无需管理员授权）。",
          "/etc/hosts already matches the original backup. No administrator authorization is needed."
        ), isError: false)
      return
    }

    let diff = HostsAggregator.unifiedDiff(before: live.decodedText, after: proposedContent)
    let proposalID = UUID()
    let summary = DevPilotLanguage.text(
      "恢复原始 /etc/hosts（+\(diff.addedCount) / -\(diff.removedCount)）",
      "Restore original /etc/hosts (+\(diff.addedCount) / -\(diff.removedCount))")
    if let confirmationStore {
      do {
        _ = try confirmationStore.present(
          owner: Self.confirmationOwner,
          proposal: summary,
          id: proposalID
        )
      } catch ConfirmationArbiterError.occupied {
        setStatus(
          DevPilotLanguage.text(
            "当前有其他待确认操作，请先完成或取消。", "Complete or cancel the other pending confirmation first."),
          isError: true)
        return
      } catch ConfirmationArbiterError.coolingDown {
        setStatus(
          DevPilotLanguage.text("操作过于频繁，请稍候再试。", "Please wait a moment before trying again."),
          isError: true)
        return
      } catch {
        setStatus(
          DevPilotLanguage.text("无法创建确认请求，请重试。", "Could not create the confirmation. Try again."),
          isError: true)
        return
      }
    }

    var notice: String? = nil
    if original.detectedEncoding != "UTF-8" || original.hadCRLF {
      notice = DevPilotLanguage.text(
        "原始备份为 \(original.detectedEncoding)\(original.hadCRLF ? " / CRLF" : "")，恢复时将规范化为 UTF-8 / LF。",
        "The original backup uses \(original.detectedEncoding)\(original.hadCRLF ? " / CRLF" : ""). Restoring will normalize it to UTF-8 / LF."
      )
    }

    pendingConfirmation = HostsPendingApply(
      mode: .restoreOriginal,
      proposedContent: proposedContent,
      expectedBeforeHash: live.sha256Hex,
      diff: diff,
      flushDNS: draftDocument.flushDNSOnApply,
      proposalID: proposalID,
      notice: notice
    )
  }

  func confirmPendingApply() async {
    guard let pending = pendingConfirmation, !isBusy else { return }

    if let confirmationStore {
      do {
        _ = try confirmationStore.approve(proposalID: pending.proposalID, input: .button)
      } catch {
        pendingConfirmation = nil
        setStatus(
          DevPilotLanguage.text(
            "确认已失效，请重新预览差异后再试。", "The confirmation expired. Review the diff again."), isError: true)
        return
      }
    }

    isBusy = true
    defer { isBusy = false }

    do {
      let outcome = try await writer.apply(
        HostsWriteRequest(
          proposedContent: pending.proposedContent,
          expectedBeforeHash: pending.expectedBeforeHash,
          flushDNS: pending.flushDNS
        )
      )

      var saveWarning: String?
      if pending.mode == .apply {
        do {
          try await store.save(draftDocument)
          savedDocument = draftDocument
        } catch {
          saveWarning = DevPilotLanguage.text(
            "Hosts 已写入，但保存本地工作区记录失败。",
            "Hosts was updated, but the local workspace could not be saved.")
        }
      }

      pendingConfirmation = nil
      await reloadSystemBaseline(reportError: false)
      hasOriginalBackup = await store.hasOriginalBackup()
      recomputeDiagnostics()

      if let rawWarning = outcome.dnsFlushWarning {
        let warning = Self.dnsWarningMessage(rawWarning)
        setStatus(saveWarning.map { "\($0) \(warning)" } ?? warning, isError: false)
      } else if let saveWarning {
        setStatus(saveWarning, isError: true)
      } else {
        setStatus(
          pending.mode == .apply
            ? DevPilotLanguage.text("已应用到 /etc/hosts。", "Applied to /etc/hosts.")
            : DevPilotLanguage.text("已恢复原始 /etc/hosts。", "Restored the original /etc/hosts."),
          isError: false
        )
      }
    } catch {
      pendingConfirmation = nil
      setStatus(Self.errorMessage(error), isError: true)
    }
  }

  func cancelPendingConfirmation() {
    guard let pending = pendingConfirmation else { return }
    try? confirmationStore?.cancel(proposalID: pending.proposalID)
    pendingConfirmation = nil
  }

  // MARK: - Read-only Quick Helpers

  static func diagnosticMessage(_ diagnostic: HostsLineDiagnostic) -> String {
    guard DevPilotLanguage.current == .english else { return diagnostic.message }
    switch diagnostic.kind {
    case .invalidSyntax:
      return "Line \(diagnostic.lineNumber): invalid IP address, hostname, or record format."
    case .duplicateIPv4:
      return "Line \(diagnostic.lineNumber): repeated hostname in IPv4 records."
    case .duplicateIPv6:
      return "Line \(diagnostic.lineNumber): repeated hostname in IPv6 records."
    }
  }

  static func errorMessage(_ error: Error) -> String {
    guard DevPilotLanguage.current == .english else { return error.localizedDescription }
    if let error = error as? HostsReadError {
      switch error {
      case .unavailable: return "Cannot read the hosts file."
      case .isSymlink: return "Reading a symbolic link as the hosts file is not allowed."
      case .notRegularFile: return "The hosts path is not a regular file."
      case .tooLarge: return "The hosts file exceeds 5 MiB."
      case .unsupportedEncoding:
        return "The hosts file has an unsupported encoding or invalid bytes."
      case .containsNUL: return "The hosts file contains NUL bytes and cannot be read."
      }
    }
    if let error = error as? HostsStoreError {
      switch error {
      case .unsafeStorage: return "The workspace permissions are unsafe. The operation was stopped."
      case .invalidDocument: return "The hosts workspace is invalid and cannot be saved."
      case .readFailed: return "Cannot read the hosts workspace or backup."
      case .writeFailed: return "Cannot save the hosts workspace."
      case .backupFailed: return "Cannot save the hosts backup."
      }
    }
    if let error = error as? HostsAggregator.AggregationError {
      switch error {
      case .invalidDocument: return "The hosts profiles failed validation."
      case .invalidInput: return "The hosts content contains invalid bytes or reserved markers."
      case .payloadTooLarge: return "The combined hosts content exceeds 5 MiB."
      }
    }
    if let error = error as? HostsWriteError {
      switch error {
      case .payloadTooLarge: return "The hosts content exceeds 5 MiB. Nothing was written."
      case .invalidUTF8OrNUL:
        return "The hosts content has invalid UTF-8 or NUL bytes. Nothing was written."
      case .invalidExpectedHash: return "The baseline SHA-256 is invalid. Nothing was written."
      case .targetIsSymlink: return "The target hosts file is a symbolic link. Nothing was written."
      case .targetIsImmutable:
        return "The target hosts file is immutable (uchg/schg) and cannot be written."
      case .targetNotRegularFile:
        return "The target hosts path is not a regular file. Nothing was written."
      case .externalDriftDetected:
        return "System Hosts changed externally. Reload and review the diff again."
      case .stagedHashMismatch:
        return "The staged hosts file failed verification. The system file is unchanged."
      case .userCancelled:
        return "Administrator authorization was canceled. System Hosts is unchanged."
      case .stagingFailed: return "Cannot create a secure staging file. Writing was stopped."
      case .elevationFailed(let detail):
        return elevationErrorMessage(detail)
      }
    }
    return error.localizedDescription
  }

  private static func elevationErrorMessage(_ detail: String) -> String {
    let translations = [
      "路径参数必须为非空绝对路径，已拒绝写入。": "A nonempty absolute path is required. Nothing was written.",
      "路径参数包含非法字符，已拒绝写入。": "A path contains invalid characters. Nothing was written.",
      "路径参数不允许包含上级目录引用（..），已拒绝写入。":
        "Parent directory references (..) are not allowed. Nothing was written.",
      "写入临时 Hosts 文件失败，请检查目标目录权限后重试。":
        "Cannot write the temporary hosts file. Check directory permissions and try again.",
      "提权写入系统 Hosts 文件失败。": "Administrator authorization or writing System Hosts failed.",
      "等待管理员授权或写入 Hosts 超时，请重试。":
        "Administrator authorization or writing hosts timed out. Try again.",
      "无法启动系统授权进程。": "Cannot start administrator authorization.",
      "无法检查目标 Hosts 文件状态。": "Cannot inspect the target hosts file.",
      "读取目标 Hosts 文件失败。": "Cannot read the target hosts file.",
    ]
    if let translated = translations[detail] { return translated }
    if detail.hasPrefix("提权写入系统 Hosts 文件失败（退出码 ") {
      return detail.replacingOccurrences(
        of: "提权写入系统 Hosts 文件失败（退出码 ", with: "Administrator write failed (exit code "
      )
      .replacingOccurrences(of: "）。", with: ").")
    }
    if detail.hasPrefix("无法读取目标 Hosts 文件（errno ") {
      return detail.replacingOccurrences(
        of: "无法读取目标 Hosts 文件（errno ", with: "Cannot read the target hosts file (errno "
      )
      .replacingOccurrences(of: "）。", with: ").")
    }
    return detail.isEmpty ? "Administrator authorization or writing System Hosts failed." : detail
  }

  static func dnsWarningMessage(_ warning: String) -> String {
    guard DevPilotLanguage.current == .english else { return warning }
    switch warning {
    case HostsElevationScript.dnsHupWarningMessage:
      return "Hosts was updated, but mDNSResponder could not be refreshed. Try again manually."
    case HostsElevationScript.dscacheWarningMessage:
      return "Hosts was updated, but the DNS cache could not be flushed. Try again manually."
    default:
      return "Hosts was updated, but DNS refresh was incomplete. Try again manually."
    }
  }

  func quickSummary() -> (activeCount: Int, hasPendingDraft: Bool, activeTitles: [String]) {
    let active = effectivelyEnabledLocalProfiles()
    return (
      activeCount: active.count,
      hasPendingDraft: hasPendingDraft,
      activeTitles: active.map(\.title)
    )
  }

  func searchEnabledEntries(query: String) -> [(profileTitle: String, line: String)] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    var results: [(profileTitle: String, line: String)] = []
    let maxResults = needle.isEmpty ? 20 : 50

    for profile in effectivelyEnabledLocalProfiles() {
      let lines = profile.content.split(separator: "\n", omittingEmptySubsequences: true)
      for rawLine in lines {
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
        if needle.isEmpty || trimmed.lowercased().contains(needle)
          || profile.title.lowercased().contains(needle)
        {
          results.append((profileTitle: profile.title, line: trimmed))
          if results.count >= maxResults {
            return results
          }
        }
      }
    }
    return results
  }

  // MARK: - Ordered Tree Helpers

  func orderedFolders() -> [HostsProfileNode] {
    draftDocument.profiles
      .filter { $0.kind == .folder }
      .sorted(by: Self.sortNodes)
  }

  func orderedRootLocalProfiles() -> [HostsProfileNode] {
    draftDocument.profiles
      .filter { $0.kind == .local && $0.parentID == nil }
      .sorted(by: Self.sortNodes)
  }

  func orderedChildren(of folderID: UUID) -> [HostsProfileNode] {
    draftDocument.profiles
      .filter { $0.kind == .local && $0.parentID == folderID }
      .sorted(by: Self.sortNodes)
  }

  func isParentFolderDisabled(for node: HostsProfileNode) -> Bool {
    guard let parentID = node.parentID,
      let parent = draftDocument.profiles.first(where: { $0.id == parentID })
    else {
      return false
    }
    return !parent.isEnabled
  }

  // MARK: - Private Helpers

  private func reloadSystemBaseline(reportError: Bool) async {
    do {
      let snapshot = try await Self.readBaseline(from: targetURL)
      systemBaseline = snapshot
    } catch {
      systemBaseline = nil
      if reportError {
        setStatus(Self.errorMessage(error), isError: true)
      }
    }
  }

  private nonisolated static func readBaseline(from url: URL) async throws -> HostsBaselineSnapshot
  {
    try await Task.detached(priority: .userInitiated) {
      try HostsBaselineReader.read(from: url)
    }.value
  }

  private func recomputeDiagnostics() {
    diagnosticTask?.cancel()
    diagnosticGeneration &+= 1
    let currentGen = diagnosticGeneration

    let text: String
    if selectedNodeID == hostsSystemNodeID {
      text = systemBaseline?.decodedText ?? ""
    } else if let profile = selectedProfile, profile.kind == .local {
      text = profile.content
    } else {
      diagnostics = []
      return
    }

    if text.utf8.count <= HostsSizeCaps.maxRealtimeHighlightBytes {
      diagnostics = HostsAggregator.diagnose(text)
    } else {
      diagnosticTask = Task { [weak self] in
        let computed = await Task.detached(priority: .utility) {
          HostsAggregator.diagnose(text)
        }.value
        guard !Task.isCancelled, let self, self.diagnosticGeneration == currentGen else { return }
        self.diagnostics = computed
      }
    }
  }

  private func ensureValidSelection() {
    if selectedNodeID == hostsSystemNodeID {
      return
    }
    if let uuid = UUID(uuidString: selectedNodeID),
      draftDocument.profiles.contains(where: { $0.id == uuid })
    {
      return
    }
    selectedNodeID = hostsSystemNodeID
  }

  private func selectedLocalProfileIndex() -> Int? {
    guard selectedNodeID != hostsSystemNodeID,
      let uuid = UUID(uuidString: selectedNodeID),
      let index = draftDocument.profiles.firstIndex(where: { $0.id == uuid }),
      draftDocument.profiles[index].kind == .local
    else {
      return nil
    }
    return index
  }

  private func validatedTitle(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      setStatus(DevPilotLanguage.text("名称不能为空。", "Enter a name."), isError: true)
      return nil
    }
    guard trimmed.count <= HostsSizeCaps.maxTitleLength else {
      setStatus(
        DevPilotLanguage.text(
          "名称长度不能超过 \(HostsSizeCaps.maxTitleLength) 个字符。",
          "Names cannot exceed \(HostsSizeCaps.maxTitleLength) characters."), isError: true)
      return nil
    }
    guard
      !trimmed.unicodeScalars.contains(where: {
        CharacterSet.controlCharacters.contains($0) || $0.value == 0
      })
    else {
      setStatus(
        DevPilotLanguage.text("名称不能包含控制字符。", "Names cannot contain control characters."),
        isError: true)
      return nil
    }
    return trimmed
  }

  private func effectivelyEnabledLocalProfiles() -> [HostsProfileNode] {
    let byID = Dictionary(uniqueKeysWithValues: draftDocument.profiles.map { ($0.id, $0) })
    return draftDocument.profiles
      .filter { node in
        guard node.kind == .local, node.isEnabled else { return false }
        var cursor = node.parentID
        var visited: Set<UUID> = [node.id]
        while let parentID = cursor {
          guard !visited.contains(parentID), let parent = byID[parentID], parent.isEnabled else {
            return false
          }
          visited.insert(parentID)
          cursor = parent.parentID
        }
        return true
      }
      .sorted(by: Self.sortNodes)
  }

  private func setStatus(_ message: String?, isError: Bool) {
    statusMessage = message
    statusIsError = isError
  }

  private static func sortNodes(_ lhs: HostsProfileNode, _ rhs: HostsProfileNode) -> Bool {
    if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
    return lhs.id.uuidString < rhs.id.uuidString
  }

  private static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
    var total = 0
    var result = String.UnicodeScalarView()
    result.reserveCapacity(maxBytes)
    for scalar in text.unicodeScalars {
      let scalarBytes = scalar.utf8.count
      if total + scalarBytes > maxBytes {
        break
      }
      result.append(scalar)
      total += scalarBytes
    }
    return String(result)
  }
}
