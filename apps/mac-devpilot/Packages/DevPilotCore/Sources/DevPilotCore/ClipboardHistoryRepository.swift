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
  case capacityExceeded
  case entryNotFound
  case diskModeRequired
  case unsafeStorage
  case unsupportedSchema
  case storageUnavailable
}

public struct ClipboardEntry: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let text: String
  public internal(set) var copiedAt: Date
  public internal(set) var sourceBundleID: String?
  public internal(set) var isPinned: Bool
  public internal(set) var isPersisted: Bool

  public static func == (left: Self, right: Self) -> Bool {
    left.id == right.id && left.text.utf8.elementsEqual(right.text.utf8)
      && left.copiedAt == right.copiedAt && left.sourceBundleID == right.sourceBundleID
      && left.isPinned == right.isPinned && left.isPersisted == right.isPersisted
  }
}

/// Access to history, retention and disk transactions is serialized without suspension points.
public actor ClipboardHistoryRepository {
  static let maximumRegularEntries = 500
  static let maximumPinnedEntries = 50
  static let maximumTextBytes = 8 * 1024 * 1024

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
          let persistedTexts = Set(activeSaved.map { Data($0.text.utf8) })
          let memory = entries.filter {
            !$0.isPersisted && !persistedTexts.contains(Data($0.text.utf8))
          }
          let merged = activeSaved + memory
          guard Set(merged.map(\.id)).count == merged.count else {
            throw ClipboardHistoryError.storageUnavailable
          }
          guard merged.lazy.filter(\.isPinned).count <= Self.maximumPinnedEntries else {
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

  public func list(query: String = "", pinnedOnly: Bool = false) throws -> [ClipboardEntry] {
    if storageFault == nil {
      try commit(trimmed(entries, date: now()))
    }
    return entries.filter {
      (!pinnedOnly || $0.isPinned) && ClipboardCapturePolicy.matchesSearch($0.text, query: query)
    }
  }

  public func record(text: String, sourceBundleID: String? = nil) throws {
    try Task.checkCancellation()
    try checkStorage()
    guard ClipboardCapturePolicy.permitsText(text) else { throw ClipboardHistoryError.invalidText }

    let date = now()
    var next = trimmed(entries, date: date)
    let existing = next.firstIndex { $0.text.utf8.elementsEqual(text.utf8) }
    let previous = existing.map { next.remove(at: $0) }
    let id = previous?.id ?? newID()
    guard !next.contains(where: { $0.id == id }), date.timeIntervalSinceReferenceDate.isFinite
    else {
      throw ClipboardHistoryError.storageUnavailable
    }
    let entry = ClipboardEntry(
      id: id, text: text, copiedAt: date,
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
    if pinned && !next[index].isPinned
      && next.lazy.filter(\.isPinned).count >= Self.maximumPinnedEntries
    {
      throw ClipboardHistoryError.capacityExceeded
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
    var remaining = Self.maximumTextBytes
    for entry in candidates where entry.isPinned {
      remaining -= entry.text.utf8.count
    }
    return candidates.sorted(by: Self.ordered).filter { entry in
      if entry.isPinned { return true }
      guard entry.copiedAt > boundary, regularCount < Self.maximumRegularEntries else {
        return false
      }
      guard entry.text.utf8.count <= remaining else {
        // Once this item must be evicted, all older regular items go with it.
        remaining = 0
        return false
      }
      regularCount += 1
      remaining -= entry.text.utf8.count
      return true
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
