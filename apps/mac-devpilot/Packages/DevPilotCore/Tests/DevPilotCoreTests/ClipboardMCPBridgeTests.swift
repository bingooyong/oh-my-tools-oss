import Darwin
import Foundation
import Testing

@testable import DevPilotCore

@Suite("Clipboard local read-only MCP bridge")
struct ClipboardMCPBridgeTests {
  // MARK: - Synthetic fixtures (never real credentials)

  private static let syntheticOpenAIKey = "sk-proj-EXAMPLE0123456789abcdefghij"
  private static let syntheticGitHubToken = "ghp_EXAMPLE0123456789abcdefghij"
  private static let syntheticStripeKey = "sk_test_EXAMPLE0123456789ab"
  private static let syntheticAPIKeyAssignment = "OPENAI_API_KEY=EXAMPLEvalue1234567890"
  private static let syntheticGoogleKey = "AIzaEXAMPLE0123456789abcdefghijklmno"
  private static let baseDate = Date(timeIntervalSince1970: 1_750_000_000)

  private final class LockedDate: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(_ initial: Date) {
      self.value = initial
    }

    func get() -> Date {
      lock.lock()
      defer { lock.unlock() }
      return value
    }

    func set(_ next: Date) {
      lock.lock()
      value = next
      lock.unlock()
    }
  }

  private static func minimalPNG(width: Int = 1, height: Int = 1, tag: UInt8 = 0) -> ClipboardImage {
    // Valid PNG signature + >= 24 bytes for ClipboardCapturePolicy.permitsImage.
    var data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    data.append(contentsOf: [0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52])
    var w = UInt32(width).bigEndian
    var h = UInt32(height).bigEndian
    withUnsafeBytes(of: &w) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: &h) { data.append(contentsOf: $0) }
    data.append(contentsOf: [0x08, 0x06, 0x00, 0x00, 0x00, tag, 0x00, 0x00, 0x00])
    return ClipboardImage(pngData: data, pixelWidth: width, pixelHeight: height)
  }

  private func makeTempDir(prefix: String = "dp-mcp-t") -> URL {
    let shortID = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
    return URL(fileURLWithPath: "/private/tmp/\(prefix)-\(getuid())-\(shortID)", isDirectory: true)
  }

  private func makeRepositoryDir() throws -> URL {
    let url = makeTempDir(prefix: "dp-repo")
    try FileManager.default.createDirectory(
      at: url, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    return url
  }

  // MARK: - Raw Unix socket test client

  private func connectUnixSocket(path: String) throws -> Int32 {
    var address = sockaddr_un()
    let utf8 = Array(path.utf8)
    guard utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
      throw NSError(domain: "TestSocket", code: 1)
    }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { bytes in
      bytes.copyBytes(from: utf8 + [0])
    }
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else {
      throw NSError(domain: "TestSocket", code: Int(errno))
    }
    var noSigPipe: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
    let result = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if result != 0 {
      let code = errno
      _ = Darwin.close(fd)
      throw NSError(domain: "TestSocket", code: Int(code))
    }
    return fd
  }

  private func writeAll(fd: Int32, data: Data) -> Bool {
    data.withUnsafeBytes { raw in
      guard let base = raw.baseAddress else { return true }
      var offset = 0
      while offset < raw.count {
        let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
        if written < 0 {
          if errno == EINTR { continue }
          return false
        }
        guard written > 0 else { return false }
        offset += written
      }
      return true
    }
  }

  private func readLine(fd: Int32, timeoutMS: Int32 = 3_000) -> Data? {
    var result = Data()
    var byte: UInt8 = 0
    let deadline = ContinuousClock.now.advanced(by: .milliseconds(Int(timeoutMS)))
    while ContinuousClock.now < deadline {
      var item = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
      let polled = Darwin.poll(&item, 1, 100)
      if polled < 0 {
        if errno == EINTR { continue }
        return nil
      }
      if polled == 0 { continue }
      let count = Darwin.read(fd, &byte, 1)
      if count <= 0 {
        return result.isEmpty ? nil : result
      }
      if byte == 0x0A {
        return result
      }
      result.append(byte)
    }
    return nil
  }

  private func sendJSONRPC(
    fd: Int32,
    id: Int,
    method: String,
    params: [String: Any]? = nil
  ) throws -> [String: Any] {
    var payload: [String: Any] = [
      "jsonrpc": "2.0",
      "id": id,
      "method": method,
    ]
    if let params {
      payload["params"] = params
    }
    var data = try JSONSerialization.data(withJSONObject: payload)
    data.append(0x0A)
    #expect(writeAll(fd: fd, data: data))
    let line = try #require(readLine(fd: fd))
    let object = try JSONSerialization.jsonObject(with: line)
    return try #require(object as? [String: Any])
  }

  private func callTool(
    fd: Int32,
    id: Int,
    name: String,
    arguments: [String: Any] = [:]
  ) throws -> (isError: Bool, text: String) {
    let response = try sendJSONRPC(
      fd: fd, id: id, method: "tools/call",
      params: ["name": name, "arguments": arguments])
    let result = try #require(response["result"] as? [String: Any])
    let isError = (result["isError"] as? Bool) ?? false
    let content = try #require(result["content"] as? [[String: Any]])
    let text = try #require(content.first?["text"] as? String)
    return (isError, text)
  }

  private func decodeToolJSON(_ text: String) throws -> [String: Any] {
    let object = try JSONSerialization.jsonObject(with: Data(text.utf8))
    return try #require(object as? [String: Any])
  }

  // MARK: - 1. Socket permissions & unlink on stop

  @Test func createsPrivateDirectoryAndSocketAndUnlinksImmediatelyOnStop() throws {
    let socketDir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: socketDir) }

    let repoDir = try makeRepositoryDir()
    defer { try? FileManager.default.removeItem(at: repoDir) }
    let repository = ClipboardHistoryRepository(directory: repoDir, now: { Self.baseDate })
    let engine = ClipboardMCPEngine(repository: repository)
    let server = try ClipboardMCPServer(directoryURL: socketDir, engine: engine)

    try server.start()

    var dirStat = stat()
    #expect(lstat(socketDir.path, &dirStat) == 0)
    #expect((dirStat.st_mode & S_IFMT) == S_IFDIR)
    #expect(dirStat.st_uid == getuid())
    #expect((dirStat.st_mode & 0o777) == 0o700)

    var sockStat = stat()
    #expect(lstat(server.socketPath, &sockStat) == 0)
    #expect((sockStat.st_mode & S_IFMT) == S_IFSOCK)
    #expect(sockStat.st_uid == getuid())
    #expect((sockStat.st_mode & 0o777) == 0o600)

    #expect(throws: ClipboardMCPServerError.alreadyRunning) {
      try server.start()
    }

    server.stop()

    var afterStat = stat()
    #expect(lstat(server.socketPath, &afterStat) != 0)
    #expect(errno == ENOENT)
  }

  // MARK: - 2. Refuse non-socket stale file, permissive dir, bad path

  @Test func refusesStaleNonSocketFileAndPermissiveDirectory() throws {
    let socketDir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: socketDir) }

    let repoDir = try makeRepositoryDir()
    defer { try? FileManager.default.removeItem(at: repoDir) }
    let repository = ClipboardHistoryRepository(directory: repoDir, now: { Self.baseDate })
    let engine = ClipboardMCPEngine(repository: repository)

    // Case A: regular file at socket path must NOT be unlinked.
    try FileManager.default.createDirectory(
      at: socketDir, withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700])
    let regularFile = socketDir.appendingPathComponent(ClipboardMCPServer.defaultSocketName)
    let sentinel = Data("keep-me".utf8)
    try sentinel.write(to: regularFile)

    let server = try ClipboardMCPServer(directoryURL: socketDir, engine: engine)
    #expect(throws: ClipboardMCPServerError.unsafeStorage) {
      try server.start()
    }
    #expect(try Data(contentsOf: regularFile) == sentinel)
    try FileManager.default.removeItem(at: regularFile)

    // Case B: permissive directory (0o755) must fail closed.
    #expect(chmod(socketDir.path, 0o755) == 0)
    #expect(throws: ClipboardMCPServerError.unsafeStorage) {
      try server.start()
    }

    // Case C: overlong socket path (> 103 bytes) rejected.
    let tooLongDir = URL(
      fileURLWithPath: "/private/tmp/" + String(repeating: "a", count: 100), isDirectory: true)
    #expect(throws: ClipboardMCPServerError.invalidSocketPath) {
      _ = try ClipboardMCPServer(directoryURL: tooLongDir, engine: engine)
    }

    // Case D: socketName containing slash rejected.
    #expect(throws: ClipboardMCPServerError.invalidSocketPath) {
      _ = try ClipboardMCPServer(directoryURL: socketDir, socketName: "a/b.sock", engine: engine)
    }
  }

  // MARK: - 3. Protocol handshake, ping, notifications, read-only tools/list

  @Test func handshakePingNotificationsAndReadOnlyToolsList() async throws {
    let socketDir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: socketDir) }
    let repoDir = try makeRepositoryDir()
    defer { try? FileManager.default.removeItem(at: repoDir) }

    let repository = ClipboardHistoryRepository(directory: repoDir, now: { Self.baseDate })
    let engine = ClipboardMCPEngine(repository: repository)
    let server = try ClipboardMCPServer(directoryURL: socketDir, engine: engine)
    try server.start()
    defer { server.stop() }

    let fd = try connectUnixSocket(path: server.socketPath)
    defer { _ = Darwin.close(fd) }

    let initResponse = try sendJSONRPC(
      fd: fd, id: 1, method: "initialize",
      params: ["protocolVersion": "2024-11-05"])
    let initResult = try #require(initResponse["result"] as? [String: Any])
    #expect(initResult["protocolVersion"] as? String == "2024-11-05")
    let serverInfo = try #require(initResult["serverInfo"] as? [String: Any])
    #expect(serverInfo["name"] as? String == "MacDevPilot")
    #expect(serverInfo["version"] as? String == "1.0.0")
    let capabilities = try #require(initResult["capabilities"] as? [String: Any])
    #expect(capabilities["tools"] != nil)

    // Unknown protocol version falls back to 2024-11-05.
    let fallbackInit = try sendJSONRPC(
      fd: fd, id: 2, method: "initialize",
      params: ["protocolVersion": "1999-01-01"])
    let fallbackResult = try #require(fallbackInit["result"] as? [String: Any])
    #expect(fallbackResult["protocolVersion"] as? String == "2024-11-05")

    // Notification must not emit a response.
    let notification = Data(
      #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8) + Data([0x0A])
    #expect(writeAll(fd: fd, data: notification))

    // Ping succeeds immediately (proving no stray response was queued for the notification).
    let pingResponse = try sendJSONRPC(fd: fd, id: 3, method: "ping")
    #expect(pingResponse["id"] as? Int == 3)
    #expect(pingResponse["result"] is [String: Any])

    // tools/list returns exactly the 4 read-only tools.
    let toolsResponse = try sendJSONRPC(fd: fd, id: 4, method: "tools/list")
    let toolsResult = try #require(toolsResponse["result"] as? [String: Any])
    let tools = try #require(toolsResult["tools"] as? [[String: Any]])
    let names = Set(tools.compactMap { $0["name"] as? String })
    #expect(
      names == [
        "clipboard_get_current",
        "clipboard_search",
        "clipboard_get_item",
        "clipboard_list_recent_apps",
      ])
    #expect(!names.contains("clipboard_set"))
    for tool in tools {
      let annotations = try #require(tool["annotations"] as? [String: Any])
      #expect(annotations["readOnlyHint"] as? Bool == true)
      #expect(annotations["destructiveHint"] as? Bool == false)
    }

    // Unknown tool fails cleanly with JSON-RPC error -32602.
    let unknownTool = try sendJSONRPC(
      fd: fd, id: 5, method: "tools/call",
      params: ["name": "clipboard_set", "arguments": ["text": "nope"]])
    let error = try #require(unknownTool["error"] as? [String: Any])
    #expect(error["code"] as? Int == -32602)
  }

  // MARK: - 4. All 4 tools happy paths, filters, pagination, no image base64

  @Test func allFourToolsHappyPathsAndPagination() async throws {
    let socketDir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: socketDir) }
    let repoDir = try makeRepositoryDir()
    defer { try? FileManager.default.removeItem(at: repoDir) }

    let clock = LockedDate(Self.baseDate)
    let repository = ClipboardHistoryRepository(directory: repoDir, now: { clock.get() })
    try await repository.setMode(.disk)

    // Empty repository first.
    let engine = ClipboardMCPEngine(repository: repository)
    let server = try ClipboardMCPServer(directoryURL: socketDir, engine: engine)
    try server.start()
    defer { server.stop() }

    let fd = try connectUnixSocket(path: server.socketPath)
    defer { _ = Darwin.close(fd) }

    let emptyCall = try callTool(fd: fd, id: 1, name: "clipboard_get_current")
    #expect(!emptyCall.isError)
    #expect(try decodeToolJSON(emptyCall.text)["empty"] as? Bool == true)

    // Seed entries across apps and categories.
    clock.set(Self.baseDate.addingTimeInterval(10))
    let longText = String(repeating: "alpha ", count: 50) // > 200 chars
    try await repository.record(text: longText, sourceBundleID: "com.apple.Safari")

    clock.set(Self.baseDate.addingTimeInterval(20))
    try await repository.record(text: "https://example.com/docs", sourceBundleID: "com.apple.Safari")

    clock.set(Self.baseDate.addingTimeInterval(30))
    let image = Self.minimalPNG(width: 64, height: 32, tag: 1)
    let imageID = try await repository.record(image: image, sourceBundleID: "com.example.Preview")
    let imageRow = try #require(
      try await repository.page(
        offset: 0, limit: 10, query: "", pinnedOnly: false, kind: .image,
        category: nil, sourceKey: nil, since: nil
      ).entries.first)
    try await repository.updateAnnotation(
      ClipboardAnnotation(
        isFavorite: true, group: "Docs", tags: ["receipt"],
        note: "clean screenshot", ocrText: "Quarterly summary OCR line"),
      for: imageRow)

    // clipboard_get_current returns newest eligible entry (the image OCR metadata, zero base64).
    let currentCall = try callTool(fd: fd, id: 2, name: "clipboard_get_current")
    #expect(!currentCall.isError)
    let currentJSON = try decodeToolJSON(currentCall.text)
    #expect(currentJSON["empty"] as? Bool == false)
    let currentItem = try #require(currentJSON["item"] as? [String: Any])
    #expect(currentItem["id"] as? String == imageID.uuidString)
    #expect(currentItem["kind"] as? String == "image")
    #expect(currentItem["content"] as? String == "Quarterly summary OCR line")
    #expect(currentItem["ocr_preview"] as? String == "Quarterly summary OCR line")
    #expect(currentItem["image_width"] as? Int == 64)
    #expect(currentItem["image_height"] as? Int == 32)
    #expect(!currentCall.text.contains("base64"))

    // clipboard_search pagination & truncation.
    let searchPage1 = try callTool(
      fd: fd, id: 3, name: "clipboard_search",
      arguments: ["limit": 2, "offset": 0])
    let page1JSON = try decodeToolJSON(searchPage1.text)
    #expect(page1JSON["total"] as? Int == 3)
    #expect(page1JSON["has_more"] as? Bool == true)
    let page1Items = try #require(page1JSON["items"] as? [[String: Any]])
    #expect(page1Items.count == 2)

    let searchPage2 = try callTool(
      fd: fd, id: 4, name: "clipboard_search",
      arguments: ["limit": 2, "offset": 2])
    let page2JSON = try decodeToolJSON(searchPage2.text)
    #expect(page2JSON["total"] as? Int == 3)
    #expect(page2JSON["has_more"] as? Bool == false)
    let page2Items = try #require(page2JSON["items"] as? [[String: Any]])
    #expect(page2Items.count == 1)
    let preview = try #require(page2Items[0]["preview"] as? String)
    #expect(preview.count <= 200)
    #expect(preview.hasSuffix("…"))

    // Category + time window filters.
    let linkSearch = try callTool(
      fd: fd, id: 5, name: "clipboard_search",
      arguments: [
        "category": "link",
        "since_epoch_seconds": Self.baseDate.addingTimeInterval(15).timeIntervalSince1970,
        "until_epoch_seconds": Self.baseDate.addingTimeInterval(25).timeIntervalSince1970,
      ])
    let linkJSON = try decodeToolJSON(linkSearch.text)
    #expect(linkJSON["total"] as? Int == 1)

    // clipboard_get_item returns full text content.
    let longItemID = try #require(page2Items[0]["id"] as? String)
    let getItemCall = try callTool(
      fd: fd, id: 6, name: "clipboard_get_item",
      arguments: ["id": longItemID])
    #expect(!getItemCall.isError)
    let getItemJSON = try decodeToolJSON(getItemCall.text)
    #expect(getItemJSON["content"] as? String == longText)

    // clipboard_list_recent_apps sorts by count desc then recency desc.
    let appsCall = try callTool(fd: fd, id: 7, name: "clipboard_list_recent_apps")
    #expect(!appsCall.isError)
    let appsJSON = try decodeToolJSON(appsCall.text)
    let apps = try #require(appsJSON["apps"] as? [[String: Any]])
    #expect(apps.count == 2)
    #expect(apps[0]["bundle_id"] as? String == "com.apple.safari")
    #expect(apps[0]["count"] as? Int == 2)
    #expect(apps[1]["bundle_id"] as? String == "com.example.preview")
    #expect(apps[1]["count"] as? Int == 1)
  }

  // MARK: - 5. Secret filtering (legacy text + OCR/note/group/tags) & zero leak

  @Test func filtersLegacySecretsAndAnnotationSecretsWithZeroRuleLeak() async throws {
    // Sanity check synthetic fixtures actually trigger the scanner.
    #expect(ClipboardSecretScanner.shared.firstMatch(in: Self.syntheticOpenAIKey) != nil)
    #expect(ClipboardSecretScanner.shared.firstMatch(in: Self.syntheticGitHubToken) != nil)
    #expect(ClipboardSecretScanner.shared.firstMatch(in: Self.syntheticStripeKey) != nil)
    #expect(ClipboardSecretScanner.shared.firstMatch(in: Self.syntheticAPIKeyAssignment) != nil)
    #expect(ClipboardSecretScanner.shared.firstMatch(in: Self.syntheticGoogleKey) != nil)

    let socketDir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: socketDir) }
    let repoDir = try makeRepositoryDir()
    defer { try? FileManager.default.removeItem(at: repoDir) }

    let repository = ClipboardHistoryRepository(directory: repoDir, now: { Self.baseDate })
    try await repository.setMode(.disk)

    let cleanID = UUID()
    let secretTextID = UUID()
    let secretOCRID = UUID()
    let secretNoteID = UUID()
    let secretGroupID = UUID()
    let secretTagID = UUID()

    let rows: [ClipboardEntry] = [
      ClipboardEntry(
        id: cleanID, kind: .text, text: "safe meeting notes",
        copiedAt: Self.baseDate.addingTimeInterval(1), sourceBundleID: "com.example.Clean",
        isPersisted: true),
      ClipboardEntry(
        id: secretTextID, kind: .text, text: "key: \(Self.syntheticOpenAIKey)",
        copiedAt: Self.baseDate.addingTimeInterval(2), sourceBundleID: "com.example.SecretText",
        isPersisted: true),
      ClipboardEntry(
        id: secretOCRID, kind: .image, image: Self.minimalPNG(tag: 2),
        copiedAt: Self.baseDate.addingTimeInterval(3), sourceBundleID: "com.example.SecretOCR",
        isPersisted: true,
        annotation: ClipboardAnnotation(ocrText: Self.syntheticGitHubToken)),
      ClipboardEntry(
        id: secretNoteID, kind: .text, text: "looks harmless note",
        copiedAt: Self.baseDate.addingTimeInterval(4), sourceBundleID: "com.example.SecretNote",
        isPersisted: true,
        annotation: ClipboardAnnotation(note: Self.syntheticGoogleKey)),
      ClipboardEntry(
        id: secretGroupID, kind: .text, text: "looks harmless group",
        copiedAt: Self.baseDate.addingTimeInterval(5), sourceBundleID: "com.example.SecretGroup",
        isPersisted: true,
        annotation: ClipboardAnnotation(group: Self.syntheticAPIKeyAssignment)),
      ClipboardEntry(
        id: secretTagID, kind: .text, text: "looks harmless tag",
        copiedAt: Self.baseDate.addingTimeInterval(6), sourceBundleID: "com.example.SecretTag",
        isPersisted: true,
        annotation: ClipboardAnnotation(tags: [Self.syntheticStripeKey])),
    ]

    try await repository.restoreEntries(
      rows, replacing: true, confirming: [], allowLegacyText: true)

    let engine = ClipboardMCPEngine(repository: repository)
    let server = try ClipboardMCPServer(directoryURL: socketDir, engine: engine)
    try server.start()
    defer { server.stop() }

    let fd = try connectUnixSocket(path: server.socketPath)
    defer { _ = Darwin.close(fd) }

    // 1. get_current skips all 5 newer secret-bearing rows.
    let current = try callTool(fd: fd, id: 1, name: "clipboard_get_current")
    #expect(!current.isError)
    let currentItem = try #require(try decodeToolJSON(current.text)["item"] as? [String: Any])
    #expect(currentItem["id"] as? String == cleanID.uuidString)

    // 2. search excludes all secret-bearing rows BEFORE counting total.
    let search = try callTool(fd: fd, id: 2, name: "clipboard_search")
    let searchJSON = try decodeToolJSON(search.text)
    #expect(searchJSON["total"] as? Int == 1)

    // 3. list_recent_apps excludes all secret-bearing source apps.
    let apps = try callTool(fd: fd, id: 3, name: "clipboard_list_recent_apps")
    let appsList = try #require(try decodeToolJSON(apps.text)["apps"] as? [[String: Any]])
    #expect(appsList.count == 1)
    #expect(appsList[0]["bundle_id"] as? String == "com.example.clean")

    // 4. get_item collapses every secret-bearing UUID to "Item not found" with zero rule leak.
    let missingID = UUID()
    let missing = try callTool(
      fd: fd, id: 4, name: "clipboard_get_item", arguments: ["id": missingID.uuidString])
    #expect(missing.isError)
    #expect(missing.text == "Item not found")

    let allResponses = [current.text, search.text, apps.text, missing.text]
    var collected = allResponses
    for (index, secretID) in [secretTextID, secretOCRID, secretNoteID, secretGroupID, secretTagID]
      .enumerated()
    {
      let response = try callTool(
        fd: fd, id: 10 + index, name: "clipboard_get_item",
        arguments: ["id": secretID.uuidString])
      #expect(response.isError == missing.isError)
      #expect(response.text == missing.text)
      collected.append(response.text)
    }

    let combined = collected.joined(separator: "\n")
    for secret in [
      Self.syntheticOpenAIKey, Self.syntheticGitHubToken, Self.syntheticStripeKey,
      Self.syntheticAPIKeyAssignment, Self.syntheticGoogleKey,
    ] {
      #expect(!combined.contains(secret))
    }
    for rule in ClipboardSecretScanner.Rule.allCases {
      #expect(!combined.contains(rule.rawValue))
    }
  }

  // MARK: - 6. Blocklist pre-count exclusion & oracle collapse

  @Test func blocklistExcludesBeforeCountingAndPreventsExistenceOracle() async throws {
    let socketDir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: socketDir) }
    let repoDir = try makeRepositoryDir()
    defer { try? FileManager.default.removeItem(at: repoDir) }

    let clock = LockedDate(Self.baseDate)
    let repository = ClipboardHistoryRepository(directory: repoDir, now: { clock.get() })
    try await repository.setMode(.disk)

    clock.set(Self.baseDate.addingTimeInterval(1))
    try await repository.record(text: "allowed item", sourceBundleID: "com.example.Allowed")
    clock.set(Self.baseDate.addingTimeInterval(2))
    try await repository.record(text: "mcp blocked item", sourceBundleID: "com.example.MCPBlocked")
    clock.set(Self.baseDate.addingTimeInterval(3))
    try await repository.record(text: "user blocked item", sourceBundleID: "com.example.UserBlocked")
    clock.set(Self.baseDate.addingTimeInterval(4))
    try await repository.record(
      text: "default blocked item", sourceBundleID: "com.1password.1password")

    let allEntries = try await repository.page(
      offset: 0, limit: 10, query: "", pinnedOnly: false,
      kind: nil, category: nil, sourceKey: nil, since: nil
    ).entries
    let mcpBlockedID = try #require(
      allEntries.first { $0.sourceBundleID == "com.example.MCPBlocked" }?.id)
    let defaultBlockedID = try #require(
      allEntries.first { $0.sourceBundleID == "com.1password.1password" }?.id)

    let policy = ClipboardMCPAccessPolicy(
      userExcludedBundleIDs: ["COM.EXAMPLE.USERBLOCKED"],
      mcpSourceAppBlocklist: ["  Com.Example.MCPBlocked  "])
    #expect(policy.excludedBundleIDs.contains("com.1password.1password"))
    #expect(policy.excludedBundleIDs.contains("com.example.userblocked"))
    #expect(policy.excludedBundleIDs.contains("com.example.mcpblocked"))

    // Verify 100-entry cap on mcpSourceAppBlocklist.
    let oversized = Set((0..<150).map { "com.example.app\($0)" })
    let cappedPolicy = ClipboardMCPAccessPolicy(mcpSourceAppBlocklist: oversized)
    let expectedBaseCount = ClipboardCapturePolicy.defaultExcludedBundleIDs.count
    #expect(cappedPolicy.excludedBundleIDs.count == expectedBaseCount + 100)

    let engine = ClipboardMCPEngine(repository: repository, accessPolicy: policy)
    let server = try ClipboardMCPServer(directoryURL: socketDir, engine: engine)
    try server.start()
    defer { server.stop() }

    let fd = try connectUnixSocket(path: server.socketPath)
    defer { _ = Darwin.close(fd) }

    // Pre-count exclusion in search.total.
    let search = try callTool(fd: fd, id: 1, name: "clipboard_search")
    let searchJSON = try decodeToolJSON(search.text)
    #expect(searchJSON["total"] as? Int == 1)

    // Pre-count exclusion when querying blocked source_bundle_id directly.
    let blockedSearch = try callTool(
      fd: fd, id: 2, name: "clipboard_search",
      arguments: ["source_bundle_id": "com.example.mcpblocked"])
    let blockedJSON = try decodeToolJSON(blockedSearch.text)
    #expect(blockedJSON["total"] as? Int == 0)

    // Pre-count exclusion in list_recent_apps.
    let apps = try callTool(fd: fd, id: 3, name: "clipboard_list_recent_apps")
    let appsList = try #require(try decodeToolJSON(apps.text)["apps"] as? [[String: Any]])
    #expect(appsList.count == 1)
    #expect(appsList[0]["bundle_id"] as? String == "com.example.allowed")

    // Identical "Item not found" collapse.
    let missingResp = try sendJSONRPC(
      fd: fd, id: 4, method: "tools/call",
      params: ["name": "clipboard_get_item", "arguments": ["id": UUID().uuidString]])
    let blockedResp = try sendJSONRPC(
      fd: fd, id: 4, method: "tools/call",
      params: ["name": "clipboard_get_item", "arguments": ["id": mcpBlockedID.uuidString]])
    let defaultBlockedResp = try sendJSONRPC(
      fd: fd, id: 4, method: "tools/call",
      params: ["name": "clipboard_get_item", "arguments": ["id": defaultBlockedID.uuidString]])

    let missingData = try JSONSerialization.data(withJSONObject: missingResp, options: [.sortedKeys])
    let blockedData = try JSONSerialization.data(withJSONObject: blockedResp, options: [.sortedKeys])
    let defaultData = try JSONSerialization.data(
      withJSONObject: defaultBlockedResp, options: [.sortedKeys])
    #expect(missingData == blockedData)
    #expect(missingData == defaultData)
  }

  // MARK: - 7. > 1 MiB NDJSON line rejection

  @Test func rejectsOversizedLineOverOneMiBAndKeepsServerHealthy() async throws {
    let socketDir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: socketDir) }
    let repoDir = try makeRepositoryDir()
    defer { try? FileManager.default.removeItem(at: repoDir) }

    let repository = ClipboardHistoryRepository(directory: repoDir, now: { Self.baseDate })
    let engine = ClipboardMCPEngine(repository: repository)
    let server = try ClipboardMCPServer(directoryURL: socketDir, engine: engine)
    try server.start()
    defer { server.stop() }

    // Client sends > 1 MiB single line without hanging.
    let oversizedFD = try connectUnixSocket(path: server.socketPath)
    defer { _ = Darwin.close(oversizedFD) }
    var big = Data(repeating: UInt8(ascii: "x"), count: ClipboardMCPServer.maxLineBytes + 1)
    big.append(0x0A)
    _ = writeAll(fd: oversizedFD, data: big)

    // Server must close connection promptly with no response body.
    let reply = readLine(fd: oversizedFD, timeoutMS: 2_000)
    #expect(reply == nil)

    // Subsequent client remains completely healthy.
    let healthyFD = try connectUnixSocket(path: server.socketPath)
    defer { _ = Darwin.close(healthyFD) }
    let ping = try sendJSONRPC(fd: healthyFD, id: 1, method: "ping")
    #expect(ping["result"] is [String: Any])
  }

  // MARK: - 8. Concurrent client cap (8)

  @Test func enforcesMaxConcurrentClientCapOfEight() async throws {
    let socketDir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: socketDir) }
    let repoDir = try makeRepositoryDir()
    defer { try? FileManager.default.removeItem(at: repoDir) }

    let repository = ClipboardHistoryRepository(directory: repoDir, now: { Self.baseDate })
    let engine = ClipboardMCPEngine(repository: repository)
    let server = try ClipboardMCPServer(directoryURL: socketDir, engine: engine)
    try server.start()
    defer { server.stop() }

    var clients: [Int32] = []
    defer {
      for fd in clients { _ = Darwin.close(fd) }
    }

    for i in 0..<ClipboardMCPServer.maxConcurrentClients {
      let fd = try connectUnixSocket(path: server.socketPath)
      clients.append(fd)
      let ping = try sendJSONRPC(fd: fd, id: i + 1, method: "ping")
      #expect(ping["id"] as? Int == i + 1)
    }

    // 9th concurrent connection is immediately closed by the server.
    let ninth = try connectUnixSocket(path: server.socketPath)
    defer { _ = Darwin.close(ninth) }
    let request = Data(#"{"jsonrpc":"2.0","id":99,"method":"ping"}"#.utf8) + Data([0x0A])
    _ = writeAll(fd: ninth, data: request)
    let ninthReply = readLine(fd: ninth, timeoutMS: 1_500)
    #expect(ninthReply == nil)

    // Closing one slot lets a new client connect and succeed.
    let released = clients.removeFirst()
    _ = Darwin.close(released)
    try await Task.sleep(for: .milliseconds(150))

    let replacement = try connectUnixSocket(path: server.socketPath)
    clients.append(replacement)
    let replacementPing = try sendJSONRPC(fd: replacement, id: 100, method: "ping")
    #expect(replacementPing["id"] as? Int == 100)
  }

  // MARK: - 9. Config snippets escaping & real python3 relay round-trip

  @Test func configSnippetsEscapeSpecialCharsAndPythonRelayWorksEndToEnd() async throws {
    let trickyPath = "/tmp/dir \"with\" \\slash\\ `tick` $(cmd)\nline2\t\u{0007}/mcp.sock"

    for client in [ClipboardMCPClient.claudeCode, .cursor] {
      let snippet = ClipboardMCPConfigSnippets.snippet(for: client, socketPath: trickyPath)
      let parsed = try #require(
        try JSONSerialization.jsonObject(with: Data(snippet.utf8)) as? [String: Any])
      let servers = try #require(parsed["mcpServers"] as? [String: Any])
      let entry = try #require(servers[ClipboardMCPConfigSnippets.serverName] as? [String: Any])
      #expect(entry["command"] as? String == "python3")
      let args = try #require(entry["args"] as? [String])
      #expect(args.count == 3)
      #expect(args[0] == "-c")
      #expect(args[1].contains("S_ISSOCK"))
      #expect(args[1].contains("os.getuid()"))
      #expect(args[2] == trickyPath)
    }

    let codexSnippet = ClipboardMCPConfigSnippets.snippet(for: .codex, socketPath: trickyPath)
    #expect(codexSnippet.contains("[mcp_servers.\(ClipboardMCPConfigSnippets.serverName)]"))
    #expect(codexSnippet.contains("command = \"python3\""))
    #expect(codexSnippet.contains("S_ISSOCK"))
    #expect(codexSnippet.contains("os.getuid()"))
    #expect(codexSnippet.contains("\\\"with\\\""))
    #expect(codexSnippet.contains("\\\\slash\\\\"))
    #expect(codexSnippet.contains("\\n"))
    #expect(codexSnippet.contains("\\u0007"))

    // Verify TOML parses cleanly via Python's stdlib tomllib when available (Python 3.11+).
    let tomlCheck = try runSubprocess(
      executable: "/usr/bin/python3",
      arguments: [
        "-c",
        "import json,sys,tomllib;d=tomllib.loads(sys.stdin.read());print(json.dumps(d))",
      ],
      stdin: Data(codexSnippet.utf8))
    if tomlCheck.status == 0 {
      let tomlJSON = try #require(
        try JSONSerialization.jsonObject(with: tomlCheck.stdout) as? [String: Any])
      let mcpServers = try #require(tomlJSON["mcp_servers"] as? [String: Any])
      let entry = try #require(
        mcpServers[ClipboardMCPConfigSnippets.serverName] as? [String: Any])
      let args = try #require(entry["args"] as? [String])
      #expect(args.count == 3)
      #expect(args[2] == trickyPath)
    }

    // End-to-end execution of the generated Python relay against a live ClipboardMCPServer.
    let socketDir = makeTempDir()
    defer { try? FileManager.default.removeItem(at: socketDir) }
    let repoDir = try makeRepositoryDir()
    defer { try? FileManager.default.removeItem(at: repoDir) }

    let repository = ClipboardHistoryRepository(directory: repoDir, now: { Self.baseDate })
    let engine = ClipboardMCPEngine(repository: repository)
    let server = try ClipboardMCPServer(directoryURL: socketDir, engine: engine)
    try server.start()
    defer { server.stop() }

    let liveSnippet = ClipboardMCPConfigSnippets.snippet(
      for: .claudeCode, socketPath: server.socketPath)
    let liveParsed = try #require(
      try JSONSerialization.jsonObject(with: Data(liveSnippet.utf8)) as? [String: Any])
    let liveEntry = try #require(
      (liveParsed["mcpServers"] as? [String: Any])?[ClipboardMCPConfigSnippets.serverName]
        as? [String: Any])
    let liveArgs = try #require(liveEntry["args"] as? [String])

    let relayRun = try runSubprocess(
      executable: "/usr/bin/python3",
      arguments: liveArgs,
      stdin: Data(#"{"jsonrpc":"2.0","id":7,"method":"ping"}"#.utf8) + Data([0x0A]))
    #expect(relayRun.status == 0)
    let relayReply = try #require(
      try JSONSerialization.jsonObject(with: relayRun.stdout) as? [String: Any])
    #expect(relayReply["id"] as? Int == 7)
    #expect(relayReply["result"] is [String: Any])

    // Relay refuses a regular (non-socket) file.
    let nonSocket = socketDir.appendingPathComponent("not-a-socket")
    try Data("hi".utf8).write(to: nonSocket)
    let badRelay = try runSubprocess(
      executable: "/usr/bin/python3",
      arguments: ["-c", liveArgs[1], nonSocket.path],
      stdin: Data())
    #expect(badRelay.status != 0)
  }

  private func runSubprocess(
    executable: String,
    arguments: [String],
    stdin: Data
  ) throws -> (status: Int32, stdout: Data) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments

    let inPipe = Pipe()
    let outPipe = Pipe()
    process.standardInput = inPipe
    process.standardOutput = outPipe
    process.standardError = FileHandle.nullDevice

    try process.run()
    if !stdin.isEmpty {
      inPipe.fileHandleForWriting.write(stdin)
    }
    try inPipe.fileHandleForWriting.close()
    let output = outPipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return (process.terminationStatus, output)
  }
}
