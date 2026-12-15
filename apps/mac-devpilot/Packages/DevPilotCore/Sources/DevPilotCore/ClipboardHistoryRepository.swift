import CryptoKit
import Foundation

public enum ClipboardStorageMode: String, Codable, Sendable {
  case session
  case disk
}

public enum ClipboardRetention: String, CaseIterable, Codable, Sendable {
  case day, threeDays, week, fortnight, month, sixtyDays, ninetyDays, halfYear, year, forever

  public var days: Int? {
    switch self {
    case .day: 1
    case .threeDays: 3
    case .week: 7
    case .fortnight: 14
    case .month: 30
    case .sixtyDays: 60
    case .ninetyDays: 90
    case .halfYear: 180
    case .year: 365
    case .forever: nil
    }
  }

  public var interval: TimeInterval {
    days.map { Double($0) * 86_400 } ?? .infinity
  }
}

public enum ClipboardHistoryError: String, Error, Equatable, Sendable {
  case invalidText
  case invalidImage
  case capacityExceeded
  case stalePreview
  case entryNotFound
  case diskModeRequired
  case unsafeStorage
  case unsupportedSchema
  case storageUnavailable
}

public enum ClipboardEntryKind: String, Codable, Sendable {
  case text
  case image
}

public struct ClipboardImage: Equatable, Sendable {
  public let pngData: Data
  public let pixelWidth: Int
  public let pixelHeight: Int
  public let sha256Hex: String

  public init(pngData: Data, pixelWidth: Int, pixelHeight: Int, sha256Hex: String? = nil) {
    self.pngData = pngData
    self.pixelWidth = pixelWidth
    self.pixelHeight = pixelHeight
    self.sha256Hex = sha256Hex ?? Self.sha256Hex(of: pngData)
  }

  static func sha256Hex(of data: Data) -> String {
    Self.hexString(SHA256.hash(data: data))
  }

  fileprivate static func hexString(_ digest: SHA256.Digest) -> String {
    let hexDigits = Array("0123456789abcdef".utf8)
    var bytes: [UInt8] = []
    bytes.reserveCapacity(64)
    for byte in digest {
      bytes.append(hexDigits[Int(byte >> 4)])
      bytes.append(hexDigits[Int(byte & 0x0F)])
    }
    return String(decoding: bytes, as: UTF8.self)
  }
}

