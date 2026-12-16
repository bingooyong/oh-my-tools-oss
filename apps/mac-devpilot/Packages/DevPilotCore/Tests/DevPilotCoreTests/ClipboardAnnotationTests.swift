import Foundation
import Testing

@testable import DevPilotCore

@Suite struct ClipboardAnnotationTests {
  private let date = Date(timeIntervalSinceReferenceDate: 750_000_000)

  @Test(arguments: [false, true])
  func annotationsRoundTripThroughExistingTimedAndPermanentStores(permanent: Bool) async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let path: String
    let png = image()
    let id: UUID
    var annotation = ClipboardAnnotation(
      isFavorite: true, group: "  相册  ", tags: [" café "], note: "旅行札记",
      ocrText: "Document 识别原文")
    do {
      let repository = ClipboardHistoryRepository(directory: directory, now: { date })
      try await repository.setMode(.disk)
      if permanent { try await repository.setRetention(.forever) }
      path = try #require(try await repository.diskUsage()).fileURL.path
      let version = try ClipboardSQLiteConnection(path: path)
      #expect(try version.integer("PRAGMA user_version") == (permanent ? 3 : 2))
      id = try await repository.record(image: png)
      try await repository.setPinned(true, id: id)
      let original = try #require(try await repository.backupEntries().first)
      #expect(original.annotation == ClipboardAnnotation())
      #expect(original.image == nil)
      try await repository.updateAnnotation(annotation, for: original)
      annotation.group = "相册"
      annotation.tags = ["café"]
      #expect(try version.integer("PRAGMA user_version") == (permanent ? 5 : 4))
      let repeatedID = try await repository.record(
        image: png, sourceBundleID: "com.example.Sampler")
      #expect(repeatedID == id)
    }
    let reopened = ClipboardHistoryRepository(directory: directory, now: { date })
    try await reopened.setMode(.disk)
    #expect(await reopened.retention == (permanent ? .forever : .week))
    let page = try await reopened.page(
      offset: 0, limit: 1, query: "识别原文", pinnedOnly: true, kind: .image,
      category: .image, sourceKey: "com.example.sampler", since: date,
      favoritesOnly: true, group: "相册", tag: "cafe\u{301}")
    let entry = try #require(page.entries.first)
    #expect(page.total == 1 && entry.id == id && entry.image == nil)
    #expect(entry.annotation == annotation)
    #expect(try await reopened.image(id: id) == png)
    try await reopened.updateAnnotation(.init(), for: entry)
    let version = try ClipboardSQLiteConnection(path: path)
    #expect(try version.integer("PRAGMA user_version") == (permanent ? 3 : 2))
    #expect(try await reopened.backupEntries().first?.isPinned == true)
  }

  @Test func sessionEditsAndSavedEditsShareThePageAndRenameTransaction() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let repository = ClipboardHistoryRepository(directory: directory, now: { date })
    try await repository.record(text: "session text")
    let session = try #require(try await repository.list().first)
    let annotation = ClipboardAnnotation(
      isFavorite: true, group: "组一", tags: ["team"], note: "reference")
    try await repository.updateAnnotation(annotation, for: session)
    try await repository.setMode(.disk)
    try await repository.record(text: "saved text")
    let saved = try #require(try await repository.backupEntries().first)
    try await repository.updateAnnotation(annotation, for: saved)
    let page = try await repository.page(
      offset: 1, limit: 1, query: "reference", pinnedOnly: false, kind: .text,
      category: .text, sourceKey: "", since: date, favoritesOnly: true, group: "组一", tag: "team")
    #expect(page.total == 2 && page.entries.count == 1)

    try await repository.renameGroup("组一", to: " 组二 ")
    let renamed = try await repository.page(
      offset: 0, limit: 10, query: "组二", pinnedOnly: false, kind: nil,
      category: nil, sourceKey: nil, since: nil, favoritesOnly: true, group: "组二")
    #expect(page.revision != renamed.revision && renamed.total == 2)
    let oldGroup = try await repository.page(
      offset: 0, limit: 10, query: "", pinnedOnly: false, kind: nil,
      category: nil, sourceKey: nil, since: nil, group: "组一")
    #expect(oldGroup.total == 0)
    #expect(try await repository.backupEntries().map(\.id) == [saved.id])
    let oldSession = try #require(renamed.entries.first { $0.id == session.id })
    try await repository.saveToDisk(id: session.id)
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await repository.updateAnnotation(.init(), for: oldSession)
    }
    try await repository.renameGroup("组二", to: "")
    let dissolved = try await repository.backupEntries()
    #expect(dissolved.count == 2)
    #expect(dissolved.allSatisfy { $0.annotation.group.isEmpty && $0.annotation.isFavorite })
  }

  @Test func validationAndStaleWritesLeaveTheEntryIntact() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let repository = ClipboardHistoryRepository(directory: directory, now: { date })
    try await repository.setMode(.disk)
    try await repository.record(text: "sample")
    let entry = try #require(try await repository.backupEntries().first)
    let invalid = [
      ClipboardAnnotation(group: String(repeating: "组", count: 65)),
      ClipboardAnnotation(tags: Array(repeating: "tag", count: 17)),
      ClipboardAnnotation(tags: [String(repeating: "标", count: 33)]),
      ClipboardAnnotation(note: String(repeating: "n", count: 2049)),
      ClipboardAnnotation(note: "password=anexamplephrase"),
      ClipboardAnnotation(ocrText: "text rows do not carry OCR"),
    ]
    for annotation in invalid {
      await #expect(throws: ClipboardHistoryError.invalidText) {
        try await repository.updateAnnotation(annotation, for: entry)
      }
    }
    #expect(try await repository.backupEntries() == [entry])
    try await repository.updateAnnotation(.init(isFavorite: true), for: entry)
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await repository.updateAnnotation(.init(note: "stale"), for: entry)
    }
    #expect(try await repository.backupEntries().first?.annotation == .init(isFavorite: true))
  }

  @Test(arguments: [false, true])
  func legacyAnnotationRemainsReadableAndCanBeCleared(permanent: Bool) async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let legacy = restored(
      text: "historical sample", pinned: true,
      annotation: .init(isFavorite: true, group: "Archive", note: "password=anexamplephrase"))
    let ordinary = restored(text: "ordinary sample")
    do {
      let repository = ClipboardHistoryRepository(directory: directory, now: { date })
      try await repository.setMode(.disk)
      if permanent { try await repository.setRetention(.forever) }
      await #expect(throws: ClipboardHistoryError.invalidText) {
        try await repository.restoreEntries([ordinary, legacy], replacing: false, confirming: [])
      }
      #expect(try await repository.backupEntries().isEmpty)

      let malformed = restored(text: "bad structure", annotation: .init(tags: [" "]))
      await #expect(throws: ClipboardHistoryError.invalidText) {
        try await repository.restoreEntries(
          [malformed], replacing: false, confirming: [], allowLegacyText: true)
      }
      // Simulate text admitted under a prior scanner policy.
      try await repository.restoreEntries(
        [ordinary, legacy], replacing: false, confirming: [], allowLegacyText: true)
    }

    let reopened = ClipboardHistoryRepository(directory: directory, now: { date })
    try await reopened.setMode(.disk)
    let entries = try await reopened.backupEntries()
    #expect(entries.count == 2 && entries.contains(legacy) && entries.contains(ordinary))
    try await reopened.renameGroup("Archive", to: "Reviewed", confirming: entries)
    let member = try #require(try await reopened.backupEntries().first { $0.id == legacy.id })
    #expect(member.annotation.note == legacy.annotation.note)
    var annotation = member.annotation
    annotation.note = ""
    try await reopened.updateAnnotation(annotation, for: member)
    let cleared = try #require(try await reopened.backupEntries().first { $0.id == legacy.id })
    #expect(cleared.annotation == .init(isFavorite: true, group: "Reviewed"))
    #expect(cleared.isPinned && cleared.contentHashHex == legacy.contentHashHex)
  }

  @Test func renameAndDissolveRequireTheConfirmedGroupMembership() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let repository = ClipboardHistoryRepository(directory: directory, now: { date })
    try await repository.setMode(.disk)
    let previous = restored(text: "previous member", annotation: .init(group: "Review"))
    let replacement = restored(text: "replacement member")
    try await repository.restoreEntries([previous, replacement], replacing: false, confirming: [])
    let oldSnapshot = try await repository.backupEntries()
    try await repository.updateAnnotation(.init(), for: previous)
    try await repository.updateAnnotation(.init(group: "Review"), for: replacement)
    let current = try await repository.backupEntries()
    let currentMember = try #require(current.first { $0.id == replacement.id })
    let mismatchedDigest = restored(
      id: replacement.id, text: "different payload", annotation: .init(group: "Review"))

    for (name, snapshot) in [("Renamed", oldSnapshot), ("", [mismatchedDigest])] {
      await #expect(throws: ClipboardHistoryError.stalePreview) {
        try await repository.renameGroup("Review", to: name, confirming: snapshot)
      }
    }
    #expect(try await repository.backupEntries() == current)

    var entryEdit = currentMember.annotation
    entryEdit.note = "unrelated metadata update"
    try await repository.updateAnnotation(entryEdit, for: currentMember)
    try await repository.renameGroup("Review", to: "Renamed", confirming: Array(current.reversed()))
    let renamed = try await repository.backupEntries()
    #expect(renamed.first { $0.id == replacement.id }?.annotation.group == "Renamed")
    #expect(renamed.first { $0.id == replacement.id }?.annotation.note == entryEdit.note)
    try await repository.renameGroup("Renamed", to: "", confirming: renamed)
    #expect(try await repository.backupEntries().allSatisfy { $0.annotation.group.isEmpty })
  }

  @Test func restoreRechecksSavedMetadataAndPreservesSessionAndLocalDuplicates() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let repository = ClipboardHistoryRepository(directory: directory, now: { date })
    try await repository.record(text: "session")
    try await repository.setMode(.disk)
    try await repository.record(text: "local")
    let original = try await repository.backupEntries()
    let local = try #require(original.first)
    let favorite = ClipboardAnnotation(isFavorite: true)
    try await repository.updateAnnotation(favorite, for: local)
    let duplicate = restored(text: "local", annotation: .init(note: "incoming"))
    let incoming = restored(text: "additional", pinned: true, annotation: .init(group: "import"))
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await repository.restoreEntries(
        [duplicate, incoming], replacing: false, confirming: original)
    }
    let current = try await repository.backupEntries()
    for conflict in [restored(text: "session"), restored(id: local.id, text: "new payload")] {
      await #expect(throws: ClipboardHistoryError.stalePreview) {
        try await repository.restoreEntries(
          [incoming, conflict], replacing: true, confirming: current)
      }
    }
    #expect(try await repository.backupEntries() == current)

    try await repository.restoreEntries(
      [duplicate, incoming], replacing: false, confirming: current)
    let merged = try await repository.backupEntries()
    #expect(merged.count == 2 && merged.contains(incoming))
    #expect(merged.first { $0.id == local.id }?.annotation == favorite)
    try await repository.restoreEntries(
      [duplicate], replacing: true, confirming: Array(merged.reversed()))
    #expect(try await repository.backupEntries() == [duplicate])
    #expect(try await repository.list().filter { !$0.isPersisted }.map(\.text) == ["session"])
  }

  @Test func restoreRejectsExpiryAndRollsBackWhenSQLiteRunsOutOfPages() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let confirmed: [ClipboardEntry]
    do {
      let repository = ClipboardHistoryRepository(directory: directory, now: { date })
      try await repository.setDiskLimitMiB(16)
      try await repository.setMode(.disk)
      try await repository.record(text: "original")
      let original = try #require(try await repository.backupEntries().first)
      try await repository.updateAnnotation(.init(group: "retained"), for: original)
      confirmed = try await repository.backupEntries()
      let expired = ClipboardEntry(
        id: UUID(), text: "expired", copiedAt: date - ClipboardRetention.week.interval,
        isPersisted: true)
      await #expect(throws: ClipboardHistoryError.capacityExceeded) {
        try await repository.restoreEntries([expired], replacing: true, confirming: confirmed)
      }
      let oversizedRestore = [UInt8(1), 2].map { tag in
        ClipboardEntry(
          id: UUID(), kind: .image, image: image(size: 9 * 1024 * 1024, tag: tag),
          copiedAt: date, isPersisted: true, annotation: .init(ocrText: "image notes"))
      }
      await #expect(throws: ClipboardHistoryError.capacityExceeded) {
        try await repository.restoreEntries(
          oversizedRestore, replacing: true, confirming: confirmed)
      }
      #expect(try await repository.backupEntries() == confirmed)
    }
    let reopened = ClipboardHistoryRepository(directory: directory, now: { date })
    try await reopened.setMode(.disk)
    #expect(try await reopened.backupEntries() == confirmed)
  }

  private func fixture() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return directory
  }

  private func restored(
    id: UUID = UUID(), text: String, pinned: Bool = false, annotation: ClipboardAnnotation = .init()
  ) -> ClipboardEntry {
    ClipboardEntry(
      id: id, text: text, copiedAt: date, isPinned: pinned, isPersisted: true,
      annotation: annotation)
  }

  private func image(size: Int = 64, tag: UInt8 = 0) -> ClipboardImage {
    var bytes = Data(repeating: tag, count: size)
    bytes.replaceSubrange(0..<8, with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    return ClipboardImage(pngData: bytes, pixelWidth: 32, pixelHeight: 24)
  }
}
