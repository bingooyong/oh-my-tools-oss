import Darwin
import Foundation
import SQLite3
import Testing
import os

@testable import DevPilotCore

@Suite("Clipboard history and privacy")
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

  @Test(arguments: ClipboardRetention.allCases)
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
    #expect(retained.reduce(0) { $0 + $1.text.utf8.count } == 8 * 1024 * 1024)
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
    #expect(try await repository.list().map(\.text) == ["memory"])
    #expect(try Data(contentsOf: db) == before)
    try await repository.resetDisk()
    try await repository.record(text: "after reset")
    #expect(try await repository.list().contains { $0.text == "after reset" && $0.isPersisted })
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

  @Test(arguments: [false, true])
  func resetInterruptedBeforePreparationKeepsLiveHistory(_ pending: Bool) async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: root(of: directory)) }
    let pinnedID = try await saveFixture(directory: directory)
    let staging = try resetStage(in: directory, marker: pending ? ".pending" : nil)
    if pending {
      try writePrivate(Data(), to: database(in: staging))
    }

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
    try executeSQL(
      "UPDATE clipboard_entry SET body = X'65787465726e616c' WHERE id = '\(id.uuidString)'",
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
    try executeSQL(
      """
      INSERT INTO clipboard_entry VALUES ('\(UUID().uuidString)', X'65787465726e616c',
        \(Date().timeIntervalSinceReferenceDate), NULL, 0)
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
    #expect(
      !ClipboardCapturePolicy.permitsMetadata(
        itemTypes: [["public.utf8-plain-text"]],
        sourceCandidates: ["com.example.Ordinary", "com.APPLE.Passwords"],
        excludedBundleIDs: ClipboardCapturePolicy.defaultExcludedBundleIDs))
    #expect(
      ClipboardCapturePolicy.permitsMetadata(
        itemTypes: [["public.utf8-plain-text", "public.rtf"]],
        sourceCandidates: ["com.example.Ordinary"], excludedBundleIDs: []))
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
    #expect(!ClipboardCapturePolicy.permitsText("(2.git+ssh://fixture@example.invalid/path)"))
  }

  private func executeSQL(_ sql: String, database url: URL) throws {
    var database: OpaquePointer?
    try #require(sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK)
    defer { sqlite3_close(database) }
    try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
  }
}