public struct ClipboardEntry: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let category: ClipboardContentCategory
  public let kind: ClipboardEntryKind
  public let text: String
  public let image: ClipboardImage?
  public let contentBytes: Int
  public let imageWidth: Int
  public let imageHeight: Int
  public internal(set) var copiedAt: Date
  public internal(set) var sourceBundleID: String?
  public internal(set) var isPinned: Bool
  public internal(set) var isPersisted: Bool
  private let cachedContentHashHex: String

  public init(
    id: UUID,
    kind: ClipboardEntryKind = .text,
    text: String = "",
    image: ClipboardImage? = nil,
    copiedAt: Date,
    sourceBundleID: String? = nil,
    isPinned: Bool = false,
    isPersisted: Bool = false
  ) {
    self.init(
      id: id, kind: kind, text: text, image: image, copiedAt: copiedAt,
      sourceBundleID: sourceBundleID, isPinned: isPinned, isPersisted: isPersisted,
      contentBytes: image?.pngData.count ?? text.utf8.count,
      imageWidth: image?.pixelWidth ?? 0, imageHeight: image?.pixelHeight ?? 0,
      contentHashHex: kind == .text
        ? Self.contentHashHex(forText: text)
        : Self.contentHashHex(forImageData: image?.pngData ?? Data()))
  }

  init(
    id: UUID, kind: ClipboardEntryKind, text: String, image: ClipboardImage?, copiedAt: Date,
    sourceBundleID: String?, isPinned: Bool, isPersisted: Bool, contentBytes: Int,
    imageWidth: Int, imageHeight: Int, contentHashHex: String
  ) {
    self.id = id
    self.category = kind == .image ? .image : .classify(text)
    self.kind = kind
    self.text = text
    self.image = image
    self.copiedAt = copiedAt
    self.sourceBundleID = sourceBundleID
    self.isPinned = isPinned
    self.isPersisted = isPersisted
    self.contentBytes = contentBytes
    self.imageWidth = imageWidth
    self.imageHeight = imageHeight
    self.cachedContentHashHex = contentHashHex
  }

  func withImage(_ image: ClipboardImage?) -> Self {
    Self(
      id: id, kind: kind, text: text, image: image, copiedAt: copiedAt,
      sourceBundleID: sourceBundleID, isPinned: isPinned, isPersisted: isPersisted,
      contentBytes: contentBytes, imageWidth: imageWidth, imageHeight: imageHeight,
      contentHashHex: contentHashHex)
  }

  func withoutPersistedImage() -> Self {
    isPersisted && image != nil ? withImage(nil) : self
  }

  public var displayTitle: String {
    switch kind {
    case .text:
      text
    case .image:
      if imageWidth > 0 && imageHeight > 0 {
        "Image: \(imageWidth)×\(imageHeight) (\(Self.formattedByteSize(contentBytes)))"
      } else {
        "Image"
      }
    }
  }

  public var searchableText: String {
    switch kind {
    case .text:
      text
    case .image:
      "\(displayTitle) 图片 image png \(sourceBundleID ?? "")"
    }
  }

  public var contentHashHex: String {
    cachedContentHashHex
  }

  public static func formattedByteSize(_ byteCount: Int) -> String {
    let count = max(0, byteCount)
    if count < 1024 {
      return "\(count) B"
    }
    let locale = Locale(identifier: "en_US_POSIX")
    if count < 1_048_576 {
      if count.isMultiple(of: 1024) {
        return "\(count / 1024) KB"
      }
      return String(format: "%.1f KB", locale: locale, Double(count) / 1024.0)
    }
    return String(format: "%.1f MB", locale: locale, Double(count) / 1_048_576.0)
  }

  static func contentHashHex(forText text: String) -> String {
    domainSeparatedSHA256Hex(prefix: "text:", payload: Data(text.utf8))
  }

  static func contentHashHex(forImageData data: Data) -> String {
    domainSeparatedSHA256Hex(prefix: "image:", payload: data)
  }

  private static func domainSeparatedSHA256Hex(prefix: String, payload: Data) -> String {
    var hasher = SHA256()
    hasher.update(data: Data(prefix.utf8))
    hasher.update(data: payload)
    return ClipboardImage.hexString(hasher.finalize())
  }

  public static func == (left: Self, right: Self) -> Bool {
    left.id == right.id && left.kind == right.kind
      && left.text.utf8.elementsEqual(right.text.utf8) && left.image == right.image
      && left.contentBytes == right.contentBytes && left.imageWidth == right.imageWidth
      && left.imageHeight == right.imageHeight && left.contentHashHex == right.contentHashHex
      && left.copiedAt == right.copiedAt && left.sourceBundleID == right.sourceBundleID
      && left.isPinned == right.isPinned && left.isPersisted == right.isPersisted
  }
}

