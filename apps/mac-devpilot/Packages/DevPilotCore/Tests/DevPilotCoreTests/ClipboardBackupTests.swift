import CoreGraphics
import CoreImage
import CryptoKit
import Foundation
import ImageIO
import SQLite3
import Testing
import zlib

@testable import DevPilotCore

@Suite("Clipboard encrypted backups", .serialized)
struct ClipboardBackupTests {
  private static let password = "fixture password"

  @Test func roundTripPreservesSavedTextImageAndAnnotations() async throws {
    let fixture = try Fixture()
    let repository = try await fixture.openHistory()
    let text = "\u{FEFF}离线样本\u{301}\n\t保存原始文本\u{0}"
    try await repository.record(text: text, sourceBundleID: "com.example.Editor")
    let png = try makePNG()
    try await repository.record(image: ClipboardImage(pngData: png, pixelWidth: 8, pixelHeight: 6))
    for entry in try await repository.backupEntries() {
      try await repository.updateAnnotation(
        ClipboardAnnotation(
          isFavorite: true, group: "研发图文", tags: ["演示", "校验"], note: "备份测试备注",
          ocrText: entry.kind == .image ? "Offline OCR 图文" : ""), for: entry)
      try await repository.setPinned(true, id: entry.id)
    }
    let saved = try await repository.backupEntries()
    try await ClipboardBackup.export(
      saved, to: fixture.archive, password: Self.password,
      repository: repository)
    let first = try Data(contentsOf: fixture.archive)
    #expect(first.range(of: Data(text.utf8)) == nil)
    #expect(first.range(of: png) == nil)
    #expect(first.range(of: Data("备份测试备注".utf8)) == nil)
    let mode = try #require(
      FileManager.default.attributesOfItem(atPath: fixture.archive.path)[.posixPermissions] as? Int)
    #expect(mode == 0o600)

