import Darwin
import Foundation
import SQLite3
import Testing

@testable import DevPilotCore

@Suite(.serialized) struct ClipboardScaleTests {
  private let miB = 1024 * 1024
  private let date = Date(timeIntervalSinceReferenceDate: 750_000_000)

  @Test func diskPageFiltersBothSessionAndSavedRowsBeforeSlicing() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let repository = ClipboardHistoryRepository(directory: directory, now: { date })
    try await repository.record(
      text: "https://example.com/seance-memory", sourceBundleID: "com.example.Other")
    try await repository.record(image: image(bytes: 400, tag: 1))
    try await repository.setMode(.disk)
    try await repository.setRetention(.forever)
    for index in 0..<18 {
      try await repository.record(
        text: "https://example.com/seance-\(index)?x=100%25_y",
        sourceBundleID: index.isMultiple(of: 2) ? "COM.EXAMPLE.App" : "com.example.Other")
    }
    try await repository.record(text: "SELECT x FROM scene")
    try await repository.record(text: "séance notes")
    try await repository.record(
      image: image(bytes: 1024, tag: 2), sourceBundleID: "com.example.App")
    let snapshot = try await repository.snapshot()
    let expected = snapshot.entries.filter {
      $0.kind == .text && $0.category == .link && $0.sourceKey == "com.example.app"
    }
    #expect(expected.count == 9)
    var actual: [UUID] = []
    for offset in stride(from: 0, to: expected.count + 3, by: 3) {
      let page = try await repository.page(
        offset: offset, limit: 3, query: "SEANCE", pinnedOnly: false, kind: .text,
        category: .link, sourceKey: "com.example.app", since: date)
      #expect(page.total == expected.count)
      actual += page.entries.map(\.id)
    }
    #expect(actual == expected.map(\.id))
    let literalSearch = try await repository.page(
      offset: 0, limit: 30, query: "%25_", pinnedOnly: false, kind: .text,
      category: .link, sourceKey: nil, since: nil)
    #expect(literalSearch.total == 18)
    let newestLinks = try await repository.page(
      offset: 0, limit: 30, query: "seance", pinnedOnly: false, kind: .text,
      category: .link, sourceKey: "com.example.other", since: date)
    #expect(newestLinks.total == 10)
    #expect(newestLinks.entries.filter { !$0.isPersisted }.count == 1)
    let nullSource = try await repository.page(
      offset: 0, limit: 30, query: "", pinnedOnly: false, kind: nil,
      category: nil, sourceKey: "", since: date)
    #expect(Set(nullSource.entries.map(\.kind)) == [.text, .image])
    let future = try await repository.page(
      offset: 0, limit: 30, query: "", pinnedOnly: false, kind: nil,
      category: nil, sourceKey: nil, since: date + 1)
    #expect(future.total == 0)

    let unicode = try await repository.page(
      offset: 0, limit: 1, query: "SE\u{301}ANCE", pinnedOnly: false, kind: .text,
      category: .text, sourceKey: "", since: date)
    #expect(unicode.entries.map(\.text) == ["séance notes"])

