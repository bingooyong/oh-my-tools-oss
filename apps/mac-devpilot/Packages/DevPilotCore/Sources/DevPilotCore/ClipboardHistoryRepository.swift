import CryptoKit
import Foundation

public enum ClipboardStorageMode: String, Codable, Sendable {
  case session
  case disk
}

public enum ClipboardRetention: String, CaseIterable, Codable, Sendable {
  case day
  case week
  case month

  public var interval: TimeInterval {
    switch self {
    case .day: 86_400
    case .week: 7 * 86_400
    case .month: 30 * 86_400
    }
  }
}

public enum ClipboardHistoryError: String, Error, Equatable, Sendable {
  case invalidText
  case invalidImage
  case capacityExceeded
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
  public let kind: ClipboardEntryKind
  public let text: String
  public let image: ClipboardImage?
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
    self.id = id
    self.kind = kind
    self.text = text
    self.image = image
    self.copiedAt = copiedAt
    self.sourceBundleID = sourceBundleID
    self.isPinned = isPinned
    self.isPersisted = isPersisted
    switch kind {
    case .text:
      cachedContentHashHex = Self.contentHashHex(forText: text)
    case .image:
      cachedContentHashHex = Self.contentHashHex(forImageData: image?.pngData ?? Data())
    }
  }

  public var displayTitle: String {
    switch kind {
    case .text:
      text
    case .image:
      if let image {
        "Image: \(image.pixelWidth)×\(image.pixelHeight) (\(Self.formattedByteSize(image.pngData.count)))"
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

  private let directory: URL
  private let now: @Sendable () -> Date
  private let newID: @Sendable () -> UUID
  private var mode = ClipboardStorageMode.session
  private var retention = ClipboardRetention.week
  private var entries: [ClipboardEntry] = []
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
  public func setMode(_ requested: ClipboardStorageMode) throws {
    try Task.checkCancellation()
    switch requested {
    case .session:
      guard mode == .disk else { return }
      try performStorageOperation {
        if let storage, storageFault == nil {
          try storage.apply(from: entries.filter(\.isPersisted), to: [])
        } else {
          storage = nil
          try ClipboardDiskStorage.removeExisting(directory: directory)
        }
      }
      entries.removeAll(where: \.isPersisted)
      storage = nil
      storageFault = nil
      mode = .session
    case .disk:
      guard mode != .disk || storageFault != nil else { return }
      let priorMode = mode
      mode = .disk
      // Release a failed connection before re-opening its exclusive database.
      storage = nil
      do {
        try performStorageOperation {
          let database = try ClipboardDiskStorage(directory: directory)
          let saved = try database.readEntries()
          let date = now()
          let activeSaved = trimmed(saved, date: date)
          let persistedHashes = Set(activeSaved.map(\.contentHashHex))
          let memory = entries.filter {
            !$0.isPersisted && !persistedHashes.contains($0.contentHashHex)
          }
          let merged = activeSaved + memory
          guard Set(merged.map(\.id)).count == merged.count else {
            throw ClipboardHistoryError.storageUnavailable
          }
          let pinnedEntries = merged.filter(\.isPinned)
          let pinnedImageBytes = pinnedEntries.reduce(0) { total, entry in
            total + (entry.image?.pngData.count ?? 0)
          }
          guard pinnedEntries.count <= Self.maximumPinnedEntries,
            pinnedImageBytes <= Self.maximumTotalImageBytes
          else {
            throw ClipboardHistoryError.storageUnavailable
          }
          let retained = trimmed(merged, date: date)
          try database.apply(from: saved, to: retained.filter(\.isPersisted))
          entries = retained
          storage = database
        }
      } catch let cancellation as CancellationError {
        mode = priorMode
        throw cancellation
      }
    }
  }

  public func setRetention(_ requested: ClipboardRetention) throws {
    try Task.checkCancellation()
    guard requested != retention else { return }
    let prior = retention
    retention = requested
    do {
      try commit(trimmed(entries, date: now()))
    } catch {
      retention = prior
      throw error
    }
  }

  public func list(
    query: String = "", pinnedOnly: Bool = false, kind: ClipboardEntryKind? = nil
  ) throws -> [ClipboardEntry] {
    if storageFault == nil {
      try commit(trimmed(entries, date: now()))
    }
    return entries.filter {
      (!pinnedOnly || $0.isPinned)
        && (kind == nil || $0.kind == kind)
        && ClipboardCapturePolicy.matchesSearch($0.searchableText, query: query)
    }
  }

  public func record(text: String, sourceBundleID: String? = nil) throws {
    try Task.checkCancellation()
    try checkStorage()
    guard ClipboardCapturePolicy.permitsText(text) else { throw ClipboardHistoryError.invalidText }

    let date = now()
    var next = trimmed(entries, date: date)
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
    let existing = next.firstIndex {
      $0.kind == .image && $0.contentHashHex == contentHash
        && $0.image?.pngData == canonicalImage.pngData
    }
    let previous = existing.map { next.remove(at: $0) }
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
      if let image = next[index].image {
        let pinnedImageBytes = next.reduce(0) { total, entry in
          entry.isPinned ? total + (entry.image?.pngData.count ?? 0) : total
        }
        if pinnedImageBytes + image.pngData.count > Self.maximumTotalImageBytes {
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

  public func clear(keepingPinned: Bool) throws {
    try commit(keepingPinned ? entries.filter(\.isPinned) : [], verifyingDisk: true)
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
      storage = try ClipboardDiskStorage.reset(directory: directory)
      entries.removeAll(where: \.isPersisted)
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

  private func trimmed(_ candidates: [ClipboardEntry], date: Date) -> [ClipboardEntry] {
    let boundary = date.addingTimeInterval(-retention.interval)
    var regularCount = 0
    var regularImageCount = 0
    var remainingTextBytes = Self.maximumTextBytes
    var remainingImageBytes = Self.maximumTotalImageBytes
    for entry in candidates where entry.isPinned {
      switch entry.kind {
      case .text:
        remainingTextBytes -= entry.text.utf8.count
      case .image:
        remainingImageBytes -= entry.image?.pngData.count ?? 0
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
        let imageBytes = entry.image?.pngData.count ?? 0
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
    if let storage {
      try performStorageOperation {
        try storage.apply(from: entries.filter(\.isPersisted), to: next.filter(\.isPersisted))
      }
    }
    entries = next
  }

  private func checkStorage() throws {
    if let storageFault { throw storageFault }
  }

  private func performStorageOperation(_ action: () throws -> Void) throws {
    do {
      try action()
      storageFault = nil
    } catch let cancellation as CancellationError {
      throw cancellation
    } catch {
      let failure = error as? ClipboardHistoryError ?? .storageUnavailable
      storageFault = failure
      throw failure
    }
  }
}