    let anotherArchive = fixture.root.appendingPathComponent("another.dpclip")
    try await ClipboardBackup.export(
      saved, to: anotherArchive, password: Self.password,
      repository: repository)
    let second = try Data(contentsOf: anotherArchive)
    #expect(first[8..<24] != second[8..<24])
    let imported = try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
    #expect(imported.map { $0.withoutPersistedImage() } == saved)
    let image = try #require(imported.first { $0.kind == .image }?.image)
    #expect(image.pngData == png)
    #expect(imported.first { $0.kind == .text }?.text.utf8.elementsEqual(text.utf8) == true)
  }

  @Test func wrongPasswordAndIncompleteEmptyArchiveAreRejected() async throws {
    let fixture = try Fixture()
    let repository = try await fixture.openHistory()
    try await ClipboardBackup.export(
      [], to: fixture.archive, password: Self.password,
      repository: repository)
    #expect(try await ClipboardBackup.read(from: fixture.archive, password: Self.password).isEmpty)
    await #expect(throws: ClipboardBackup.Failure.authenticationFailed) {
      try await ClipboardBackup.read(from: fixture.archive, password: "wrong password")
    }
    let bytes = try Data(contentsOf: fixture.archive)
    try bytes.dropLast(1).write(to: fixture.archive)
    await #expect(throws: ClipboardBackup.Failure.authenticationFailed) {
      try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
    }
  }

  @Test func tamperingReorderingTruncationAndTrailingBytesAreRejected() async throws {
    let fixture = try Fixture()
    let repository = try await fixture.openHistory()
    try await repository.record(text: "first record")
    try await repository.record(text: "second record")
    try await ClipboardBackup.export(
      try await repository.backupEntries(), to: fixture.archive, password: Self.password,
      repository: repository)
    let original = try Data(contentsOf: fixture.archive)
    let boundary = frameEnd(in: original, at: 28)
    let footer = frameEnd(in: original, at: boundary)
    var changed = original
    changed[32] ^= 0x80
    var changedHeader = original
    changedHeader[8] ^= 0x80
    let swapped =
      original.prefix(28) + original[boundary..<footer] + original[28..<boundary]
      + original.suffix(from: footer)
    for bytes in [
      changed, changedHeader, swapped, original.prefix(footer), original + Data([0]),
      original.prefix(boundary),
    ] {
      try bytes.write(to: fixture.archive)
      await #expect(throws: ClipboardBackup.Failure.authenticationFailed) {
        try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
      }
    }
  }

  @Test func exportProtectsLiveDatabaseAliasesAndPriorArchive() async throws {
    let fixture = try Fixture()
    let repository = try await fixture.openHistory()
    try await repository.record(text: "saved text only")
    let saved = try await repository.backupEntries()
    let database = fixture.storage.appendingPathComponent("history.sqlite3")
    let originalDatabase = try Data(contentsOf: database)
    await #expect(throws: ClipboardBackup.Failure.invalidFile) {
      try await ClipboardBackup.export(
        saved, to: database, password: Self.password,
        repository: repository)
    }
    let alias = fixture.root.appendingPathComponent("alias.dpclip")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: database)
    await #expect(throws: ClipboardBackup.Failure.destinationExists) {
      try await ClipboardBackup.export(
        saved, to: alias, password: Self.password,
        repository: repository)
    }
    try FileManager.default.removeItem(at: alias)
    try FileManager.default.linkItem(at: database, to: alias)
    // The repository refuses a hard-linked store before attempting to export it.
    await #expect(throws: ClipboardBackup.Failure.historyChanged) {
      try await ClipboardBackup.export(
        saved, to: alias, password: Self.password,
        repository: repository)
    }
    #expect(try Data(contentsOf: database) == originalDatabase)
    try FileManager.default.removeItem(at: alias)

    let good = try await fixture.openHistory(name: "clean")
    try await good.record(text: "current saved text")
    let goodRows = try await good.backupEntries()
    try await ClipboardBackup.export(
      goodRows, to: fixture.archive, password: Self.password,
      repository: good)
    let original = try Data(contentsOf: fixture.archive)
    await #expect(throws: ClipboardBackup.Failure.destinationExists) {
      try await ClipboardBackup.export(
        goodRows, to: fixture.archive, password: Self.password, repository: good)
    }
    // A duplicated row fails after staging and writing the first record.
    await #expect(throws: ClipboardBackup.Failure.invalidEntry) {
      try await ClipboardBackup.export(
        goodRows + goodRows, to: fixture.archive,
        password: Self.password, repository: good)
    }
    let session = ClipboardEntry(id: UUID(), text: "session text only", copiedAt: Date())
    await #expect(throws: ClipboardBackup.Failure.historyChanged) {
      try await ClipboardBackup.export(
        goodRows + [session], to: fixture.archive,
        password: Self.password, repository: good)
    }
    #expect(try Data(contentsOf: fixture.archive) == original)
    let files = try FileManager.default.contentsOfDirectory(atPath: fixture.root.path)
    #expect(files.allSatisfy { !$0.hasPrefix(".dpclip-") })
  }

  @Test func competingExportsPublishExactlyOneArchive() async throws {
    let fixture = try Fixture()
    let repository = try await fixture.openHistory()
    try await repository.record(text: "first export")
    try await repository.record(text: "second export")
    let rows = try await repository.backupEntries()
    let destination = fixture.archive
    let results = try await withThrowingTaskGroup(of: ClipboardEntry?.self) { group in
      for row in rows {
        group.addTask {
          do {
            try await ClipboardBackup.export(
              [row], to: destination, password: Self.password, repository: repository)
            return row
          } catch ClipboardBackup.Failure.destinationExists {
            return nil
          }
        }
      }
      return try await group.reduce(into: [ClipboardEntry?]()) { $0.append($1) }
    }
    #expect(results.count == 2)
    #expect(results.filter { $0 == nil }.count == 1)
    let winner = try #require(results.compactMap { $0 }.first)
    #expect(try await ClipboardBackup.read(from: destination, password: Self.password) == [winner])
  }

  @Test func authenticatedUntrustedContentMustMeetAdoptionPolicy() async throws {
    let fixture = try Fixture()
    let validPNG = try makePNG()
    let badPNG = Data(validPNG.prefix(33) + validPNG.suffix(12))
    var corruptPNG = validPNG
    let scanlines = try #require(corruptPNG.range(of: Data("IDAT".utf8)))
    corruptPNG[scanlines.upperBound] = 0
    var invalidDeflate = corruptPNG
    let crcStart = frameEnd(in: corruptPNG, at: scanlines.lowerBound - 4) + 4
    let chunk = invalidDeflate[scanlines.lowerBound..<crcStart]
    let crc = chunk.withUnsafeBytes { bytes in
      crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress, uInt(bytes.count))
    }
    invalidDeflate.replaceSubrange(crcStart..<(crcStart + 4), with: integerBytes(UInt32(crc)))
    let qrPNG = try makeOTPQRCode()
    let image = FixtureRecord(kind: "image", width: 8, height: 6)
    let valid = FixtureRecord()
    let malformed: [(FixtureRecord, Data)] = [
      (valid, Data([0xFF])),
      (valid, Data(repeating: 0x78, count: ClipboardCapturePolicy.maximumTextBytes + 1)),
      (FixtureRecord(annotation: .init(ocrText: "text item cannot have OCR")), Data([65])),
      (FixtureRecord(sourceBundleID: "invalid/bundle"), Data([65])),
      (image, badPNG),
      (image, corruptPNG),
      (image, invalidDeflate),
      (FixtureRecord(kind: "image", width: 1, height: 1), validPNG),
      (FixtureRecord(kind: "image", width: qrPNG.width, height: qrPNG.height), qrPNG.bytes),
    ]
    for (record, body) in malformed {
      try archive([record.encoded(with: body)]).write(to: fixture.archive)
      await #expect(throws: ClipboardBackup.Failure.invalidEntry) {
        try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
      }
      await #expect(throws: ClipboardBackup.Failure.invalidEntry) {
        try await ClipboardBackup.read(
          from: fixture.archive, password: Self.password, allowLegacyText: true)
      }
    }
    try archive([valid.encoded(with: Data([65]))]).write(to: fixture.archive)
    #expect(
      try await ClipboardBackup.read(from: fixture.archive, password: Self.password).count == 1)
  }

  @Test func migratedTextExportsAndRequiresExplicitConsentOnRead() async throws {
    let fixture = try Fixture()
    let text = "password=syntheticfixturepassword"
    try fixture.createV1History(texts: [text, "ordinary saved text"])
    let repository = try await fixture.openHistory()
    await #expect(throws: ClipboardHistoryError.invalidText) {
      try await repository.record(text: text)
    }
    let saved = try await repository.backupEntries()
    #expect(Set(saved.map(\.text)) == Set([text, "ordinary saved text"]))
    try await ClipboardBackup.export(
      saved, to: fixture.archive, password: Self.password, repository: repository)
    await #expect(throws: ClipboardBackup.Failure.legacyTextRequiresConsent) {
      try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
    }
    #expect(
      try await ClipboardBackup.read(
        from: fixture.archive, password: Self.password, allowLegacyText: true) == saved)

    var tampered = try Data(contentsOf: fixture.archive)
    tampered[tampered.count - 1] ^= 0x80
    try tampered.write(to: fixture.archive)
    await #expect(throws: ClipboardBackup.Failure.authenticationFailed) {
      try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
    }
  }

  @Test func storedAnnotationExportsAndRequiresExplicitConsentOnRead() async throws {
    let fixture = try Fixture()
    let annotation = ClipboardAnnotation(
      isFavorite: true, group: "Reference", note: "password=syntheticfixturepassword")
    let adopted = ClipboardEntry(
      id: UUID(), text: "saved text", copiedAt: Date(), isPersisted: true, annotation: annotation)
    do {
      let repository = try await fixture.openHistory()
      try await repository.restoreEntries(
        [adopted], replacing: false, confirming: [], allowLegacyText: true)
    }
    let repository = try await fixture.openHistory()
    let saved = try await repository.backupEntries()
    #expect(saved == [adopted])
    await #expect(throws: ClipboardHistoryError.invalidText) {
      try await repository.updateAnnotation(annotation, for: adopted)
    }
    try await ClipboardBackup.export(
      saved, to: fixture.archive, password: Self.password, repository: repository)
    await #expect(throws: ClipboardBackup.Failure.legacyTextRequiresConsent) {
      try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
    }
    let imported = try await ClipboardBackup.read(
      from: fixture.archive, password: Self.password, allowLegacyText: true)
    #expect(imported == saved)
    let destination = try await fixture.openHistory(name: "restored")
    try await destination.restoreEntries(
      imported, replacing: false, confirming: [], allowLegacyText: true)
    #expect(try await destination.backupEntries() == saved)
  }

  @Test func rejectsOversizeCountFrameAndFileBeforeAllocating() async throws {
    let fixture = try Fixture()
    let prefix = Data([0x44, 0x50, 0x43, 0x4C, 0x49, 0x50, 0, 1]) + Data(0..<16)
    let count = UInt32(ClipboardHistoryRepository.libraryEntries + 1)
    try (prefix + integerBytes(count)).write(to: fixture.archive)
    await #expect(throws: ClipboardBackup.Failure.limitExceeded) {
      try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
    }
    let tail = integerBytes(.max) + Data(repeating: 0, count: 60)
    try (prefix + integerBytes(1) + tail).write(to: fixture.archive)
    await #expect(throws: ClipboardBackup.Failure.limitExceeded) {
      try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
    }
    let file = try FileHandle(forWritingTo: fixture.archive)
    try file.truncate(atOffset: 1280 * 1024 * 1024 + 1)
    try file.close()
    await #expect(throws: ClipboardBackup.Failure.limitExceeded) {
      try await ClipboardBackup.read(from: fixture.archive, password: Self.password)
    }
  }

  private final class Fixture {
    let root: URL
    var storage: URL { root.appendingPathComponent("history", isDirectory: true) }
    var archive: URL { root.appendingPathComponent("sample.dpclip") }

    init() throws {
      root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func createV1History(texts: [String]) throws {
      try FileManager.default.createDirectory(
        at: storage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
      let url = storage.appendingPathComponent(ClipboardDiskStorage.databaseName)
      var database: OpaquePointer?
      try #require(
        sqlite3_open_v2(
          url.path, &database, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK)
      defer { sqlite3_close(database) }
      let schema = """
        PRAGMA application_id = 1146110786;
        PRAGMA user_version = 1;
        CREATE TABLE clipboard_entry (
          id TEXT PRIMARY KEY NOT NULL,
          body BLOB UNIQUE NOT NULL CHECK(length(body) BETWEEN 1 AND 65536),
          copied_at REAL NOT NULL,
          source TEXT CHECK(source IS NULL OR length(source) BETWEEN 1 AND 255),
          pinned INTEGER NOT NULL CHECK(pinned IN (0, 1))
        ) STRICT;
        """
      try #require(sqlite3_exec(database, schema, nil, nil, nil) == SQLITE_OK)
      for text in texts {
        let body = text.utf8.map { String(format: "%02x", $0) }.joined()
        let insert = """
          INSERT INTO clipboard_entry VALUES (
            '\(UUID().uuidString)', X'\(body)', \(Date().timeIntervalSinceReferenceDate), NULL, 0)
          """
        try #require(sqlite3_exec(database, insert, nil, nil, nil) == SQLITE_OK)
      }
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func openHistory(name: String = "history") async throws -> ClipboardHistoryRepository {
      let repository = ClipboardHistoryRepository(
        directory: root.appendingPathComponent(name, isDirectory: true))
      try await repository.setMode(.disk)
      return repository
    }
  }

  private struct FixtureRecord: Encodable {
    let id: UUID
    let kind: String
    let copiedAt: Double
    let sourceBundleID: String?
    let isPinned: Bool
    let width: Int
    let height: Int
    let annotation: ClipboardAnnotation

    init(
      kind: String = "text", width: Int = 0, height: Int = 0,
      annotation: ClipboardAnnotation = .init(), sourceBundleID: String? = nil
    ) {
      id = UUID()
      self.kind = kind
      copiedAt = 1234
      self.sourceBundleID = sourceBundleID
      isPinned = false
      self.width = width
      self.height = height
      self.annotation = annotation
    }

    func encoded(with body: Data) throws -> Data {
      let metadata = try JSONEncoder().encode(self)
      return integerBytes(UInt32(metadata.count)) + metadata + body
    }
  }

  private func archive(_ frames: [Data]) throws -> Data {
    // Independent PBKDF2-HMAC-SHA256 vector for the fixture password, salt 00...0F,
    // 600,000 iterations and a 32-byte key. Build authenticated hostile payloads with CryptoKit.
    let keyBytes = try #require(Data(base64Encoded: "HJR/tR/rV1aZ8Ad87CE2udv7DXjmRHKyUhZahbplEcI="))
    let key = SymmetricKey(data: keyBytes)
    let count = integerBytes(UInt32(frames.count))
    let header = Data([0x44, 0x50, 0x43, 0x4C, 0x49, 0x50, 0, 1]) + Data(0..<16) + count
    var result = header
    for (index, plaintext) in (frames + [Data()]).enumerated() {
      let length = integerBytes(UInt32(plaintext.count + 28))
      let sealed = try AES.GCM.seal(
        plaintext, using: key, authenticating: header + integerBytes(UInt32(index)) + length)
      result += length + (try #require(sealed.combined))
    }
    return result
  }

  private func frameEnd(in bytes: Data, at start: Int) -> Int {
    let length = bytes[start..<(start + 4)].reduce(0) { ($0 << 8) | Int($1) }
    return start + 4 + length
  }

  private func makePNG() throws -> Data {
    let context = try #require(
      CGContext(
        data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    )
    context.setFillColor(CGColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
    return try encodePNG(try #require(context.makeImage()))
  }

  private func makeOTPQRCode() throws -> (bytes: Data, width: Int, height: Int) {
    let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
    filter.setValue(
      Data("otpauth://totp/fixture?secret=JBSWY3DPEHPK3PXP".utf8), forKey: "inputMessage")
    let scaled = try #require(filter.outputImage).transformed(by: .init(scaleX: 8, y: 8))
    let image = try #require(CIContext().createCGImage(scaled, from: scaled.extent))
    #expect(ClipboardImageSanitizer.containsOneTimePasswordQRCode(in: image))
    return (try encodePNG(image), image.width, image.height)
  }

  private func encodePNG(_ image: CGImage) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    return try #require(ClipboardImageSanitizer.strippingTextChunks(data as Data))
  }
}

private func integerBytes(_ number: UInt32) -> Data {
  withUnsafeBytes(of: number.bigEndian) { Data($0) }
}