    let before = try await repository.page(
      offset: 0, limit: 3, query: "", pinnedOnly: false, kind: nil,
      category: nil, sourceKey: nil, since: nil)
    let diskImage = try #require(snapshot.entries.first { $0.kind == .image && $0.isPersisted })
    #expect(diskImage.image == nil)
    #expect(diskImage.contentBytes == 1024)
    #expect(diskImage.imageWidth == 32 && diskImage.imageHeight == 24)
    try await repository.setPinned(true, id: diskImage.id)
    try await repository.record(
      image: image(bytes: 1024, tag: 2), sourceBundleID: "com.example.Refresh")
    let pinned = try await repository.page(
      offset: 0, limit: 1, query: "32×24", pinnedOnly: true, kind: .image,
      category: .image, sourceKey: "com.example.refresh", since: nil)
    let after = try await repository.page(
      offset: 3, limit: 3, query: "", pinnedOnly: false, kind: nil,
      category: nil, sourceKey: nil, since: nil)
    #expect(before.total == after.total && before.revision != after.revision)
    #expect(pinned.total == 1)
    #expect(pinned.entries.first?.id == diskImage.id)
    #expect(pinned.entries.first?.image == nil)
    #expect(try await repository.image(id: diskImage.id) == image(bytes: 1024, tag: 2))
    #expect(try await repository.list(pinnedOnly: true).first?.image == image(bytes: 1024, tag: 2))
  }

  @Test func cleanDiskVerifiesEntireIntersectionAndPreservesSessionAndPins() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let repository = ClipboardHistoryRepository(directory: directory, now: { date })
    let source = "com.example.test"
    try await repository.record(text: "https://example.com/memory", sourceBundleID: source)
    try await repository.setMode(.disk)
    try await repository.record(text: "https://example.com/one", sourceBundleID: source)
    try await repository.record(text: "https://example.com/two", sourceBundleID: source)
    try await repository.record(text: "https://example.com/pinned", sourceBundleID: source)
    try await repository.record(text: "other category", sourceBundleID: source)
    try await repository.record(text: "https://example.com/other")
    let pin = try #require(try await repository.list(query: "/pinned").first)
    try await repository.setPinned(true, id: pin.id)
    let before = try await repository.snapshot().entries
    let matches = before.filter {
      $0.isPersisted && !$0.isPinned && $0.category == .link && $0.sourceKey == source
    }
    #expect(matches.count == 2)
    var mismatched = matches
    mismatched[0].copiedAt += 1
    let wrong = mismatched
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await repository.cleanDisk(
        sourceKey: source, category: .link, includingPinned: false, confirming: wrong)
    }
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await repository.cleanDisk(
        sourceKey: source, category: .link, includingPinned: false,
        confirming: Array(matches.prefix(1)))
    }
    #expect(try await repository.snapshot().entries == before)
    try await repository.cleanDisk(
      sourceKey: source, category: .link, includingPinned: false,
      confirming: Array(matches.reversed()))
    let after = try await repository.snapshot()
    #expect(
      Set(after.entries.map(\.text)) == [
        "https://example.com/memory", "https://example.com/pinned", "other category",
        "https://example.com/other",
      ])
    #expect(after.usage.saved.count == 3)
    let pinned = after.entries.filter(\.isPinned)
    try await repository.cleanDisk(
      sourceKey: source, category: .link, includingPinned: true, confirming: pinned)
    await #expect(throws: ClipboardHistoryError.stalePreview) {
      try await repository.cleanDisk(
        sourceKey: source, category: .link, includingPinned: true, confirming: pinned)
    }
    let page = try await repository.page(
      offset: 0, limit: 50, query: "", pinnedOnly: false, kind: nil,
      category: nil, sourceKey: nil, since: nil)
    #expect(page.total == 3)
  }

  @Test func loweringCapacityKeepsHistoryAcrossReopenAndDeletionAllowsRetry() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let eightMiB = 8 * miB
    let ids: [UUID]
    do {
      let repository = ClipboardHistoryRepository(directory: directory, now: { date })
      try await repository.setDiskLimitMiB(32)
      try await repository.setRetention(.forever)
      try await repository.setMode(.disk)
      for tag in 1...3 { try await repository.record(image: image(bytes: eightMiB, tag: tag)) }
      let before = try await repository.snapshot()
      ids = before.entries.map(\.id)
      try await repository.setDiskLimitMiB(16)
      #expect(try await repository.snapshot().entries == before.entries)
      await #expect(throws: ClipboardHistoryError.capacityExceeded) {
        try await repository.record(text: "blocked at the lowered limit")
      }
      #expect(try await repository.snapshot().entries == before.entries)
    }
    let repository = ClipboardHistoryRepository(directory: directory, now: { date })
    try await repository.setDiskLimitMiB(16)
    try await repository.setMode(.disk)
    #expect(try await repository.snapshot().entries.map(\.id) == ids)
    try await repository.setPinned(true, id: ids[2])
    try await repository.delete(id: ids[0])
    try await repository.delete(id: ids[1])
    try await repository.record(text: "retry after deletion")
    let after = try await repository.snapshot()
    let disk = try #require(after.disk)
    #expect(disk.fileBytes > 16 * miB)
    #expect(disk.fileBytes - disk.reusableBytes < 16 * miB)
    #expect(after.entries.count == 2)
    await #expect(throws: ClipboardHistoryError.capacityExceeded) {
      try await repository.record(image: image(bytes: eightMiB, tag: 4))
    }
    #expect(try await repository.snapshot().entries == after.entries)
    let remaining = try #require(after.entries.first { $0.isPinned })
    #expect(try await repository.image(id: remaining.id).pngData.count == eightMiB)
  }

  @Test func allRowCleanupRejectsExternalReplacementWithoutDeletingEitherVersion() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let repository = ClipboardHistoryRepository(directory: directory, now: { date })
    try await repository.setMode(.disk)
    try await repository.record(text: "first stored row")
    try await repository.record(text: "second stored row")
    let rows = try await repository.snapshot().entries
    try externalSQL("UPDATE clipboard_entry SET source = 'com.example.Other'", directory: directory)
    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      try await repository.cleanDisk(
        sourceKey: nil, category: nil, includingPinned: true, confirming: rows)
    }
    let rowsAfterFailure = try externalSQL(
      "SELECT count(*) FROM clipboard_entry WHERE source = 'com.example.Other'",
      directory: directory)
    #expect(rowsAfterFailure == "2")

  }

  @Test func savedImagePayloadHashIsCheckedWhenResolved() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let original = image(bytes: 100, tag: 1)
    let id: UUID
    do {
      let repository = ClipboardHistoryRepository(directory: directory, now: { date })
      try await repository.setMode(.disk)
      try await repository.setRetention(.forever)
      try await repository.record(image: original)
      id = try #require(await repository.snapshot().entries.first?.id)
    }
    let changed = image(bytes: 100, tag: 2).pngData.map { String(format: "%02x", $0) }.joined()
    try externalSQL("UPDATE clipboard_entry SET body = X'\(changed)'", directory: directory)
    do {
      let repository = ClipboardHistoryRepository(directory: directory, now: { date })
      try await repository.setMode(.disk)
      #expect(try await repository.snapshot().entries.first?.id == id)
      await #expect(throws: ClipboardHistoryError.storageUnavailable) {
        try await repository.image(id: id)
      }
    }
    let session = ClipboardHistoryRepository(directory: directory, now: { date })
    try await session.record(image: original)
    let live = try await session.list()
    await #expect(throws: ClipboardHistoryError.storageUnavailable) {
      try await session.setMode(.disk)
    }
    #expect(await session.retention == .week)
    #expect(try await session.list() == live)
    #expect(live.first?.image == original)
  }

  @Test func largePermanentLibraryPagesAndReportsTimeAndResidentMemory() async throws {
    let directory = try fixture()
    defer { try? FileManager.default.removeItem(at: directory) }
    let imageCount = 20
    let count = ClipboardHistoryRepository.libraryEntries - imageCount - 1
    let imageBytes = 8 * miB
    let clock = ContinuousClock()
    let seedStart = clock.now
    try seedLargeLibrary(directory, count: count, imageCount: imageCount, imageBytes: imageBytes)
    let seedTime = seedStart.duration(to: clock.now)
    let beforeOpen = try residentBytes()
    let repository = ClipboardHistoryRepository(directory: directory, now: { date })
    try await repository.setDiskLimitMiB(256)
    let start = clock.now
    try await repository.setMode(.disk)
    let openTime = start.duration(to: clock.now)
    let afterOpen = try residentBytes()

    let pageSize = 100
    let snapshot = try await repository.snapshot()
    #expect(snapshot.entries.count == count + imageCount)
    #expect(snapshot.usage.saved.bytes > 128 * miB)
    #expect(snapshot.entries.allSatisfy { $0.image == nil })
    #expect(snapshot.usage.saved.bytes == snapshot.entries.reduce(0) { $0 + $1.contentBytes })
    let disk = try #require(snapshot.disk)
    #expect(disk.fileBytes > 128 * miB)
    let first = try await repository.page(
      offset: 0, limit: pageSize, query: "", pinnedOnly: false, kind: nil,
      category: nil, sourceKey: nil, since: nil)
    #expect(first.entries.map(\.id) == snapshot.entries.prefix(pageSize).map(\.id))

    var milliseconds: [Double] = []
    var ids: [UUID] = []
    for offset in stride(from: 0, to: first.total, by: pageSize) {
      let started = clock.now
      let page = try await repository.page(
        offset: offset, limit: pageSize, query: "", pinnedOnly: false, kind: nil,
        category: nil, sourceKey: nil, since: nil)
      milliseconds.append(elapsedMilliseconds(started.duration(to: clock.now)))
      #expect(page.total == first.total)
      ids += page.entries.map(\.id)
    }
    #expect(ids == snapshot.entries.map(\.id))
    let queryStart = clock.now
    let match = try await repository.page(
      offset: 0, limit: pageSize, query: "end needle", pinnedOnly: false, kind: .text,
      category: .text, sourceKey: "com.example.scale", since: nil)
    let queryTime = queryStart.duration(to: clock.now)
    #expect(match.total == 1)
    #expect(match.entries.first?.text == "end needle")
    let afterPages = try residentBytes()
    let selected = try #require(first.entries.first { $0.kind == .image })
    let imageStart = clock.now
    let resolved = try await repository.image(id: selected.id)
    let imageTime = imageStart.duration(to: clock.now)
    #expect(resolved.pngData.count == imageBytes)
    let afterImage = try residentBytes()

    let searchStart = clock.now
    let deep = try await repository.page(
      offset: 40_000, limit: 50, query: "synthetic", pinnedOnly: false, kind: .text,
      category: nil, sourceKey: nil, since: nil)
    let deepTime = searchStart.duration(to: clock.now)
    #expect(deep.total == count - 1 && deep.entries.count == 50)
    let writeStart = clock.now
    try await repository.record(text: "synthetic capture at capacity")
    let writeTime = writeStart.duration(to: clock.now)
    let refreshStart = clock.now
    let refreshed = try await repository.page(
      offset: 40_000, limit: 50, query: "synthetic", pinnedOnly: false, kind: .text,
      category: nil, sourceKey: nil, since: nil)
    let refreshTime = refreshStart.duration(to: clock.now)
    #expect(refreshed.total == count && refreshed.revision != deep.revision)
    #expect(refreshed.entries[1].id == deep.entries[0].id)
    await #expect(throws: ClipboardHistoryError.capacityExceeded) {
      try await repository.record(text: "one too many")
    }
    let afterRefresh = try residentBytes()
    milliseconds.sort()
    let pageP95 = milliseconds[(milliseconds.count - 1) * 95 / 100]
    print(
      """
      clipboard-pressure rows=\(count + imageCount) png_bytes=\(imageCount * imageBytes) database_bytes=\(disk.fileBytes)
      timings_ms seed=\(elapsedMilliseconds(seedTime)) open=\(elapsedMilliseconds(openTime)) page_p95=\(pageP95) late_search=\(elapsedMilliseconds(queryTime)) image=\(elapsedMilliseconds(imageTime))
      deep_ms search=\(elapsedMilliseconds(deepTime)) write=\(elapsedMilliseconds(writeTime)) refresh=\(elapsedMilliseconds(refreshTime))
      rss_bytes after_refresh=\(afterRefresh) before_open=\(beforeOpen) after_open=\(afterOpen) after_pages=\(afterPages) after_image=\(afterImage)
      """)
  }

  private func seedLargeLibrary(_ directory: URL, count: Int, imageCount: Int, imageBytes: Int)
    throws
  {
    let storage = try ClipboardDiskStorage(directory: directory, limitMiB: 256)
    var rows = try storage.readEntries()
    for tag in 0..<imageCount {
      let entry = ClipboardEntry(
        id: UUID(), kind: .image, image: image(bytes: imageBytes, tag: tag),
        copiedAt: date, isPersisted: true)
      try storage.apply(from: rows, to: rows + [entry], permanent: true)
      rows.append(entry.withoutPersistedImage())
    }
    let text = (0..<count).map { index in
      ClipboardEntry(
        id: UUID(), text: index == 0 ? "end needle" : "synthetic history row \(index)",
        copiedAt: date - Double(count - index), sourceBundleID: "com.example.Scale",
        isPersisted: true)
    }
    try storage.apply(from: rows, to: rows + text, permanent: true)
  }

  @discardableResult
  private func externalSQL(_ sql: String, directory: URL) throws -> String? {
    let path = directory.appendingPathComponent(ClipboardDiskStorage.databaseName).path
    var handle: OpaquePointer?
    let opened = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE, nil)
    defer { if let handle { sqlite3_close(handle) } }
    try #require(opened == SQLITE_OK)
    let database = try #require(handle)
    var pointer: OpaquePointer?
    let prepared = sqlite3_prepare_v2(database, sql, -1, &pointer, nil)
    defer { if let pointer { sqlite3_finalize(pointer) } }
    try #require(prepared == SQLITE_OK)
    let statement = try #require(pointer)
    let status = sqlite3_step(statement)
    try #require(status == SQLITE_DONE || status == SQLITE_ROW)
    return status == SQLITE_ROW
      ? sqlite3_column_text(statement, 0).map { String(cString: $0) } : nil
  }

  private func fixture() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
      at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return directory
  }

  private func image(bytes: Int, tag: Int) -> ClipboardImage {
    var data = Data(count: bytes)
    data.replaceSubrange(0..<8, with: [137, 80, 78, 71, 13, 10, 26, 10])
    data[8] = UInt8(tag)
    return ClipboardImage(pngData: data, pixelWidth: 32, pixelHeight: 24)
  }

  private func residentBytes() throws -> UInt64 {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(
      MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
    let status = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
      }
    }
    try #require(status == KERN_SUCCESS)
    return info.resident_size
  }

  private func elapsedMilliseconds(_ duration: Duration) -> Double {
    let parts = duration.components
    return Double(parts.seconds) * 1000 + Double(parts.attoseconds) / 1e15
  }
}