/// Access to history, retention and disk transactions is serialized without suspension points.
public actor ClipboardHistoryRepository {
  static let maximumRegularEntries = 500
  static let maximumPinnedEntries = 50
  static let maximumTextBytes = 8 * 1024 * 1024
  static let maximumImageEntries = 100
  static let maximumTotalImageBytes = 64 * 1024 * 1024

  public static let libraryEntries = 50_000
  public static let libraryTextBytes = 64 * 1024 * 1024
  public static let libraryImageBytes = 1024 * 1024 * 1024
  public static let defaultDiskLimitMiB = 128
  public static let diskLimitMiBRange = 16...1024

  private let directory: URL
  private let now: @Sendable () -> Date
  private let newID: @Sendable () -> UUID
  private var mode = ClipboardStorageMode.session
  public private(set) var retention = ClipboardRetention.week
  private var revision: UInt64 = 0
  private var entries: [ClipboardEntry] = [] {
    didSet { revision &+= 1 }
  }
  private var diskLimitMiB = defaultDiskLimitMiB
  private var storage: ClipboardDiskStorage?
  private var storageFault: ClipboardHistoryError?

  public init(
    directory: URL, now: @escaping @Sendable () -> Date = Date.init,
    newID: @escaping @Sendable () -> UUID = UUID.init
  ) {
    self.directory = directory
    self.now = now
    self.newID = newID
  }

  /// Leaving disk mode clears persisted history. Callers must get explicit user confirmation.
  public func setMode(_ requested: ClipboardStorageMode, confirming savedIDs: Set<UUID>? = nil)
    throws
  {
    try Task.checkCancellation()
    switch requested {
    case .session:
      guard mode == .disk else { return }
      // Only an explicit reset may replace a faulted store.
      try checkStorage()
      let sessionPolicy: ClipboardRetention = retention == .forever ? .week : retention
      let remaining = trimmed(
        entries.filter { !$0.isPersisted }, date: now(), policy: sessionPolicy)
      if let savedIDs {
        guard savedIDs == Set(entries.map(\.id)).subtracting(remaining.map(\.id)) else {
          throw ClipboardHistoryError.stalePreview
        }
      }
      try performStorageOperation {
        guard let storage else { throw ClipboardHistoryError.storageUnavailable }
        try storage.applyHistory(from: entries, to: [])
      }
      entries = remaining
      storage = nil
      storageFault = nil
      mode = .session
      retention = sessionPolicy
    case .disk:
      guard mode != .disk || storageFault != nil else { return }
      let priorMode = mode
      let priorRetention = retention
      mode = .disk
      // Release a failed connection before re-opening its exclusive database.
      storage = nil
      do {
        try performStorageOperation {
          let database = try ClipboardDiskStorage(directory: directory, limitMiB: diskLimitMiB)
          let saved = try database.readEntries()
          // A restored preferences file must never expire a permanent library.
          if database.isPermanent { retention = .forever }
          let date = now()
          let activeSaved = trimmed(saved, date: date)
          // Verify only the disk payloads that would displace a live session image.
          let sessionImages = entries.filter { !$0.isPersisted && $0.kind == .image }
          if !sessionImages.isEmpty {
            let hashes = Set(sessionImages.map(\.contentHashHex))
            for row in activeSaved where row.kind == .image && hashes.contains(row.contentHashHex) {
              let stored = try database.image(for: row)
              guard sessionImages.contains(where: { $0.image == stored }) else {
                throw ClipboardHistoryError.storageUnavailable
              }
            }
          }
          let persistedHashes = Set(activeSaved.map(\.contentHashHex))
          let memory = entries.filter {
            !$0.isPersisted && !persistedHashes.contains($0.contentHashHex)
          }
          let merged = activeSaved + memory
          guard Set(merged.map(\.id)).count == merged.count else {
            throw ClipboardHistoryError.storageUnavailable
          }
          // Session pins may coexist with a full permanent library until explicitly saved.
          if retention != .forever && !Self.pinsFit(merged) {
            throw ClipboardHistoryError.storageUnavailable
          }
          let retained = trimmed(merged, date: date)
          try validateLibraryCapacity(retained)
          try database.startPaging(saved)
          try database.applyHistory(
            from: saved, to: retained, permanent: retention == .forever)
          entries = retained
          storage = database
        }
      } catch let cancellation as CancellationError {
        mode = priorMode
        retention = priorRetention
        throw cancellation
      } catch {
        retention = priorRetention
        throw error
      }
    }
  }

  public func sessionRemovals() throws -> [ClipboardEntry] {
    try checkStorage()
    let sessionPolicy: ClipboardRetention = retention == .forever ? .week : retention
    let remaining = trimmed(entries.filter { !$0.isPersisted }, date: now(), policy: sessionPolicy)
    let ids = Set(remaining.map(\.id))
    return entries.filter { !ids.contains($0.id) }
  }

  public func setDiskLimitMiB(_ value: Int) throws {
    try Task.checkCancellation()
    guard Self.diskLimitMiBRange.contains(value) else {
      throw ClipboardHistoryError.capacityExceeded
    }
    guard value != diskLimitMiB else { return }
    if let storage {
      try checkStorage()
      try performStorageOperation { try storage.setLimitMiB(value) }
    }
    diskLimitMiB = value
  }

  public func diskUsage() throws -> ClipboardDiskUsage? {
    try checkStorage()
    var result: ClipboardDiskUsage?
    try performStorageOperation { result = try storage?.usage() }
    return result
  }

  public func previewRetention(_ requested: ClipboardRetention) throws -> ClipboardRetentionPreview
  {
    try checkStorage()
    return preview(requested, at: now())
  }

  private func preview(_ requested: ClipboardRetention, at date: Date) -> ClipboardRetentionPreview
  {
    let retained = Set(trimmed(entries, date: date, policy: requested).map(\.id))
    let removed = entries.filter { !retained.contains($0.id) }
    return ClipboardRetentionPreview(
      retention: requested, removals: Set(removed.map(\.id)),
      bytes: removed.reduce(0) { $0 + $1.contentBytes })
  }

  public func setRetention(
    _ requested: ClipboardRetention, confirming expected: ClipboardRetentionPreview? = nil
  ) throws {
    try Task.checkCancellation()
    guard requested != retention else { return }
    let date = now()
    if let expected {
      guard expected == preview(requested, at: date) else {
        throw ClipboardHistoryError.stalePreview
      }
    } else if (retention == .forever && mode == .disk) || preview(requested, at: date).count > 0 {
      throw ClipboardHistoryError.stalePreview
    }
    guard requested == .forever || Self.pinsFit(entries) else {
      throw ClipboardHistoryError.capacityExceeded
    }
    let prior = retention
    retention = requested
    do {
      try commit(trimmed(entries, date: date), verifyingDisk: true)
    } catch {
      retention = prior
      throw error
    }
  }

  public func snapshot() throws -> (
    entries: [ClipboardEntry], disk: ClipboardDiskUsage?, retention: ClipboardRetention,
    usage: ClipboardUsage
  ) {
    try expireTimedEntries()
    let rows = entries
    return (rows, try diskUsage(), retention, ClipboardUsage(rows))
  }

  public func list(
    query: String = "", pinnedOnly: Bool = false, kind: ClipboardEntryKind? = nil
  ) throws -> [ClipboardEntry] {
    try expireTimedEntries()
    let filter = ClipboardPageFilter(query: query, pinnedOnly: pinnedOnly, kind: kind)
    let matching = entries.filter(filter.matches)
    guard storageFault == nil, let storage else { return matching }
    return try performStorageOperation {
      try matching.map { entry in
        if entry.isPersisted && entry.kind == .image {
          return entry.withImage(try storage.image(for: entry))
        }
        return entry
      }
    }
  }

  public func page(
    offset: Int, limit: Int, query: String, pinnedOnly: Bool, kind: ClipboardEntryKind?,
    category: ClipboardContentCategory?, sourceKey: String?, since: Date?
  ) throws -> (entries: [ClipboardEntry], total: Int, revision: UInt64) {
    try Task.checkCancellation()
    try expireTimedEntries()
    let filter = ClipboardPageFilter(
      query: query, pinnedOnly: pinnedOnly, kind: kind, category: category,
      sourceKey: sourceKey, since: since)
    let start = max(0, offset)
    let count = max(0, limit)
    if storageFault == nil, let storage {
      return try performStorageOperation {
        let result = try storage.page(offset: start, limit: count, filter: filter)
        return (result.entries, result.total, revision)
      }
    }
    let matching = entries.filter(filter.matches)
    return (Array(matching.dropFirst(start).prefix(count)), matching.count, revision)
  }

  public func image(id: UUID) throws -> ClipboardImage {
    try Task.checkCancellation()
    try expireTimedEntries()
    let entry = entries[try indexOf(id, in: entries)]
    guard entry.kind == .image,
      entry.isPinned || retention == .forever
        || entry.copiedAt > now().addingTimeInterval(-retention.interval)
    else { throw ClipboardHistoryError.entryNotFound }
    return try resolveImage(entry)
  }

  private func resolveImage(_ entry: ClipboardEntry) throws -> ClipboardImage {
    if let image = entry.image { return image }
    try checkStorage()
    guard let storage else { throw ClipboardHistoryError.storageUnavailable }
    return try performStorageOperation { try storage.image(for: entry) }
  }

  private func expireTimedEntries() throws {
    if storageFault == nil && retention != .forever {
      try commit(trimmed(entries, date: now()))
    }
  }

  public func record(text: String, sourceBundleID: String? = nil) throws {
    try Task.checkCancellation()
    try checkStorage()
    guard ClipboardCapturePolicy.permitsText(text) else { throw ClipboardHistoryError.invalidText }

    let date = now()
    var next = retention == .forever ? entries : trimmed(entries, date: date)
    let existing = next.firstIndex {
      $0.kind == .text && $0.text.utf8.elementsEqual(text.utf8)
    }
    let previous = existing.map { next.remove(at: $0) }
    let id = previous?.id ?? newID()
    guard !next.contains(where: { $0.id == id }), date.timeIntervalSinceReferenceDate.isFinite
    else {
      throw ClipboardHistoryError.storageUnavailable
    }
    let entry = ClipboardEntry(
      id: id, kind: .text, text: text, image: nil, copiedAt: date,
      sourceBundleID: Self.validBundleID(sourceBundleID),
      isPinned: previous?.isPinned ?? false, isPersisted: mode == .disk)
    next.append(entry)
    next = trimmed(next, date: date)
    guard next.contains(where: { $0.id == entry.id }) else {
      throw ClipboardHistoryError.capacityExceeded
    }
    try commit(next)
  }

  public func record(image: ClipboardImage, sourceBundleID: String? = nil) throws {
    try Task.checkCancellation()
    try checkStorage()
    guard
      ClipboardCapturePolicy.permitsImage(
        pngData: image.pngData, pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight)
    else {
      throw ClipboardHistoryError.invalidImage
    }

    let canonicalImage = ClipboardImage(
      pngData: image.pngData, pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight)
    let date = now()
    var next = trimmed(entries, date: date)
    let contentHash = ClipboardEntry.contentHashHex(forImageData: canonicalImage.pngData)
    let existing = next.firstIndex { $0.kind == .image && $0.contentHashHex == contentHash }
    let previous = existing.map { next.remove(at: $0) }
    if let previous {
      let priorImage = try resolveImage(previous)
      guard priorImage.pngData == canonicalImage.pngData else {
        throw ClipboardHistoryError.storageUnavailable
      }
    }
    let id = previous?.id ?? newID()
    guard !next.contains(where: { $0.id == id }), date.timeIntervalSinceReferenceDate.isFinite
    else {
      throw ClipboardHistoryError.storageUnavailable
    }
    let entry = ClipboardEntry(
      id: id, kind: .image, text: "", image: canonicalImage, copiedAt: date,
      sourceBundleID: Self.validBundleID(sourceBundleID),
      isPinned: previous?.isPinned ?? false, isPersisted: mode == .disk)
    next.append(entry)
    next = trimmed(next, date: date)
    guard next.contains(where: { $0.id == entry.id }) else {
      throw ClipboardHistoryError.capacityExceeded
    }
    try commit(next)
  }

  public func setPinned(_ pinned: Bool, id: UUID) throws {
    let date = now()
    var next = trimmed(entries, date: date)
    let index = try indexOf(id, in: next)
    if pinned && !next[index].isPinned {
      if next.lazy.filter(\.isPinned).count >= Self.maximumPinnedEntries {
        throw ClipboardHistoryError.capacityExceeded
      }
      if next[index].kind == .image {
        let pinnedImageBytes = next.reduce(0) { total, entry in
          entry.isPinned && entry.kind == .image ? total + entry.contentBytes : total
        }
        if pinnedImageBytes + next[index].contentBytes > Self.maximumTotalImageBytes {
          throw ClipboardHistoryError.capacityExceeded
        }
      }
    }
    next[index].isPinned = pinned
    try commit(trimmed(next, date: date))
  }

  public func delete(id: UUID) throws {
    try commit(entries.filter { $0.id != id })
  }

  public func clear(keepingPinned: Bool, confirming ids: Set<UUID>? = nil) throws {
    if let ids, ids != Set(entries.filter { !keepingPinned || !$0.isPinned }.map(\.id)) {
      throw ClipboardHistoryError.stalePreview
    }
    try commit(keepingPinned ? entries.filter(\.isPinned) : [], verifyingDisk: true)
  }

  public func cleanDisk(
    sourceKey: String?, category: ClipboardContentCategory?, includingPinned: Bool,
    confirming: [ClipboardEntry]
  ) throws {
    try Task.checkCancellation()
    guard mode == .disk else { throw ClipboardHistoryError.diskModeRequired }
    try checkStorage()
    let matching = entries.filter {
      $0.isPersisted && (includingPinned || !$0.isPinned)
        && (sourceKey == nil || $0.sourceKey == sourceKey)
        && (category == nil || $0.category == category)
    }
    let confirmed = confirming.map { $0.withoutPersistedImage() }.sorted(by: Self.ordered)
    guard matching == confirmed else { throw ClipboardHistoryError.stalePreview }
    let ids = Set(matching.map(\.id))
    try commit(entries.filter { !ids.contains($0.id) }, verifyingDisk: true)
  }

  public func saveToDisk(id: UUID) throws {
    guard mode == .disk else { throw ClipboardHistoryError.diskModeRequired }
    var next = trimmed(entries, date: now())
    let index = try indexOf(id, in: next)
    next[index].isPersisted = true
    try commit(next)
  }

  /// Reinitializes the selected disk store after the user explicitly confirms reset.
  public func resetDisk() throws {
    try Task.checkCancellation()
    guard mode == .disk else { throw ClipboardHistoryError.diskModeRequired }
    if storageFault == nil {
      try commit(entries.filter { !$0.isPersisted }, verifyingDisk: true)
      return
    }
    storage = nil
    try performStorageOperation {
      let database = try ClipboardDiskStorage.reset(directory: directory)
      try database.setLimitMiB(diskLimitMiB)
      let session = entries.filter { !$0.isPersisted }
      if retention == .forever { try database.applyHistory(from: [], to: [], permanent: true) }
      try database.startPaging(session)
      storage = database
      entries = session
    }
  }

  static func validBundleID(_ id: String?) -> String? {
    guard let id, !id.isEmpty, id.utf8.count <= 255,
      id.utf8.allSatisfy({
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
          || $0 == 45 || $0 == 46
      })
    else { return nil }
    return id
  }

  static func ordered(_ left: ClipboardEntry, _ right: ClipboardEntry) -> Bool {
    if left.copiedAt != right.copiedAt { return left.copiedAt > right.copiedAt }
    return left.id.uuidString < right.id.uuidString
  }

  private func indexOf(_ id: UUID, in entries: [ClipboardEntry]) throws -> Int {
    guard let index = entries.firstIndex(where: { $0.id == id }) else {
      throw ClipboardHistoryError.entryNotFound
    }
    return index
  }

  private static func pinsFit(_ rows: [ClipboardEntry]) -> Bool {
    let pins = rows.filter(\.isPinned)
    let bytes = pins.lazy.filter { $0.kind == .image }.reduce(0) { $0 + $1.contentBytes }
    return pins.count <= maximumPinnedEntries && bytes <= maximumTotalImageBytes
  }

  private func validateLibraryCapacity(_ candidates: [ClipboardEntry]) throws {
    guard retention == .forever, mode == .disk else { return }
    guard Self.pinsFit(candidates.filter(\.isPersisted)) else {
      throw ClipboardHistoryError.capacityExceeded
    }
    var text = 0
    var images = 0
    var saved = 0
    for entry in candidates where entry.isPersisted {
      saved += 1
      if entry.kind == .image { images += entry.contentBytes } else { text += entry.contentBytes }
    }
    guard saved <= Self.libraryEntries, text <= Self.libraryTextBytes,
      images <= Self.libraryImageBytes
    else { throw ClipboardHistoryError.capacityExceeded }
  }

  private func trimmed(
    _ candidates: [ClipboardEntry], date: Date, policy: ClipboardRetention? = nil
  ) -> [ClipboardEntry] {
    let selected = policy ?? retention
    if selected == .forever, mode == .disk { return candidates.sorted(by: Self.ordered) }
    let boundary = date.addingTimeInterval(-selected.interval)
    var regularCount = 0
    var regularImageCount = 0
    var remainingTextBytes = Self.maximumTextBytes
    var remainingImageBytes = Self.maximumTotalImageBytes
    for entry in candidates where entry.isPinned {
      switch entry.kind {
      case .text:
        remainingTextBytes -= entry.text.utf8.count
      case .image:
        remainingImageBytes -= entry.contentBytes
      }
    }
    return candidates.sorted(by: Self.ordered).filter { entry in
      if entry.isPinned { return true }
      guard entry.copiedAt > boundary, regularCount < Self.maximumRegularEntries else {
        return false
      }
      switch entry.kind {
      case .text:
        guard entry.text.utf8.count <= remainingTextBytes else {
          // Once this item must be evicted, all older regular text items go with it.
          remainingTextBytes = 0
          return false
        }
        regularCount += 1
        remainingTextBytes -= entry.text.utf8.count
        return true
      case .image:
        guard regularImageCount < Self.maximumImageEntries else {
          return false
        }
        let imageBytes = entry.contentBytes
        guard imageBytes <= remainingImageBytes else {
          // Once this image must be evicted, all older regular images go with it.
          remainingImageBytes = 0
          return false
        }
        regularCount += 1
        regularImageCount += 1
        remainingImageBytes -= imageBytes
        return true
      }
    }
  }

  private func commit(_ next: [ClipboardEntry], verifyingDisk: Bool = false) throws {
    try Task.checkCancellation()
    try checkStorage()
    guard verifyingDisk || next != entries else { return }
    try validateLibraryCapacity(next)
    if let storage {
      try performStorageOperation {
        try storage.applyHistory(
          from: entries, to: next, permanent: retention == .forever)
      }
    }
    entries = next.map { $0.withoutPersistedImage() }
  }

  private func checkStorage() throws {
    if let storageFault { throw storageFault }
  }

  private func performStorageOperation<T>(_ action: () throws -> T) throws -> T {
    do {
      let result = try action()
      storageFault = nil
      return result
    } catch let cancellation as CancellationError {
      throw cancellation
    } catch {
      let failure = error as? ClipboardHistoryError ?? .storageUnavailable
      if failure != .capacityExceeded || storage == nil { storageFault = failure }
      throw failure
    }
  }
}
