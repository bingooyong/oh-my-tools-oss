import Darwin
import Foundation
import SQLite3
import Testing
import os

@testable import DevPilotCore

@Suite("Clipboard history and privacy", .serialized)
struct ClipboardHistoryTests {
  private func fixture() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-clipboard-test-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root.appendingPathComponent("Clipboard", isDirectory: true)
  }

  private func root(of directory: URL) -> URL { directory.deletingLastPathComponent() }

  private func database(in directory: URL) -> URL {
    directory.appendingPathComponent(ClipboardDiskStorage.databaseName)
  }

  @Test func directoryLockEndsWithStoreEvenWhenDescriptorWasDuplicated() throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let duplicate: Int32
    do {
      let store = try ClipboardDiskStorage(directory: directory)
      duplicate = try withExtendedLifetime(store) {
        var lock = stat()
        try #require(lstat(directory.appendingPathComponent(".lock").path, &lock) == 0)
        // Model the transient extra reference created by a concurrent spawn, without
        // launching a child or depending on scheduler timing. Only match this fixture.
        let fd = try #require((0..<getdtablesize()).first { candidate in
          var info = stat()
          return fstat(candidate, &info) == 0 && info.st_dev == lock.st_dev && info.st_ino == lock.st_ino
        })
        let copy = fcntl(fd, F_DUPFD_CLOEXEC, 0)
        try #require(copy >= 0)
        #expect(throws: ClipboardHistoryError.unsafeStorage) {
          _ = try ClipboardDiskStorage(directory: directory)
        }
        return copy
      }
    }
    defer { close(duplicate) }
    _ = try ClipboardDiskStorage(directory: directory)
  }

  private func resetStage(in directory: URL, marker: String? = nil) throws -> URL {
    let staging = directory.appendingPathComponent(ClipboardDiskStorage.resetDirectoryName)
    try FileManager.default.createDirectory(
      at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    if let marker {
      try FileManager.default.createDirectory(
        at: staging.appendingPathComponent(marker), withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
    }
    return staging
  }

  private func writePrivate(_ data: Data, to url: URL) throws {
    try data.write(to: url)
    try #require(chmod(url.path, 0o600) == 0)
  }

  private func prepareReplacement(in staging: URL) throws {
    let store = try ClipboardDiskStorage(directory: staging)
    try #require(store.readEntries().isEmpty)
    var status = stat()
    try #require(lstat(database(in: staging).path, &status) == 0)
    let identity = Data("\(status.st_dev):\(status.st_ino)\n".utf8)
    try writePrivate(identity, to: staging.appendingPathComponent(".prepared"))
  }

  private func entries(
    from repository: ClipboardHistoryRepository
  ) async throws -> [ClipboardEntry] {
    try await repository.list()
  }

  @Test func sessionIsMemoryOnlyAndUsesExactBytesAndCaseInsensitiveSearch() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 1_000_000))
    let repository = ClipboardHistoryRepository(
      directory: directory, now: { clock.withLock { $0 } })
    let original = "  中文 /a/CAFÉ;\n"
    let decomposed = original.decomposedStringWithCanonicalMapping
    try await repository.record(text: original, sourceBundleID: "com.example.One")
    let first = try #require(await repository.list().first)
    clock.withLock { $0 += 1 }
    try await repository.record(text: decomposed)
    try await repository.setPinned(true, id: first.id)
    clock.withLock { $0 += 1 }
    try await repository.record(text: original, sourceBundleID: "com.example.Two")

    let found = try await repository.list(query: "中文 /a/café;")
    #expect(found.count == 2)
    #expect(found.first?.id == first.id)
    #expect(found.first?.isPinned == true)
    #expect(found.first?.sourceBundleID == "com.example.Two")
    #expect(found.map { Data($0.text.utf8) } == [Data(original.utf8), Data(decomposed.utf8)])
    #expect(!FileManager.default.fileExists(atPath: directory.path))
    let reopened = ClipboardHistoryRepository(directory: directory)
    #expect(try await reopened.list().isEmpty)
  }

  @Test func permanentLibrarySurvivesLegacyBudgetsAndStalePreferences() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 10_000_000))
    let usage: ClipboardUsage
    do {
      let repository = ClipboardHistoryRepository(
        directory: directory, now: { clock.withLock { $0 } })
      #expect(try await repository.diskUsage() == nil)
      try await repository.record(text: "session only")
      try await repository.setMode(.disk)
      try await repository.setRetention(.forever)
      #expect(try queryInteger("PRAGMA user_version", database: database(in: directory)) == 3)
      for number in 0...500 {
        try await repository.record(text: "note \(number)", sourceBundleID: "Com.Example.Editor")
      }
      usage = ClipboardUsage(try await repository.list())
      #expect(usage.all.count == 502)
      #expect(usage.saved.count == 501)
      #expect(usage.sources["com.example.editor"]?.count == 501)
      #expect(usage.sources[""]?.count == 1)
      let disk = try #require(try await repository.diskUsage())
      let size =
        try FileManager.default.attributesOfItem(atPath: database(in: directory).path)[.size]
        as? NSNumber
      #expect(disk.fileBytes == size?.intValue)
      #expect(disk.allocatedBytes > 0)
    }
    clock.withLock { $0 += 400 * 86_400 }
    let reopened = ClipboardHistoryRepository(directory: directory, now: { clock.withLock { $0 } })
    try await reopened.setMode(.disk)
    #expect(await reopened.retention == .forever)
    #expect(try await reopened.list().count == 501)
    let preview = try await reopened.previewRetention(.week)
    #expect(preview.count == 501)
    #expect(preview.bytes == usage.saved.bytes)
    let first = try #require(try await reopened.list().first)
    try await reopened.setPinned(true, id: first.id)
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await reopened.setRetention(.week, confirming: preview)
    }
    #expect(try await reopened.list().count == 501)
    let updated = try await reopened.previewRetention(.week)
    try await reopened.setRetention(.week, confirming: updated)
    #expect(try await reopened.list().map(\.id) == [first.id])
    #expect(try queryInteger("PRAGMA user_version", database: database(in: directory)) == 2)
    #expect(try await reopened.diskUsage()?.reusableBytes ?? 0 > 0)
  }

  @Test func sessionPinCanCoexistWithFullPermanentPinSet() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    do {
      let disk = try ClipboardDiskStorage(directory: directory)
      let rows = (0..<50).map { number in
        ClipboardEntry(
          id: UUID(), text: "pin \(number)", copiedAt: Date(), isPinned: true, isPersisted: true)
      }
      try disk.apply(from: disk.readEntries(), to: rows, permanent: true)
    }
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.record(text: "session")
    let id = try #require(try await repository.list().first?.id)
    try await repository.setPinned(true, id: id)
    try await repository.setMode(.disk)
    #expect(try await repository.list(pinnedOnly: true).count == 51)
    await #expect(throws: ClipboardHistoryError.capacityExceeded) {
      try await repository.saveToDisk(id: id)
    }
    #expect(try await repository.sessionRemovals().count == 50)
    try await repository.setPinned(false, id: id)
    try await repository.saveToDisk(id: id)
    #expect(try await repository.snapshot().usage.saved.count == 51)
  }

  @Test func permanentLibraryAtCapacityRemainsManageable() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let limit = ClipboardHistoryRepository.libraryEntries
    do {
      let disk = try ClipboardDiskStorage(directory: directory)
      let empty = try disk.readEntries()
      let rows = (0..<limit).map { number in
        ClipboardEntry(
          id: UUID(), text: "capacity fixture \(number)", copiedAt: Date(), isPersisted: true)
      }
      try disk.apply(from: empty, to: rows, permanent: true)
    }
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.setMode(.disk)
    let before = try await repository.list()
    #expect(before.count == limit)
    await #expect(throws: ClipboardHistoryError.capacityExceeded) {
      try await repository.record(text: "overflow fixture")
    }
    #expect(try await repository.list().map(\.id) == before.map(\.id))
    let first = try #require(before.first)
    try await repository.record(text: first.text, sourceBundleID: "com.example.refresh")
    #expect(try await repository.list().first?.id == first.id)
    try await repository.delete(id: first.id)
    try await repository.record(text: "replacement fixture")
    #expect(try await repository.snapshot().usage.saved.count == limit)
    #expect(try await repository.list(query: "replacement fixture").count == 1)
  }

  @Test func finiteReductionAndCleanupRejectStaleSelections() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date())
    let repository = ClipboardHistoryRepository(
      directory: directory, now: { clock.withLock { $0 } })
    try await repository.setRetention(.month)
    try await repository.setMode(.disk)
    try await repository.record(text: "earlier")
    clock.withLock { $0 += 2 * 86_400 }
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await repository.setRetention(.day)
    }
    let preview = try await repository.previewRetention(.day)
    let ids = Set(try await repository.list().map(\.id))
    try await repository.record(text: "recent")
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await repository.clear(keepingPinned: false, confirming: ids)
    }
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await repository.setMode(.session, confirming: ids)
    }
    #expect(try await repository.list().count == 2)
    try await repository.setRetention(.day, confirming: preview)
    #expect(try await repository.list().map(\.text) == ["recent"])
  }

  @Test func libraryCategoriesAndByteCounts() throws {
    let samples: [(String, ClipboardContentCategory)] = [
      (" https://example.com/a ", .link), ("https://example.com some prose", .text),
      ("#FfA021", .color), ("#12345", .text), ("let x = 1", .code),
      ("{\"a\":1}", .code), ("中文", .text), ("let us talk", .text),
    ]
    let rows = samples.map { ClipboardEntry(id: UUID(), text: $0.0, copiedAt: Date()) }
    #expect(rows.map(\.category) == samples.map { $0.1 })
    let usage = ClipboardUsage(rows)
    #expect(usage.categories.values.reduce(0) { $0 + $1.count } == rows.count)
    #expect(usage.all.bytes == samples.reduce(0) { $0 + $1.0.utf8.count })
    #expect(usage.saved.count == 0)
  }

  @Test(arguments: ClipboardRetention.allCases.filter { $0 != .forever })
  func expiryBoundaryPreservesPins(_ retention: ClipboardRetention) async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 10_000_000))
    let repository = ClipboardHistoryRepository(
      directory: directory, now: { clock.withLock { $0 } })
    try await repository.setRetention(retention)
    try await repository.record(text: "regular")
    try await repository.record(text: "pinned")
    let pin = try #require(await repository.list(query: "pinned").first)
    try await repository.setPinned(true, id: pin.id)
    clock.withLock { $0 += retention.interval - 1 }
    #expect(try await repository.list().count == 2)
    clock.withLock { $0 += 1 }
    #expect(try await repository.list().map(\.id) == [pin.id])
  }

  @Test func capsRegularCountPinnedCountAndRejectsOversize() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 2_000_000))
    let repository = ClipboardHistoryRepository(
      directory: directory, now: { clock.withLock { $0 } })
    for index in 0...500 {
      clock.withLock { $0 += 1 }
      try await repository.record(text: "entry-\(index)")
    }
    let retained = try await entries(from: repository)
    #expect(retained.count == 500)
    #expect(retained.last?.text == "entry-1")
    for entry in retained.prefix(50) {
      try await repository.setPinned(true, id: entry.id)
    }
    await #expect(throws: ClipboardHistoryError.capacityExceeded) {
      try await repository.setPinned(true, id: retained[50].id)
    }
    await #expect(throws: ClipboardHistoryError.invalidText) {
      try await repository.record(text: String(repeating: "a", count: 65_537))
    }
    #expect(try await repository.list(pinnedOnly: true).count == 50)
  }

  @Test func capsCombinedBytesAndEvictsOldestRegularItem() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 3_000_000))
    let repository = ClipboardHistoryRepository(
      directory: directory, now: { clock.withLock { $0 } })
    let tail = String(repeating: " ", count: 65_531)
    for index in 0...128 {
      clock.withLock { $0 += 1 }
      try await repository.record(text: String(format: "%05d", index) + tail)
    }
    let retained = try await entries(from: repository)
    #expect(retained.count == 128)
    #expect(retained.last?.text.hasPrefix("00001") == true)
    let retainedByteCount = retained.reduce(0) { $0 + $1.text.utf8.count }
    let expectedByteCount = 8 * 1024 * 1024
    #expect(retainedByteCount == expectedByteCount)
  }

  @Test func byteLimitEvictsInAgeOrderEvenWhenTheOldestItemIsSmall() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 3_000_000))
    let repository = ClipboardHistoryRepository(
      directory: directory, now: { clock.withLock { $0 } })
    try await repository.record(text: "small")
    let tail = String(repeating: " ", count: 65_531)
    for index in 0..<128 {
      clock.withLock { $0 += 1 }
      try await repository.record(text: String(format: "%05d", index) + tail)
      if index == 126 {
        clock.withLock { $0 += 1 }
        try await repository.record(text: "another small entry")
      }
    }
    let retained = try await repository.list()
    #expect(!retained.contains { $0.text == "small" })
    #expect(!retained.contains { $0.text.hasPrefix("00000") })
    #expect(retained.last?.text.hasPrefix("00001") == true)
    #expect(retained.contains { $0.text == "another small entry" })
  }

  @Test func optionalDiskPersistenceTransferDeletionAndRestart() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.record(text: "memory")
    try await repository.record(text: "transferred")
    let transferable = try #require(await repository.list(query: "transferred").first)
    try await repository.setMode(.disk)
    try await repository.saveToDisk(id: transferable.id)
    try await repository.record(text: "disk")
    // Repeat a prior memory item while disk mode is opted in.
    try await repository.record(text: "memory")
    try await repository.record(text: "ephemeral ordinary")
    let persisted = try await repository.list()
    #expect(persisted.allSatisfy { $0.isPersisted })
    try await repository.setPinned(true, id: transferable.id)
    let directoryOptions = try FileManager.default.attributesOfItem(atPath: directory.path)
    let databaseOptions = try FileManager.default.attributesOfItem(
      atPath: database(in: directory).path)
    #expect((directoryOptions[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    #expect((databaseOptions[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    // Keep an ordinary item and a fixed item for a real reload, using a distinct lifetime.
    try await repository.clear(keepingPinned: true)
    try await repository.record(text: "reload ordinary")
    try await detachAndVerifyReload(
      directory: directory, repo: repository, pinnedID: transferable.id)
  }

  private func detachAndVerifyReload(
    directory: URL, repo: ClipboardHistoryRepository, pinnedID: UUID
  ) async throws {
    let contender = ClipboardHistoryRepository(directory: directory)
    await #expect(throws: ClipboardHistoryError.unsafeStorage) {
      try await contender.setMode(.disk)
    }
    try await repo.setMode(.session)
    #expect(try await repo.list().isEmpty)
    try await contender.setMode(.disk)
    #expect(try await contender.list().isEmpty)
    try await contender.record(text: "made after clear")
    #expect(try await contender.list().first?.id != pinnedID)
  }

  @Test func reopensDatabaseWithoutPersistingMemoryOrDeletingPins() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let pinnedID = try await saveFixture(directory: directory)
    let fresh = ClipboardHistoryRepository(directory: directory)
    try await fresh.setMode(.disk)
    var reopened = try await fresh.list()
    #expect(reopened.map(\.id) == [pinnedID])
    #expect(reopened.first.map { Data($0.text.utf8) } == Data("\u{FEFF}pinned disk".utf8))
    #expect(reopened.first?.isPinned == true)
    try await fresh.delete(id: pinnedID)
    reopened = try await fresh.list()
    #expect(reopened.isEmpty)
  }

  private func saveFixture(directory: URL) async throws -> UUID {
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.record(text: "memory only")
    try await repository.setMode(.disk)
    #expect(try await repository.list(query: "memory").first?.isPersisted == false)
    try await repository.record(text: "\u{FEFF}pinned disk")
    let id = try #require(await repository.list(query: "pinned").first?.id)
    try await repository.setPinned(true, id: id)
    try await repository.record(text: "regular disk")
    try await repository.clear(keepingPinned: true)
    return id
  }

  @Test func expiredDiskDuplicatePreservesFreshSessionCopy() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 5_000_000))
    do {
      let disk = ClipboardHistoryRepository(directory: directory, now: { clock.withLock { $0 } })
      try await disk.setMode(.disk)
      try await disk.record(text: "copied again")
    }
    clock.withLock { $0 += ClipboardRetention.week.interval }
    do {
      let repository = ClipboardHistoryRepository(
        directory: directory, now: { clock.withLock { $0 } })
      try await repository.record(text: "copied again")
      let id = try #require(await repository.list().first?.id)
      try await repository.setPinned(true, id: id)
      let expected = try await repository.list()
      try await repository.setMode(.disk)
      #expect(try await repository.list() == expected)
    }
    let fresh = ClipboardHistoryRepository(directory: directory, now: { clock.withLock { $0 } })
    try await fresh.setMode(.disk)
    #expect(try await fresh.list().isEmpty)
  }

  @Test func unknownSchemaIsPreservedUntilExplicitReset() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    _ = try await saveFixture(directory: directory)
    let db = database(in: directory)
    try executeSQL("PRAGMA user_version=9", database: db)
    let before = try Data(contentsOf: db)
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.record(text: "memory")
    await #expect(throws: ClipboardHistoryError.unsupportedSchema) {
      try await repository.setMode(.disk)
    }
    await #expect(throws: ClipboardHistoryError.unsupportedSchema) {
      try await repository.clear(keepingPinned: false)
    }
    await #expect(throws: ClipboardHistoryError.unsupportedSchema) {
      try await repository.setMode(.session, confirming: [])
    }
    for _ in 0..<2 {
      await #expect(throws: ClipboardHistoryError.unsupportedSchema) {
        try await repository.setMode(.session)
      }
    }
    #expect(try await repository.list().map(\.text) == ["memory"])
    #expect(try Data(contentsOf: db) == before)
    try await repository.resetDisk()
    try await repository.record(text: "after reset")
    #expect(try await repository.list().contains { $0.text == "after reset" && $0.isPersisted })
    try await repository.setMode(.session)
    #expect(try await repository.list().map(\.text) == ["memory"])
  }

  @Test func retryingDiskExitAfterExternalCommitPreservesPermanentLibrary() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.setMode(.disk)
    try await repository.setRetention(.forever)
    try await repository.record(text: "saved before external change")
    let prior = try await repository.list()
    let ids = Set(try await repository.sessionRemovals().map(\.id))
    let db = database(in: directory)
    try executeSQL("UPDATE clipboard_entry SET pinned = 1", database: db)
    let before = try Data(contentsOf: db)

    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      try await repository.setMode(.session, confirming: ids)
    }
    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      try await repository.setMode(.session)
    }
    #expect(try await repository.list() == prior)
    #expect(await repository.retention == .forever)
    #expect(try Data(contentsOf: db) == before)

    try await repository.setMode(.disk)
    #expect(try await repository.list(pinnedOnly: true).map(\.id) == prior.map(\.id))
  }

  @Test func truncatedDatabaseRequiresExplicitReset() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    _ = try await saveFixture(directory: directory)
    let db = database(in: directory)
    let handle = try FileHandle(forWritingTo: db)
    try handle.truncate(atOffset: 0)
    try handle.close()

    let repository = ClipboardHistoryRepository(directory: directory)
    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      try await repository.setMode(.disk)
    }
    #expect(try Data(contentsOf: db).isEmpty)
    try await repository.resetDisk()
    try await repository.record(text: "after reset")
    #expect(try await repository.list().first?.isPersisted == true)
  }

  private enum ResetFailure: CaseIterable {
    case preparation, movingOriginalDatabase
  }

  @Test(arguments: ResetFailure.allCases)
  private func failedResetPreservesDiskAndLastGoodSnapshot(_ failure: ResetFailure) async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let db = database(in: directory)
    defer { _ = chflags(db.path, 0) }
    let journal = directory.appendingPathComponent(db.lastPathComponent + "-journal")
    let journalBytes = Data("synthetic original journal".utf8)

    do {
      let repository = ClipboardHistoryRepository(directory: directory)
      try await repository.record(text: "session history")
      try await repository.setMode(.disk)
      try await repository.record(text: "disk history")
      let prior = try await repository.list()
      try executeSQL("PRAGMA user_version=9", database: db)
      await #expect(throws: ClipboardHistoryError.storageUnavailable) {
        try await repository.clear(keepingPinned: false)
      }

      try journalBytes.write(to: journal)
      try #require(chmod(journal.path, 0o600) == 0)
      let original = try Data(contentsOf: db)
      let staging = directory.appendingPathComponent(ClipboardDiskStorage.resetDirectoryName)
      let obstruction = Data("synthetic obstruction".utf8)
      switch failure {
      case .preparation:
        try obstruction.write(to: staging)
      case .movingOriginalDatabase:
        try #require(chflags(db.path, UInt32(UF_IMMUTABLE)) == 0)
      }
      let expected: ClipboardHistoryError =
        failure == .preparation ? .unsafeStorage : .storageUnavailable
      await #expect(throws: expected) {
        try await repository.resetDisk()
      }
      #expect(try Data(contentsOf: db) == original)
      #expect(try Data(contentsOf: journal) == journalBytes)
      #expect(try await repository.list() == prior)

      switch failure {
      case .preparation:
        #expect(try Data(contentsOf: staging) == obstruction)
        try FileManager.default.removeItem(at: staging)
      case .movingOriginalDatabase:
        #expect(!FileManager.default.fileExists(atPath: staging.path))
        try #require(chflags(db.path, 0) == 0)
      }
      try await repository.resetDisk()
      #expect(try await repository.list().map(\.text) == ["session history"])
      #expect(!FileManager.default.fileExists(atPath: journal.path))
      #expect(!FileManager.default.fileExists(atPath: staging.path))
      try await repository.record(text: "after reset")
    }

    let reopened = ClipboardHistoryRepository(directory: directory)
    try await reopened.setMode(.disk)
    #expect(try await reopened.list().map(\.text) == ["after reset"])
  }

  @Test func pendingResetRestoresPartiallyMovedFilesBeforeOpeningOriginal() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    _ = try await saveFixture(directory: directory)
    let db = database(in: directory)
    // The failed store is rejected before SQLite opens or consumes its journal.
    try executeSQL("PRAGMA user_version=9", database: db)
    let databaseBytes = try Data(contentsOf: db)
    let journalName = db.lastPathComponent + "-journal"
    let journalBytes = Data("synthetic original journal".utf8)
    let staging = try resetStage(in: directory, marker: ".pending")
    try prepareReplacement(in: staging)
    try writePrivate(
      journalBytes, to: staging.appendingPathComponent("original-\(journalName)"))

    let reopened = ClipboardHistoryRepository(directory: directory)
    await #expect(throws: ClipboardHistoryError.unsupportedSchema) {
      try await reopened.setMode(.disk)
    }
    #expect(try Data(contentsOf: db) == databaseBytes)
    #expect(try Data(contentsOf: directory.appendingPathComponent(journalName)) == journalBytes)
    #expect(!FileManager.default.fileExists(atPath: staging.path))
  }

  private enum InstalledReset: CaseIterable {
    case pending, committed, committedAfterRemovingOriginals
  }

  @Test(arguments: InstalledReset.allCases)
  private func resetWithInstalledReplacementChoosesStoreByCommitMarker(_ state: InstalledReset)
    async throws
  {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let pinnedID = try await saveFixture(directory: directory)
    let db = database(in: directory)
    let originalBytes = try Data(contentsOf: db)
    let committed = state != .pending
    let staging = try resetStage(in: directory, marker: committed ? ".committed" : ".pending")
    try prepareReplacement(in: staging)
    let stagedOriginal = staging.appendingPathComponent("original-\(db.lastPathComponent)")
    try FileManager.default.moveItem(at: db, to: stagedOriginal)
    try FileManager.default.moveItem(at: database(in: staging), to: db)
    let replacementBytes = try Data(contentsOf: db)
    if state == .committedAfterRemovingOriginals {
      try FileManager.default.removeItem(at: stagedOriginal)
      try FileManager.default.removeItem(at: staging.appendingPathComponent(".prepared"))
    }

    let reopened = ClipboardHistoryRepository(directory: directory)
    try await reopened.setMode(.disk)
    #expect(try await reopened.list().map(\.id) == (committed ? [] : [pinnedID]))
    #expect(try Data(contentsOf: db) == (committed ? replacementBytes : originalBytes))
    #expect(!FileManager.default.fileExists(atPath: staging.path))
    try await reopened.record(text: "synthetic history after recovery")
    #expect(try await reopened.list(query: "after recovery").first?.isPersisted == true)
  }

  // Keep the throwing filesystem setup out of the async test. Swift 6.4.2 crashes
  // during coroutine splitting when optimizing the conditional database write here.
  @inline(never)
  private func unpreparedResetStage(in directory: URL, pending: Bool) throws -> URL {
    let staging = try resetStage(in: directory, marker: pending ? ".pending" : nil)
    if pending {
      try writePrivate(Data(), to: database(in: staging))
    }
    return staging
  }

  @Test(arguments: [false, true])
  func resetInterruptedBeforePreparationKeepsLiveHistory(_ pending: Bool) async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let pinnedID = try await saveFixture(directory: directory)
    let staging = try unpreparedResetStage(in: directory, pending: pending)

    let reopened = ClipboardHistoryRepository(directory: directory)
    try await reopened.setMode(.disk)
    #expect(try await reopened.list().map(\.id) == [pinnedID])
    #expect(!FileManager.default.fileExists(atPath: staging.path))
  }

  private enum UnexpectedReset: CaseIterable {
    case unmarkedOriginal, unknownFile, nonemptyMarker, invalidIdentity, unrelatedLiveDatabase
  }

  @Test(arguments: UnexpectedReset.allCases)
  private func unexpectedResetPreservesLiveAndStagedBytes(_ unexpected: UnexpectedReset)
    async throws
  {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    _ = try await saveFixture(directory: directory)
    let db = database(in: directory)
    let liveBytes = try Data(contentsOf: db)
    let marker: String?
    let unexpectedName: String
    switch unexpected {
    case .unmarkedOriginal:
      marker = nil
      unexpectedName = "original-\(db.lastPathComponent)"
    case .unknownFile:
      marker = ".pending"
      unexpectedName = "original-original-\(db.lastPathComponent)"
    case .nonemptyMarker:
      marker = ".pending"
      unexpectedName = ".pending/unknown"
    case .invalidIdentity:
      marker = ".pending"
      unexpectedName = ".prepared"
    case .unrelatedLiveDatabase:
      marker = ".committed"
      unexpectedName = "original-\(db.lastPathComponent)"
    }
    let staging = try resetStage(in: directory, marker: marker)
    let unexpectedFile = staging.appendingPathComponent(unexpectedName)
    let unexpectedBytes =
      unexpected == .invalidIdentity
      ? Data("18446744073709551615:1\n".utf8) : Data("synthetic staged bytes".utf8)
    try writePrivate(unexpectedBytes, to: unexpectedFile)
    if unexpected == .unrelatedLiveDatabase {
      try prepareReplacement(in: staging)
      // Move the prepared database elsewhere, leaving the unrelated valid database live.
      try FileManager.default.moveItem(
        at: database(in: staging), to: root(of: directory).appendingPathComponent("replacement"))
    }

    let reopened = ClipboardHistoryRepository(directory: directory)
    await #expect(throws: ClipboardHistoryError.unsafeStorage) {
      try await reopened.setMode(.disk)
    }
    #expect(try Data(contentsOf: db) == liveBytes)
    #expect(try Data(contentsOf: unexpectedFile) == unexpectedBytes)
  }

  @Test func unrecognizedSchemaObjectIsPreserved() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    _ = try await saveFixture(directory: directory)
    let db = database(in: directory)
    try executeSQL("CREATE TABLE sqliteCompatibility (version INTEGER)", database: db)
    let before = try Data(contentsOf: db)

    let repository = ClipboardHistoryRepository(directory: directory)
    await #expect(throws: ClipboardHistoryError.unsupportedSchema) {
      try await repository.setMode(.disk)
    }
    #expect(try Data(contentsOf: db) == before)
  }

  @Test func symlinkOrWrongPermissionsFailClosed() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let target = root(of: directory).appendingPathComponent("outside")
    let payload = Data("synthetic original".utf8)
    try payload.write(to: target)
    try FileManager.default.createSymbolicLink(
      at: database(in: directory), withDestinationURL: target)
    let repository = ClipboardHistoryRepository(directory: directory)
    await #expect(throws: ClipboardHistoryError.unsafeStorage) {
      try await repository.setMode(.disk)
    }
    await #expect(throws: ClipboardHistoryError.unsafeStorage) {
      try await repository.resetDisk()
    }
    #expect(try Data(contentsOf: target) == payload)
    try FileManager.default.removeItem(at: database(in: directory))
    try payload.write(to: database(in: directory))
    #expect(chmod(database(in: directory).path, 0o644) == 0)
    await #expect(throws: ClipboardHistoryError.unsafeStorage) {
      try await repository.setMode(.disk)
    }
    #expect(try Data(contentsOf: database(in: directory)) == payload)
  }

  @Test func failedDeletionLeavesLastGoodVisible() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.setMode(.disk)
    try await repository.record(text: "keep me on fault")
    let prior = try await repository.list()
    let db = database(in: directory)
    #expect(chmod(db.path, 0o400) == 0)
    await #expect(throws: ClipboardHistoryError.unsafeStorage) {
      try await repository.clear(keepingPinned: false)
    }
    #expect(try await repository.list() == prior)
    #expect(chmod(db.path, 0o600) == 0)
    try await repository.setMode(.disk)
    #expect(try await repository.list() == prior)
  }

  @Test func heldSQLiteWriterPreventsPartialDeletion() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.setMode(.disk)
    try await repository.record(text: "transaction fixture")
    let prior = try await repository.list()
    var writer: OpaquePointer?
    try #require(
      sqlite3_open_v2(database(in: directory).path, &writer, SQLITE_OPEN_READWRITE, nil)
        == SQLITE_OK)
    defer { sqlite3_close(writer) }
    try #require(sqlite3_exec(writer, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK)
    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      try await repository.clear(keepingPinned: false)
    }
    #expect(try await repository.list() == prior)
    try #require(sqlite3_exec(writer, "ROLLBACK", nil, nil, nil) == SQLITE_OK)
    try await repository.setMode(.disk)
    #expect(try await repository.list() == prior)
  }

  @Test func cancelledRecordDoesNotWrite() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.setMode(.disk)
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      try await repository.record(text: "cancelled fixture")
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try await repository.list().isEmpty)
    try await repository.record(text: "still usable")
    #expect(try await repository.list().count == 1)
  }

  @Test func externalCommitDoesNotLetStaleHistoryClearReportSuccess() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.setMode(.disk)
    try await repository.record(text: "original")
    let prior = try await repository.list()
    guard let id = prior.first?.id else { throw ClipboardHistoryError.entryNotFound }
    let externalHash = ClipboardEntry.contentHashHex(forText: "external")
    try executeSQL(
      """
      UPDATE clipboard_entry
      SET body = X'65787465726e616c', content_hash = '\(externalHash)'
      WHERE id = '\(id.uuidString)'
      """,
      database: database(in: directory))
    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      try await repository.clear(keepingPinned: false)
    }
    #expect(try await repository.list() == prior)
    try await repository.setMode(.disk)
    #expect(try await repository.list().first?.text == "external")
  }

  private enum ClearAction: CaseIterable {
    case clearAll, clearRegular, reset, leaveDisk
  }

  @Test(arguments: ClearAction.allCases)
  private func emptySnapshotStillChecksDiskBeforeReportingDeletion(_ action: ClearAction)
    async throws
  {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let repository = ClipboardHistoryRepository(directory: directory)
    try await repository.setMode(.disk)
    let externalHash = ClipboardEntry.contentHashHex(forText: "external")
    try executeSQL(
      """
      INSERT INTO clipboard_entry (
        id, kind, content_hash, body, pixel_width, pixel_height, copied_at, source, pinned
      ) VALUES (
        '\(UUID().uuidString)', 'text', '\(externalHash)', X'65787465726e616c', 0, 0,
        \(Date().timeIntervalSinceReferenceDate), NULL, 0
      )
      """, database: database(in: directory))

    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      switch action {
      case .clearAll: try await repository.clear(keepingPinned: false)
      case .clearRegular: try await repository.clear(keepingPinned: true)
      case .reset: try await repository.resetDisk()
      case .leaveDisk: try await repository.setMode(.session)
      }
    }
    try await repository.setMode(.disk)
    #expect(try await repository.list().map(\.text) == ["external"])
  }

  @Test func metadataAndTextPrivacyRules() async throws {
    for excluded in [
      "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
      "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
      "public.file-url", "public.png", "com.apple.flat-rtfd",
    ] {
      #expect(
        !ClipboardCapturePolicy.permitsMetadata(
          itemTypes: [["public.utf8-plain-text", excluded]],
          sourceCandidates: [], excludedBundleIDs: []))
      #expect(
        !ClipboardCapturePolicy.permitsMetadata(
          itemTypes: [["public.utf8-plain-text"]], pasteboardTypes: [excluded],
          sourceCandidates: [], excludedBundleIDs: []))
    }
    #expect(
      !ClipboardCapturePolicy.permitsMetadata(
        itemTypes: [["public.utf8-plain-text"], ["public.utf8-plain-text"]],
        sourceCandidates: [], excludedBundleIDs: []))
    #expect(ClipboardCapturePolicy.defaultExcludedBundleIDs.count == 13)
    #expect(ClipboardCapturePolicy.defaultExcludedBundleIDs.contains("com.enpass.Enpass"))
    #expect(ClipboardCapturePolicy.defaultExcludedBundleIDs.contains("in.sinew.Enpass-Desktop"))
    for enpassID in ["com.enpass.Enpass", "in.sinew.Enpass-Desktop", "COM.ENPASS.ENPASS"] {
      #expect(
        !ClipboardCapturePolicy.permitsMetadata(
          itemTypes: [["public.utf8-plain-text"]],
          sourceCandidates: [enpassID],
          excludedBundleIDs: ClipboardCapturePolicy.defaultExcludedBundleIDs))
    }
    #expect(
      !ClipboardCapturePolicy.permitsMetadata(
        itemTypes: [["public.utf8-plain-text"]],
        sourceCandidates: ["com.example.Ordinary", "com.APPLE.Passwords"],
        excludedBundleIDs: ClipboardCapturePolicy.defaultExcludedBundleIDs))
    #expect(
      ClipboardCapturePolicy.permitsMetadata(
        itemTypes: [["public.utf8-plain-text", "public.rtf"]],
        sourceCandidates: ["com.example.Ordinary"], excludedBundleIDs: []))

    // Image capture opt-in policy: disabled rejects images; enabled classifies images while blocking files & secrets.
    #expect(
      ClipboardCapturePolicy.captureKind(
        itemTypes: [["public.png"]], sourceCandidates: [], excludedBundleIDs: [],
        captureImages: false) == nil)
    #expect(
      ClipboardCapturePolicy.captureKind(
        itemTypes: [["public.utf8-plain-text", "public.png"]], sourceCandidates: [],
        excludedBundleIDs: [], captureImages: false) == nil)
    #expect(
      ClipboardCapturePolicy.captureKind(
        itemTypes: [["public.png"]], sourceCandidates: [], excludedBundleIDs: [],
        captureImages: true) == .image)
    #expect(
      ClipboardCapturePolicy.captureKind(
        itemTypes: [["public.utf8-plain-text", "public.png"]], sourceCandidates: [],
        excludedBundleIDs: [], captureImages: true) == .image)
    #expect(
      ClipboardCapturePolicy.permitsMetadata(
        itemTypes: [["public.png"]], sourceCandidates: [], excludedBundleIDs: [],
        captureImages: true))
    #expect(
      ClipboardCapturePolicy.captureKind(
        itemTypes: [["public.utf8-plain-text", "public.rtf"]], sourceCandidates: [],
        excludedBundleIDs: [], captureImages: true) == .text)
    // Finder file copy carries public.file-url + public.tiff icon and must always be rejected.
    #expect(
      ClipboardCapturePolicy.captureKind(
        itemTypes: [["public.file-url", "public.tiff"]], sourceCandidates: [],
        excludedBundleIDs: [], captureImages: true) == nil)
    for excluded in [
      "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
      "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
    ] {
      #expect(
        ClipboardCapturePolicy.captureKind(
          itemTypes: [["public.png", excluded]], sourceCandidates: [],
          excludedBundleIDs: [], captureImages: true) == nil)
      #expect(
        ClipboardCapturePolicy.captureKind(
          itemTypes: [["public.png"]], pasteboardTypes: [excluded], sourceCandidates: [],
          excludedBundleIDs: [], captureImages: true) == nil)
    }
    #expect(
      ClipboardCapturePolicy.captureKind(
        itemTypes: [["public.png"]], sourceCandidates: ["com.1password.1password"],
        excludedBundleIDs: ClipboardCapturePolicy.defaultExcludedBundleIDs,
        captureImages: true) == nil)

    for sample in [
      "-----BEGIN OPENSSH PRIVATE KEY-----\nSYNTHETIC",
      "https://synthetic-user:synthetic-secret@example.invalid",
      "Authorization: Bearer synthetic-only-00000000",
      "ghp_syntheticfakefictionalvalue0000000",
    ] {
      #expect(!ClipboardCapturePolicy.permitsText(sample))
    }
    #expect(ClipboardCapturePolicy.permitsText("https://example.invalid/path"))
    #expect(ClipboardCapturePolicy.permitsText("a && b"))
  }

  @Test func longIdentifiersAndEmbeddedURLSchemes() {
    let identifier = String(repeating: "a", count: ClipboardCapturePolicy.maximumTextBytes)
    #expect(ClipboardCapturePolicy.permitsText(identifier))
    #expect(ClipboardCapturePolicy.permitsText("git+ssh://example.invalid/path@revision"))
    // Username-only URL userinfo is no longer a blanket rejection: `git+ssh://fixture@…` and
    // `https://git@github.com/…` are ordinary clone URLs, not credentials. Password userinfo
    // (`user:pass@`), DSNs and long token-shaped userinfo stay rejected, as covered by
    // ClipboardSecretScannerTests (`url-userinfo-password`, `dsn-credentials`,
    // `url-userinfo-token`) and the EXP-03 corpus.
    #expect(ClipboardCapturePolicy.permitsText("(2.git+ssh://fixture@example.invalid/path)"))
    #expect(
      !ClipboardCapturePolicy.permitsText(
        "(2.git+ssh://fixture:EXAMPLEpass9@example.invalid/path)"))
  }

  @Test func imageRecordingDedupPinDisplayTitleSearchAndKindFilter() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 6_000_000))
    let repository = ClipboardHistoryRepository(
      directory: directory, now: { clock.withLock { $0 } })

    try await repository.record(text: "plain text note", sourceBundleID: "com.apple.Notes")
    clock.withLock { $0 += 1 }
    let pngBytes = syntheticPNG(size: 1_363_149, tag: 42)
    let image = ClipboardImage(pngData: pngBytes, pixelWidth: 650, pixelHeight: 544)
    #expect(image.sha256Hex.count == 64)
    try await repository.record(image: image, sourceBundleID: "com.apple.Safari")

    let initialImages = try await repository.list(kind: .image)
    #expect(initialImages.count == 1)
    let recorded = try #require(initialImages.first)
    #expect(recorded.kind == .image)
    #expect(recorded.text.isEmpty)
    #expect(recorded.image == image)
    #expect(recorded.contentHashHex.count == 64)
    #expect(recorded.contentHashHex != image.sha256Hex)
    #expect(recorded.displayTitle == "Image: 650×544 (1.3 MB)")
    #expect(ClipboardEntry.formattedByteSize(850) == "850 B")
    #expect(ClipboardEntry.formattedByteSize(420 * 1024) == "420 KB")
    #expect(ClipboardEntry.formattedByteSize(1_536) == "1.5 KB")
    #expect(ClipboardEntry.formattedByteSize(1_363_149) == "1.3 MB")

    try await repository.setPinned(true, id: recorded.id)
    clock.withLock { $0 += 10 }
    try await repository.record(image: image, sourceBundleID: "com.apple.Preview")

    let deduped = try await repository.list(kind: .image)
    #expect(deduped.count == 1)
    #expect(deduped.first?.id == recorded.id)
    #expect(deduped.first?.isPinned == true)
    #expect(deduped.first?.sourceBundleID == "com.apple.Preview")
    #expect(deduped.first?.copiedAt == Date(timeIntervalSince1970: 6_000_011))

    for query in ["image", "图片", "650", "544", "1.3 MB", "com.apple.Preview"] {
      #expect(try await repository.list(query: query).map(\.id) == [recorded.id])
    }
    #expect(try await repository.list(kind: .text).map(\.text) == ["plain text note"])
    #expect(try await repository.list(kind: .image).map(\.id) == [recorded.id])
    #expect(try await repository.list().count == 2)
  }

  @Test func imageValidationRejectsInvalidPayloadsAndDimensions() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let repository = ClipboardHistoryRepository(directory: directory)

    let nonPNG = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 0, count: 64)
    let tooShortPNG = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    let oversizedPNG = syntheticPNG(size: ClipboardCapturePolicy.maximumImageBytes + 1, tag: 9)
    let validPNG = syntheticPNG(size: 64, tag: 1)

    let invalidCases: [(Data, Int, Int)] = [
      (nonPNG, 100, 100),
      (tooShortPNG, 100, 100),
      (oversizedPNG, 100, 100),
      (validPNG, 0, 100),
      (validPNG, 100, 0),
      (validPNG, -1, 100),
      (validPNG, ClipboardCapturePolicy.maximumImageDimension + 1, 100),
      (validPNG, 100, ClipboardCapturePolicy.maximumImageDimension + 1),
      (validPNG, 10_000, 10_000),
    ]
    for (data, width, height) in invalidCases {
      #expect(
        !ClipboardCapturePolicy.permitsImage(pngData: data, pixelWidth: width, pixelHeight: height))
      await #expect(throws: ClipboardHistoryError.invalidImage) {
        try await repository.record(
          image: ClipboardImage(pngData: data, pixelWidth: width, pixelHeight: height))
      }
    }
    #expect(
      ClipboardCapturePolicy.permitsImage(
        pngData: validPNG, pixelWidth: ClipboardCapturePolicy.maximumImageDimension,
        pixelHeight: 3_906))
    #expect(try await repository.list().isEmpty)
  }

  @Test func imageDiskPersistenceRoundTripAndEvictionPreservesText() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 7_000_000))

    let memoryImage = ClipboardImage(
      pngData: syntheticPNG(size: 2048, tag: 1), pixelWidth: 120, pixelHeight: 80)
    let diskImage = ClipboardImage(
      pngData: syntheticPNG(size: 4096, tag: 2), pixelWidth: 320, pixelHeight: 240)
    let memoryImageID: UUID
    let diskImageID: UUID

    do {
      let repository = ClipboardHistoryRepository(
        directory: directory, now: { clock.withLock { $0 } })
      try await repository.record(image: memoryImage, sourceBundleID: "com.example.Memory")
      memoryImageID = try #require(await repository.list(kind: .image).first?.id)
      try await repository.setMode(.disk)
      #expect(try await repository.list(kind: .image).first?.isPersisted == false)
      try await repository.saveToDisk(id: memoryImageID)
      #expect(try await repository.list(kind: .image).first?.isPersisted == true)
      try await repository.setPinned(true, id: memoryImageID)
      clock.withLock { $0 += 1 }
      try await repository.record(image: diskImage, sourceBundleID: "com.example.Disk")
      diskImageID = try #require(
        await repository.list(kind: .image).first(where: { $0.id != memoryImageID })?.id)
      clock.withLock { $0 += 1 }
      try await repository.record(text: "persisted text alongside images")
    }

    do {
      let reopened = ClipboardHistoryRepository(
        directory: directory, now: { clock.withLock { $0 } })
      try await reopened.setMode(.disk)
      let images = try await reopened.list(kind: .image)
      #expect(images.count == 2)
      let pinnedRestored = try #require(images.first(where: { $0.id == memoryImageID }))
      let regularRestored = try #require(images.first(where: { $0.id == diskImageID }))
      #expect(pinnedRestored.image == memoryImage)
      #expect(pinnedRestored.isPinned == true)
      #expect(pinnedRestored.sourceBundleID == "com.example.Memory")
      #expect(regularRestored.image == diskImage)
      #expect(regularRestored.isPinned == false)
      #expect(
        try await reopened.list(kind: .text).map(\.text) == ["persisted text alongside images"])

      try await reopened.clear(keepingPinned: true)
      #expect(try await reopened.list().map(\.id) == [memoryImageID])
      try await reopened.delete(id: memoryImageID)
      #expect(try await reopened.list().isEmpty)

      // Verify 64 MiB image byte cap evicts oldest regular images without evicting text entries.
      try await reopened.record(text: "keep this text")
      let eightMiB = 8 * 1024 * 1024
      for index in 0..<9 {
        clock.withLock { $0 += 1 }
        let payload = syntheticPNG(size: eightMiB, tag: index + 10)
        try await reopened.record(
          image: ClipboardImage(pngData: payload, pixelWidth: 800, pixelHeight: 600))
      }
      let remainingImages = try await reopened.list(kind: .image)
      #expect(remainingImages.count == 8)
      #expect(
        remainingImages.reduce(0) { $0 + ($1.image?.pngData.count ?? 0) }
          == ClipboardHistoryRepository.maximumTotalImageBytes)
      #expect(try await reopened.list(kind: .text).map(\.text) == ["keep this text"])
    }

    let verified = ClipboardHistoryRepository(
      directory: directory, now: { clock.withLock { $0 } })
    try await verified.setMode(.disk)
    #expect(try await verified.list(kind: .image).count == 8)
    #expect(try await verified.list(kind: .text).map(\.text) == ["keep this text"])

    // Also verify 100 regular image count cap independently of text entries.
    try await verified.clear(keepingPinned: false)
    try await verified.record(text: "text survives image count cap")
    for index in 0...ClipboardHistoryRepository.maximumImageEntries {
      clock.withLock { $0 += 1 }
      try await verified.record(
        image: ClipboardImage(
          pngData: syntheticPNG(size: 64, tag: index + 100), pixelWidth: 32, pixelHeight: 32))
    }
    #expect(try await verified.list(kind: .image).count == 100)
    #expect(try await verified.list(kind: .text).map(\.text) == ["text survives image count cap"])
  }

  @Test func migratesV1DatabaseToV2AndPreservesData() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let clock = OSAllocatedUnfairLock(initialState: Date(timeIntervalSince1970: 8_000_000))
    let pinnedID = UUID()
    let regularID = UUID()
    let db = database(in: directory)
    try createV1Database(
      directory: directory,
      rows: [
        (
          id: pinnedID, text: "中文 pinned v1",
          copiedAt: Date(timeIntervalSince1970: 7_999_000),
          source: nil, pinned: true
        ),
        (
          id: regularID, text: "regular v1 text",
          copiedAt: Date(timeIntervalSince1970: 7_999_500),
          source: "com.example.Legacy", pinned: false
        ),
      ])
    #expect(try queryInteger("PRAGMA user_version", database: db) == 1)

    let image = ClipboardImage(
      pngData: syntheticPNG(size: 128, tag: 7), pixelWidth: 64, pixelHeight: 48)
    do {
      let repository = ClipboardHistoryRepository(
        directory: directory, now: { clock.withLock { $0 } })
      try await repository.setMode(.disk)
      #expect(try queryInteger("PRAGMA user_version", database: db) == 2)
      let migrated = try await repository.list()
      #expect(migrated.count == 2)
      let restoredPinned = try #require(migrated.first(where: { $0.id == pinnedID }))
      let restoredRegular = try #require(migrated.first(where: { $0.id == regularID }))
      #expect(restoredPinned.kind == .text)
      #expect(restoredPinned.text == "中文 pinned v1")
      #expect(restoredPinned.isPinned == true)
      #expect(restoredPinned.sourceBundleID == nil)
      #expect(restoredRegular.kind == .text)
      #expect(restoredRegular.text == "regular v1 text")
      #expect(restoredRegular.isPinned == false)
      #expect(restoredRegular.sourceBundleID == "com.example.Legacy")

      clock.withLock { $0 += 1 }
      try await repository.record(image: image, sourceBundleID: "com.example.PostMigration")
    }

    // Reopen the migrated v2 store in a fresh repository instance to verify schema acceptance.
    let reopened = ClipboardHistoryRepository(
      directory: directory, now: { clock.withLock { $0 } })
    try await reopened.setMode(.disk)
    #expect(try await reopened.list(kind: .text).count == 2)
    let reopenedImages = try await reopened.list(kind: .image)
    #expect(reopenedImages.count == 1)
    #expect(reopenedImages.first?.image == image)
  }

  private enum HistoricalTextSchema: Int, CaseIterable {
    case v1 = 1
    case v2 = 2
  }

  @Test(arguments: HistoricalTextSchema.allCases)
  private func storedTextSurvivesCapturePolicyChanges(_ schema: HistoricalTextSchema) async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let now = Date(timeIntervalSince1970: 8_000_000)
    // Synthetic values accepted before assignment/Basic rules were introduced. The clone URL
    // covers the inverse change: the current capture policy accepts username-only userinfo.
    let historicalTexts = [
      "password=EXAMPLEHistoricalPassphrase9",
      "Basic RVhBTVBMRTpTWU5USEVUSUM=",
      "Server=db.example.invalid;User ID=synthetic;Password=EXAMPLEHistoricalPassphrase9",
      "https://git@example.invalid/project.git",
    ]
    let oldEntries = historicalTexts.enumerated().map { index, text in
      ClipboardEntry(
        id: UUID(), text: text, copiedAt: now.addingTimeInterval(-Double(index + 1)),
        sourceBundleID: "com.example.Historical", isPinned: index == 0, isPersisted: true)
    }
    try createHistoricalTextDatabase(schema: schema, directory: directory, entries: oldEntries)
    let before = try Data(contentsOf: database(in: directory))
    let afterWrite: [ClipboardEntry]
    do {
      let repository = ClipboardHistoryRepository(directory: directory, now: { now })
      try await repository.setMode(.disk)
      let loaded = try await repository.list()
      #expect(Set(loaded.map(\.id)) == Set(oldEntries.map(\.id)))
      for original in oldEntries {
        #expect(loaded.first(where: { $0.id == original.id }) == original)
      }
      #expect(try queryInteger("PRAGMA user_version", database: database(in: directory)) == 2)
      if schema == .v2 {
        #expect(try Data(contentsOf: database(in: directory)) == before)
      }

      for text in historicalTexts.prefix(3) {
        #expect(!ClipboardCapturePolicy.permitsText(text))
        await #expect(throws: ClipboardHistoryError.invalidText) {
          try await repository.record(text: text)
        }
      }
      #expect(ClipboardCapturePolicy.permitsText(historicalTexts[3]))
      try await repository.record(text: "new safe post-upgrade capture")
      afterWrite = try await repository.list()
      #expect(afterWrite.count == oldEntries.count + 1)
      for original in oldEntries {
        #expect(afterWrite.first(where: { $0.id == original.id }) == original)
      }

    }

    let reopened = ClipboardHistoryRepository(directory: directory, now: { now })
    try await reopened.setMode(.disk)
    #expect(try await reopened.list() == afterWrite)
  }

  private enum InvalidStoredText: CaseIterable {
    case invalidUTF8, empty, oversized

    var sqlValue: String {
      switch self {
      case .invalidUTF8: "X'fffe'"
      case .empty: "X''"
      case .oversized: "zeroblob(65537)"
      }
    }
  }

  @Test(arguments: HistoricalTextSchema.allCases, InvalidStoredText.allCases)
  private func malformedStoredTextStillFailsClosed(
    _ schema: HistoricalTextSchema, _ invalid: InvalidStoredText
  ) async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let now = Date(timeIntervalSince1970: 8_000_000)
    let entry = ClipboardEntry(id: UUID(), text: "valid synthetic text", copiedAt: now)
    try createHistoricalTextDatabase(schema: schema, directory: directory, entries: [entry])
    try executeSQL(
      "PRAGMA ignore_check_constraints = ON; UPDATE clipboard_entry SET body = \(invalid.sqlValue)",
      database: database(in: directory))
    let before = try Data(contentsOf: database(in: directory))
    let repository = ClipboardHistoryRepository(directory: directory, now: { now })
    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      try await repository.setMode(.disk)
    }
    #expect(try Data(contentsOf: database(in: directory)) == before)
    #expect(
      try queryInteger("PRAGMA user_version", database: database(in: directory)) == schema.rawValue)
  }

  @Test func storedTextHashMismatchStillFailsClosed() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let now = Date(timeIntervalSince1970: 8_000_000)
    let entry = ClipboardEntry(id: UUID(), text: "valid synthetic text", copiedAt: now)
    try createHistoricalTextDatabase(schema: .v2, directory: directory, entries: [entry])
    try executeSQL(
      "UPDATE clipboard_entry SET content_hash = '\(String(repeating: "0", count: 64))'",
      database: database(in: directory))
    let before = try Data(contentsOf: database(in: directory))
    let repository = ClipboardHistoryRepository(directory: directory, now: { now })
    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      try await repository.setMode(.disk)
    }
    #expect(try Data(contentsOf: database(in: directory)) == before)
  }

  private func createHistoricalTextDatabase(
    schema: HistoricalTextSchema, directory: URL, entries: [ClipboardEntry]
  ) throws {
    switch schema {
    case .v1:
      try createV1Database(
        directory: directory,
        rows: entries.map {
          (
            id: $0.id, text: $0.text, copiedAt: $0.copiedAt, source: $0.sourceBundleID,
            pinned: $0.isPinned
          )
        })
    case .v2:
      let storage = try ClipboardDiskStorage(directory: directory)
      try #require(storage.readEntries().isEmpty)
      try storage.apply(from: [], to: entries)
    }
  }

  @Test func v1DatabaseWithExtraTableThrowsUnsupportedSchemaWithoutModification() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let db = database(in: directory)
    try createV1Database(
      directory: directory,
      rows: [
        (
          id: UUID(), text: "keep untouched",
          copiedAt: Date(timeIntervalSince1970: 8_000_000),
          source: nil, pinned: false
        )
      ],
      extraSQL: "CREATE TABLE unknown_extra_table (value INTEGER)")
    let before = try Data(contentsOf: db)

    let repository = ClipboardHistoryRepository(directory: directory)
    await #expect(throws: ClipboardHistoryError.unsupportedSchema) {
      try await repository.setMode(.disk)
    }
    #expect(try Data(contentsOf: db) == before)
    #expect(try queryInteger("PRAGMA user_version", database: db) == 1)
  }

  private func syntheticPNG(size: Int, tag: Int) -> Data {
    let header: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    let total = max(24, size)
    var data = Data(count: total)
    data.replaceSubrange(0..<header.count, with: header)
    var littleEndianTag = UInt64(tag).littleEndian
    withUnsafeBytes(of: &littleEndianTag) { bytes in
      data.replaceSubrange(8..<16, with: bytes)
    }
    return data
  }

  private func createV1Database(
    directory: URL,
    rows: [(id: UUID, text: String, copiedAt: Date, source: String?, pinned: Bool)],
    extraSQL: String? = nil
  ) throws {
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    let dbURL = database(in: directory)
    var db: OpaquePointer?
    try #require(
      sqlite3_open_v2(
        dbURL.path, &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
    defer { sqlite3_close(db) }
    let schemaV1 = """
      CREATE TABLE clipboard_entry (
        id TEXT PRIMARY KEY NOT NULL,
        body BLOB UNIQUE NOT NULL CHECK(length(body) BETWEEN 1 AND 65536),
        copied_at REAL NOT NULL,
        source TEXT CHECK(source IS NULL OR length(source) BETWEEN 1 AND 255),
        pinned INTEGER NOT NULL CHECK(pinned IN (0, 1))
      ) STRICT
      """
    try #require(sqlite3_exec(db, "PRAGMA application_id = 1146110786", nil, nil, nil) == SQLITE_OK)
    try #require(sqlite3_exec(db, "PRAGMA user_version = 1", nil, nil, nil) == SQLITE_OK)
    try #require(sqlite3_exec(db, schemaV1, nil, nil, nil) == SQLITE_OK)
    var statement: OpaquePointer?
    try #require(
      sqlite3_prepare_v2(
        db,
        "INSERT INTO clipboard_entry (id, body, copied_at, source, pinned) VALUES (?, ?, ?, ?, ?)",
        -1, &statement, nil) == SQLITE_OK)
    defer { sqlite3_finalize(statement) }
    let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    for row in rows {
      try #require(
        row.id.uuidString.withCString { sqlite3_bind_text(statement, 1, $0, -1, transient) }
          == SQLITE_OK)
      let body = Data(row.text.utf8)
      try #require(
        body.withUnsafeBytes {
          sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32($0.count), transient)
        } == SQLITE_OK)
      try #require(
        sqlite3_bind_double(statement, 3, row.copiedAt.timeIntervalSinceReferenceDate) == SQLITE_OK)
      if let source = row.source {
        try #require(
          source.withCString { sqlite3_bind_text(statement, 4, $0, -1, transient) } == SQLITE_OK)
      } else {
        try #require(sqlite3_bind_null(statement, 4) == SQLITE_OK)
      }
      try #require(sqlite3_bind_int(statement, 5, row.pinned ? 1 : 0) == SQLITE_OK)
      try #require(sqlite3_step(statement) == SQLITE_DONE)
      try #require(sqlite3_reset(statement) == SQLITE_OK)
      try #require(sqlite3_clear_bindings(statement) == SQLITE_OK)
    }
    if let extraSQL {
      try #require(sqlite3_exec(db, extraSQL, nil, nil, nil) == SQLITE_OK)
    }
    try #require(chmod(dbURL.path, 0o600) == 0)
  }

  private func queryInteger(_ sql: String, database url: URL) throws -> Int {
    var database: OpaquePointer?
    try #require(sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
    defer { sqlite3_close(database) }
    var statement: OpaquePointer?
    try #require(sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK)
    defer { sqlite3_finalize(statement) }
    try #require(sqlite3_step(statement) == SQLITE_ROW)
    return Int(sqlite3_column_int64(statement, 0))
  }

  private func executeSQL(_ sql: String, database url: URL) throws {
    var database: OpaquePointer?
    try #require(sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
    defer { sqlite3_close(database) }
    try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
  }
}
