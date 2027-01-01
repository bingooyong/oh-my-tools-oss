import CryptoKit
import Darwin
import Foundation
import XCTest

@testable import DevPilotCore

final class HostsStoreAggregatorTests: XCTestCase {
  private var tempDir: URL!

  override func setUpWithError() throws {
    tempDir = FileManager.default.temporaryDirectory
      .appendingPathComponent("devpilot-hosts-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(
      at: tempDir,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
  }

  override func tearDownWithError() throws {
    if let tempDir {
      // Restore write permission inside backups/ before cleanup so removeItem succeeds.
      let backupsDir = tempDir.appendingPathComponent("store/backups", isDirectory: true)
      if let items = try? FileManager.default.contentsOfDirectory(
        at: backupsDir, includingPropertiesForKeys: nil
      ) {
        for item in items {
          _ = chmod(item.path, 0o600)
        }
      }
      try? FileManager.default.removeItem(at: tempDir)
    }
  }

  // MARK: - Helpers

  private func writeFixture(_ name: String, data: Data) throws -> URL {
    let url = tempDir.appendingPathComponent(name)
    try data.write(to: url)
    return url
  }

  private func posixMode(of url: URL) throws -> mode_t {
    var st = stat()
    guard lstat(url.path, &st) == 0 else {
      throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }
    return st.st_mode & 0o7777
  }

  private func sha256Hex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  // MARK: - HostsBaselineReader

  func testBaselineReaderReadsUTF8AndComputesSHA256() throws {
    let raw = Data("127.0.0.1 localhost\n::1 localhost\n".utf8)
    let url = try writeFixture("hosts-utf8", data: raw)

    let snapshot = try HostsBaselineReader.read(from: url)
    XCTAssertEqual(snapshot.detectedEncoding, "UTF-8")
    XCTAssertFalse(snapshot.hadCRLF)
    XCTAssertFalse(snapshot.isImmutable)
    XCTAssertEqual(snapshot.byteCount, raw.count)
    XCTAssertEqual(snapshot.rawBytes, raw)
    XCTAssertEqual(snapshot.decodedText, "127.0.0.1 localhost\n::1 localhost\n")
    XCTAssertEqual(snapshot.sha256Hex, sha256Hex(raw))
  }

  func testBaselineReaderHandlesUTF8BOMAndCRLF() throws {
    var raw = Data([0xEF, 0xBB, 0xBF])
    raw.append(Data("127.0.0.1 localhost\r\n127.0.0.1 app.local\r\n".utf8))
    let url = try writeFixture("hosts-bom-crlf", data: raw)

    let snapshot = try HostsBaselineReader.read(from: url)
    XCTAssertEqual(snapshot.detectedEncoding, "UTF-8-BOM")
    XCTAssertTrue(snapshot.hadCRLF)
    XCTAssertEqual(snapshot.decodedText, "127.0.0.1 localhost\n127.0.0.1 app.local\n")
    XCTAssertEqual(snapshot.sha256Hex, sha256Hex(raw))
  }

  func testBaselineReaderDecodesUTF16LEAndUTF16BE() throws {
    let text = "# 本地开发\r\n127.0.0.1 dev.local\r\n"

    var le = Data([0xFF, 0xFE])
    for unit in text.utf16 {
      le.append(UInt8(unit & 0xFF))
      le.append(UInt8((unit >> 8) & 0xFF))
    }
    let leSnapshot = try HostsBaselineReader.read(from: writeFixture("hosts-u16le", data: le))
    XCTAssertEqual(leSnapshot.detectedEncoding, "UTF-16LE")
    XCTAssertTrue(leSnapshot.hadCRLF)
    XCTAssertEqual(leSnapshot.decodedText, "# 本地开发\n127.0.0.1 dev.local\n")
    XCTAssertEqual(leSnapshot.sha256Hex, sha256Hex(le))

    var be = Data([0xFE, 0xFF])
    for unit in text.utf16 {
      be.append(UInt8((unit >> 8) & 0xFF))
      be.append(UInt8(unit & 0xFF))
    }
    let beSnapshot = try HostsBaselineReader.read(from: writeFixture("hosts-u16be", data: be))
    XCTAssertEqual(beSnapshot.detectedEncoding, "UTF-16BE")
    XCTAssertTrue(beSnapshot.hadCRLF)
    XCTAssertEqual(beSnapshot.decodedText, "# 本地开发\n127.0.0.1 dev.local\n")
    XCTAssertEqual(beSnapshot.sha256Hex, sha256Hex(be))
  }

  func testBaselineReaderRejectsUTF32BOMsInvalidUTF8NULAndMalformedUTF16() throws {
    // UTF-32LE BOM overlaps UTF-16LE prefix (FF FE 00 00)
    XCTAssertThrowsError(
      try HostsBaselineReader.decodeStrict(Data([0xFF, 0xFE, 0x00, 0x00, 0x61, 0x00, 0x00, 0x00]))
    ) { XCTAssertEqual($0 as? HostsReadError, .unsupportedEncoding) }

    // UTF-32BE BOM
    XCTAssertThrowsError(
      try HostsBaselineReader.decodeStrict(Data([0x00, 0x00, 0xFE, 0xFF, 0x00, 0x00, 0x00, 0x61]))
    ) { XCTAssertEqual($0 as? HostsReadError, .unsupportedEncoding) }

    // Invalid UTF-8 (overlong / bare continuation)
    XCTAssertThrowsError(try HostsBaselineReader.decodeStrict(Data([0xC0, 0xAF]))) {
      XCTAssertEqual($0 as? HostsReadError, .unsupportedEncoding)
    }
    XCTAssertThrowsError(try HostsBaselineReader.decodeStrict(Data([0x80, 0x81]))) {
      XCTAssertEqual($0 as? HostsReadError, .unsupportedEncoding)
    }

    // NUL byte in UTF-8
    XCTAssertThrowsError(try HostsBaselineReader.decodeStrict(Data([0x61, 0x00, 0x62]))) {
      XCTAssertEqual($0 as? HostsReadError, .containsNUL)
    }

    // Odd-byte UTF-16LE
    XCTAssertThrowsError(try HostsBaselineReader.decodeStrict(Data([0xFF, 0xFE, 0x61]))) {
      XCTAssertEqual($0 as? HostsReadError, .unsupportedEncoding)
    }

    // Lone high surrogate in UTF-16LE
    XCTAssertThrowsError(try HostsBaselineReader.decodeStrict(Data([0xFF, 0xFE, 0x00, 0xD8]))) {
      XCTAssertEqual($0 as? HostsReadError, .unsupportedEncoding)
    }

    // NUL code unit in UTF-16LE ("a\0")
    XCTAssertThrowsError(try HostsBaselineReader.decodeStrict(Data([0xFF, 0xFE, 0x61, 0x00, 0x00, 0x00]))) {
      XCTAssertEqual($0 as? HostsReadError, .containsNUL)
    }
  }

  func testBaselineReaderRejectsSymlinkDirectoryAndOversizedFile() throws {
    let real = try writeFixture("real", data: Data("127.0.0.1 localhost\n".utf8))
    let link = tempDir.appendingPathComponent("hosts-link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

    XCTAssertThrowsError(try HostsBaselineReader.read(from: link)) {
      XCTAssertEqual($0 as? HostsReadError, .isSymlink)
    }

    let subDir = tempDir.appendingPathComponent("a-dir", isDirectory: true)
    try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
    XCTAssertThrowsError(try HostsBaselineReader.read(from: subDir)) {
      XCTAssertEqual($0 as? HostsReadError, .notRegularFile)
    }

    let huge = Data(repeating: 0x61, count: HostsSizeCaps.maxAggregatedBytes + 1)
    let hugeURL = try writeFixture("hosts-huge", data: huge)
    XCTAssertThrowsError(try HostsBaselineReader.read(from: hugeURL)) {
      XCTAssertEqual($0 as? HostsReadError, .tooLarge)
    }
  }

  func testBaselineReaderAllowsEmptyFile() throws {
    let emptyURL = try writeFixture("hosts-empty", data: Data())
    let snapshot = try HostsBaselineReader.read(from: emptyURL)
    XCTAssertEqual(snapshot.decodedText, "")
    XCTAssertEqual(snapshot.detectedEncoding, "UTF-8")
    XCTAssertFalse(snapshot.hadCRLF)
    XCTAssertEqual(snapshot.byteCount, 0)
  }

  // MARK: - HostsAggregator.aggregate

  func testAggregateAppendIdempotencySortingAndParentFolderGating() throws {
    let enabledFolder = HostsProfileNode(title: "Work", kind: .folder, isEnabled: true)
    let disabledFolder = HostsProfileNode(title: "Archive", kind: .folder, isEnabled: false)

    let p2 = HostsProfileNode(
      title: "Second",
      kind: .local,
      isEnabled: true,
      parentID: enabledFolder.id,
      sortOrder: 20,
      content: "\u{FEFF}127.0.0.1 two.local\r\n"
    )
    let p1 = HostsProfileNode(
      title: "First",
      kind: .local,
      isEnabled: true,
      parentID: enabledFolder.id,
      sortOrder: 10,
      content: "127.0.0.1 one.local\n"
    )
    let hiddenChild = HostsProfileNode(
      title: "Hidden",
      kind: .local,
      isEnabled: true,
      parentID: disabledFolder.id,
      sortOrder: 1,
      content: "127.0.0.1 hidden.local\n"
    )
    let remote = HostsProfileNode(
      title: "Remote",
      kind: .remote,
      isEnabled: true,
      sortOrder: 2,
      content: "127.0.0.1 remote.local\n"
    )

    let doc = HostsWorkspaceDocument(
      writeMode: .append,
      profiles: [enabledFolder, disabledFolder, p2, p1, hiddenChild, remote]
    )

    let baseline = "127.0.0.1 localhost\r\n"
    let first = try HostsAggregator.aggregate(baselineText: baseline, document: doc)
    let expected = """
      127.0.0.1 localhost

      \(HostsAggregator.startMarker)
      # First
      127.0.0.1 one.local

      # Second
      127.0.0.1 two.local
      \(HostsAggregator.endMarker)
      """ + "\n"
    XCTAssertEqual(first, expected)

    let second = try HostsAggregator.aggregate(baselineText: first, document: doc)
    XCTAssertEqual(second, first)
  }

  func testAggregateAppendPreservesTailAndEmptyAnchorBlock() throws {
    let baselineWithTail = """
      127.0.0.1 localhost

      \(HostsAggregator.startMarker)
      # Old
      10.0.0.1 old.local
      \(HostsAggregator.endMarker)

      # User tail
      192.168.1.9 tail.local
      """ + "\n"

    let emptyDoc = HostsWorkspaceDocument(writeMode: .append, profiles: [])
    let once = try HostsAggregator.aggregate(baselineText: baselineWithTail, document: emptyDoc)
    let expected = """
      127.0.0.1 localhost

      \(HostsAggregator.startMarker)
      \(HostsAggregator.endMarker)

      # User tail
      192.168.1.9 tail.local
      """ + "\n"
    XCTAssertEqual(once, expected)

    let twice = try HostsAggregator.aggregate(baselineText: once, document: emptyDoc)
    XCTAssertEqual(twice, once)
  }

  func testAggregateAppendRemovesEmptyBlockWhenNoTail() throws {
    let baseline = """
      127.0.0.1 localhost

      \(HostsAggregator.startMarker)
      # Old
      10.0.0.1 old.local
      \(HostsAggregator.endMarker)
      """ + "\n"

    let emptyDoc = HostsWorkspaceDocument(writeMode: .append, profiles: [])
    let once = try HostsAggregator.aggregate(baselineText: baseline, document: emptyDoc)
    XCTAssertEqual(once, "127.0.0.1 localhost\n")
    XCTAssertEqual(try HostsAggregator.aggregate(baselineText: once, document: emptyDoc), once)
  }

  func testAggregateOverwriteModeAndMarkerInjectionRejection() throws {
    let profile = HostsProfileNode(
      title: "Solo",
      kind: .local,
      isEnabled: true,
      content: "127.0.0.1 solo.local"
    )
    let overwriteDoc = HostsWorkspaceDocument(writeMode: .overwrite, profiles: [profile])
    let result = try HostsAggregator.aggregate(
      baselineText: "127.0.0.1 localhost\n", document: overwriteDoc
    )
    let expected = """
      \(HostsAggregator.startMarker)
      # Solo
      127.0.0.1 solo.local
      \(HostsAggregator.endMarker)
      """ + "\n"
    XCTAssertEqual(result, expected)
    XCTAssertEqual(try HostsAggregator.aggregate(baselineText: result, document: overwriteDoc), result)

    let emptyOverwrite = try HostsAggregator.aggregate(
      baselineText: "127.0.0.1 localhost\n",
      document: HostsWorkspaceDocument(writeMode: .overwrite, profiles: [])
    )
    XCTAssertEqual(emptyOverwrite, "")

    let injected = HostsProfileNode(
      title: "Bad",
      kind: .local,
      isEnabled: true,
      content: "127.0.0.1 a.local\n\(HostsAggregator.endMarker)\n127.0.0.1 b.local"
    )
    XCTAssertThrowsError(
      try HostsAggregator.aggregate(
        baselineText: "",
        document: HostsWorkspaceDocument(profiles: [injected])
      )
    ) { XCTAssertEqual($0 as? HostsAggregator.AggregationError, .invalidInput) }
  }

  func testAggregateRejectsPayloadOver5MiB() throws {
    // 6 enabled profiles * 950 KiB > 5 MiB.
    let chunk = String(repeating: "127.0.0.1 a.local\n", count: 54_000) // ~972 KB
    XCTAssertLessThanOrEqual(chunk.utf8.count, HostsSizeCaps.maxEntryBytes)
    let profiles = (0..<6).map { i in
      HostsProfileNode(title: "P\(i)", kind: .local, isEnabled: true, content: chunk)
    }
    let doc = HostsWorkspaceDocument(writeMode: .overwrite, profiles: profiles)
    XCTAssertThrowsError(try HostsAggregator.aggregate(baselineText: "", document: doc)) {
      XCTAssertEqual($0 as? HostsAggregator.AggregationError, .payloadTooLarge)
    }
  }

  // MARK: - Diagnostics

  func testDiagnoseSeparatesIPv4AndIPv6BucketsAndValidatesSyntax() {
    let text = """
      # System style
      127.0.0.1 localhost
      fe80::1%lo0 fe80-host.local
      127.0.0.1 foo.local _svc.local api-1.dev
      ::1 foo.local # valid dual-stack, NOT duplicate!
      10.0.0.2 FOO.LOCAL
      2001:db8::1 foo.local
      not-an-ip bad.local
      127.0.0.1
      127.0.0.1 bad!name -lead.local trail-.local a..b
      """
    let diagnostics = HostsAggregator.diagnose(text)
    let dupV4 = diagnostics.filter { $0.kind == .duplicateIPv4 }
    let dupV6 = diagnostics.filter { $0.kind == .duplicateIPv6 }
    let invalid = diagnostics.filter { $0.kind == .invalidSyntax }

    XCTAssertEqual(dupV4.map(\.lineNumber), [6])
    XCTAssertEqual(dupV6.map(\.lineNumber), [7])
    XCTAssertEqual(invalid.map(\.lineNumber), [8, 9, 10, 10, 10, 10])
  }

  // MARK: - Folder radio & validation

  func testTogglingProfileSingleFolderRadioSemantics() {
    let single = HostsProfileNode(
      title: "Env",
      kind: .folder,
      isEnabled: true,
      folderMode: .single
    )
    let dev = HostsProfileNode(title: "Dev", kind: .local, isEnabled: true, parentID: single.id)
    let prod = HostsProfileNode(title: "Prod", kind: .local, isEnabled: false, parentID: single.id)
    let multi = HostsProfileNode(
      title: "Tools",
      kind: .folder,
      isEnabled: true,
      folderMode: .multiple
    )
    let toolA = HostsProfileNode(title: "A", kind: .local, isEnabled: true, parentID: multi.id)
    let toolB = HostsProfileNode(title: "B", kind: .local, isEnabled: false, parentID: multi.id)

    let doc = HostsWorkspaceDocument(profiles: [single, dev, prod, multi, toolA, toolB])
    let switched = HostsAggregator.togglingProfile(prod.id, in: doc)
    XCTAssertFalse(switched.profiles.first(where: { $0.id == dev.id })!.isEnabled)
    XCTAssertTrue(switched.profiles.first(where: { $0.id == prod.id })!.isEnabled)

    let turnedOff = HostsAggregator.togglingProfile(prod.id, in: switched)
    XCTAssertFalse(turnedOff.profiles.first(where: { $0.id == prod.id })!.isEnabled)

    let multiToggled = HostsAggregator.togglingProfile(toolB.id, in: turnedOff)
    XCTAssertTrue(multiToggled.profiles.first(where: { $0.id == toolA.id })!.isEnabled)
    XCTAssertTrue(multiToggled.profiles.first(where: { $0.id == toolB.id })!.isEnabled)
  }

  func testIsValidDocumentEnforcesAllConstraints() {
    XCTAssertTrue(HostsAggregator.isValidDocument(HostsWorkspaceDocument()))
    XCTAssertFalse(HostsAggregator.isValidDocument(HostsWorkspaceDocument(version: 2)))

    // Duplicate IDs
    let sharedID = UUID()
    XCTAssertFalse(
      HostsAggregator.isValidDocument(
        HostsWorkspaceDocument(profiles: [
          HostsProfileNode(id: sharedID, title: "A"),
          HostsProfileNode(id: sharedID, title: "B"),
        ])
      )
    )

    // Too many profiles
    let tooMany = (0...(HostsSizeCaps.maxProfileCount)).map {
      HostsProfileNode(title: "P\($0)")
    }
    XCTAssertFalse(HostsAggregator.isValidDocument(HostsWorkspaceDocument(profiles: tooMany)))

    // Empty / long / control-char titles
    XCTAssertFalse(
      HostsAggregator.isValidDocument(
        HostsWorkspaceDocument(profiles: [HostsProfileNode(title: "   ")])
      )
    )
    XCTAssertFalse(
      HostsAggregator.isValidDocument(
        HostsWorkspaceDocument(
          profiles: [HostsProfileNode(title: String(repeating: "a", count: 65))]
        )
      )
    )
    XCTAssertFalse(
      HostsAggregator.isValidDocument(
        HostsWorkspaceDocument(profiles: [HostsProfileNode(title: "Bad\nTitle")])
      )
    )

    // Oversized & NUL content
    XCTAssertFalse(
      HostsAggregator.isValidDocument(
        HostsWorkspaceDocument(
          profiles: [
            HostsProfileNode(
              title: "Big",
              content: String(repeating: "x", count: HostsSizeCaps.maxEntryBytes + 1)
            )
          ]
        )
      )
    )
    XCTAssertFalse(
      HostsAggregator.isValidDocument(
        HostsWorkspaceDocument(profiles: [HostsProfileNode(title: "NUL", content: "a\0b")])
      )
    )

    // Non-folder parent & circular folders
    let leafParent = HostsProfileNode(title: "Leaf", kind: .local)
    let badChild = HostsProfileNode(title: "Child", kind: .local, parentID: leafParent.id)
    XCTAssertFalse(
      HostsAggregator.isValidDocument(HostsWorkspaceDocument(profiles: [leafParent, badChild]))
    )

    let idA = UUID()
    let idB = UUID()
    let folderA = HostsProfileNode(id: idA, title: "A", kind: .folder, parentID: idB)
    let folderB = HostsProfileNode(id: idB, title: "B", kind: .folder, parentID: idA)
    XCTAssertFalse(
      HostsAggregator.isValidDocument(HostsWorkspaceDocument(profiles: [folderA, folderB]))
    )
  }

  // MARK: - toggleComment

  func testToggleCommentRoundTripAndMixedRange() {
    let original = "127.0.0.1 a.local\r\n  # 127.0.0.1 b.local\r\n\r\n127.0.0.1 c.local\r\n"
    let commented = HostsAggregator.toggleComment(in: original, lineRange: 1...4)
    XCTAssertEqual(
      commented,
      "# 127.0.0.1 a.local\r\n  # # 127.0.0.1 b.local\r\n\r\n# 127.0.0.1 c.local\r\n"
    )
    let uncommented = HostsAggregator.toggleComment(in: commented, lineRange: 1...4)
    XCTAssertEqual(uncommented, original)
  }

  // MARK: - Unified Diff

  func testUnifiedDiffExactAndSummarizedLargeDiff() {
    let same = "127.0.0.1 localhost\n"
    XCTAssertTrue(HostsAggregator.unifiedDiff(before: same, after: same).isEmpty)

    let newlineDiff = HostsAggregator.unifiedDiff(before: "a", after: "a\n")
    XCTAssertFalse(newlineDiff.isEmpty)

    let before = (1...20).map { "127.0.0.\($0) host\($0).local" }.joined(separator: "\n")
    var afterLines = (1...20).map { "127.0.0.\($0) host\($0).local" }
    afterLines[9] = "10.0.0.10 host10.local"
    let after = afterLines.joined(separator: "\n")

    let diff = HostsAggregator.unifiedDiff(before: before, after: after, contextLines: 2)
    XCTAssertFalse(diff.wasSummarized)
    XCTAssertEqual(diff.addedCount, 1)
    XCTAssertEqual(diff.removedCount, 1)
    XCTAssertEqual(diff.lines.count, 6) // 2 before + removed + added + 2 after

    // Huge differing window (> 250_000 DP cells) summarizes cleanly without stalling.
    let bigBefore = (0..<600).map { "127.0.0.1 old-\($0).local" }.joined(separator: "\n")
    let bigAfter = (0..<600).map { "127.0.0.1 new-\($0).local" }.joined(separator: "\n")
    let summarized = HostsAggregator.unifiedDiff(before: bigBefore, after: bigAfter)
    XCTAssertTrue(summarized.wasSummarized)
    XCTAssertEqual(summarized.removedCount, 600)
    XCTAssertEqual(summarized.addedCount, 600)
    XCTAssertFalse(summarized.isEmpty)
  }

  // MARK: - Syntax Highlighter

  func testSyntaxHighlighterRoundTripKindsAnd128KiBCap() {
    let sample = """
      \(HostsAggregator.startMarker)
      127.0.0.1\tdev.local bad!name # inline comment\r
      # full comment
      not-an-ip
      \(HostsAggregator.endMarker)
      """
    let tokens = HostsSyntaxHighlighter.highlight(sample)
    XCTAssertEqual(tokens.map(\.text).joined(), sample)
    XCTAssertTrue(tokens.contains { $0.kind == .marker && $0.text == HostsAggregator.startMarker })
    XCTAssertTrue(tokens.contains { $0.kind == .ipAddress && $0.text == "127.0.0.1" })
    XCTAssertTrue(tokens.contains { $0.kind == .hostname && $0.text == "dev.local" })
    XCTAssertTrue(tokens.contains { $0.kind == .invalid && $0.text == "bad!name" })
    XCTAssertTrue(tokens.contains { $0.kind == .invalid && $0.text == "not-an-ip" })
    XCTAssertTrue(tokens.contains { $0.kind == .comment && $0.text == "# inline comment" })

    let oversized = String(repeating: "127.0.0.1 a.local\n", count: 8_000)
    XCTAssertGreaterThan(oversized.utf8.count, HostsSizeCaps.maxRealtimeHighlightBytes)
    let fallback = HostsSyntaxHighlighter.highlight(oversized)
    XCTAssertEqual(fallback.count, 1)
    XCTAssertEqual(fallback[0].kind, .plain)
    XCTAssertEqual(fallback[0].text, oversized)
  }

  // MARK: - HostsStore

  func testStoreSaveLoadPermissionsAndCorruptPreservation() async throws {
    let storeDir = tempDir.appendingPathComponent("store", isDirectory: true)
    let store = HostsStore(directoryURL: storeDir)

    let initial = await store.load()
    XCTAssertEqual(initial.document, HostsWorkspaceDocument())
    XCTAssertFalse(initial.needsReset)
    XCTAssertFalse(initial.hasOriginalBackup)

    let doc = HostsWorkspaceDocument(
      writeMode: .overwrite,
      flushDNSOnApply: false,
      profiles: [HostsProfileNode(title: "Local Dev", content: "127.0.0.1 dev.local\n")]
    )
    try await store.save(doc)

    XCTAssertEqual(try posixMode(of: storeDir), 0o700)
    let workspaceURL = storeDir.appendingPathComponent(HostsStore.workspaceFilename)
    XCTAssertEqual(try posixMode(of: workspaceURL), 0o600)

    let loaded = await store.load()
    XCTAssertFalse(loaded.needsReset)
    XCTAssertEqual(loaded.document.writeMode, .overwrite)
    XCTAssertEqual(loaded.document.flushDNSOnApply, false)
    XCTAssertEqual(loaded.document.profiles.first?.title, "Local Dev")

    // Corrupt workspace.json must set needsReset == true and preserve raw corrupt bytes untouched.
    let corruptBytes = Data("{not-valid-json".utf8)
    try corruptBytes.write(to: workspaceURL)
    XCTAssertEqual(chmod(workspaceURL.path, 0o600), 0)

    let corruptResult = await store.load()
    XCTAssertTrue(corruptResult.needsReset)
    XCTAssertEqual(corruptResult.document, HostsWorkspaceDocument())
    XCTAssertEqual(try Data(contentsOf: workspaceURL), corruptBytes)

    // Explicit reset replaces with clean empty doc.
    _ = try await store.reset()
    let afterReset = await store.load()
    XCTAssertFalse(afterReset.needsReset)
    XCTAssertEqual(afterReset.document, HostsWorkspaceDocument())

    // Unsafe directory permissions fail closed on save.
    XCTAssertEqual(chmod(storeDir.path, 0o755), 0)
    do {
      try await store.save(doc)
      XCTFail("Expected unsafeStorage for 0755 directory")
    } catch let error as HostsStoreError {
      XCTAssertEqual(error, .unsafeStorage)
    }
    XCTAssertEqual(chmod(storeDir.path, 0o700), 0)
  }

  func testStoreImmutableOriginalBackupAndPreConversionBackup() async throws {
    let storeDir = tempDir.appendingPathComponent("store", isDirectory: true)
    let store = HostsStore(directoryURL: storeDir)

    let originalBytes = Data("127.0.0.1 localhost\r\n".utf8)
    let originalHash = sha256Hex(originalBytes)

    // Mismatched hash must fail.
    do {
      _ = try await store.captureOriginalBaselineIfMissing(
        rawBytes: originalBytes,
        sha256Hex: String(repeating: "0", count: 64)
      )
      XCTFail("Expected backupFailed on SHA-256 mismatch")
    } catch let error as HostsStoreError {
      XCTAssertEqual(error, .backupFailed)
    }

    let firstCapture = try await store.captureOriginalBaselineIfMissing(
      rawBytes: originalBytes,
      sha256Hex: originalHash
    )
    XCTAssertTrue(firstCapture)
    let hasBackup = await store.hasOriginalBackup()
    XCTAssertTrue(hasBackup)

    let backupsDir = storeDir.appendingPathComponent(HostsStore.backupsDirectoryName, isDirectory: true)
    let originalURL = backupsDir.appendingPathComponent(HostsStore.originalBackupFilename)
    XCTAssertEqual(try posixMode(of: backupsDir), 0o700)
    XCTAssertEqual(try posixMode(of: originalURL), 0o400)

    // Second capture must NOT overwrite existing original.hosts.
    let newerBytes = Data("127.0.0.1 modified\n".utf8)
    let secondCapture = try await store.captureOriginalBaselineIfMissing(
      rawBytes: newerBytes,
      sha256Hex: sha256Hex(newerBytes)
    )
    XCTAssertFalse(secondCapture)

    let readBack = try await store.readOriginalBaseline()
    XCTAssertEqual(readBack?.rawBytes, originalBytes)
    XCTAssertEqual(readBack?.decodedText, "127.0.0.1 localhost\n")
    XCTAssertEqual(readBack?.sha256Hex, originalHash)
    XCTAssertTrue(readBack?.hadCRLF == true)

    // Pre-conversion backup saved once as 0400 .bin and path traversal rejected.
    try await store.savePreConversionBackupIfMissing(rawBytes: originalBytes, label: "crlf-initial")
    let preConvURL = backupsDir.appendingPathComponent("crlf-initial.bin")
    XCTAssertEqual(try posixMode(of: preConvURL), 0o400)
    XCTAssertEqual(try Data(contentsOf: preConvURL), originalBytes)

    do {
      try await store.savePreConversionBackupIfMissing(rawBytes: originalBytes, label: "../escape")
      XCTFail("Expected backupFailed for traversal label")
    } catch let error as HostsStoreError {
      XCTAssertEqual(error, .backupFailed)
    }
  }
}
