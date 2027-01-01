import Foundation

public struct ClipboardMCPAccessPolicy: Equatable, Sendable {
  public static let maximumMCPBlocklistEntries = 100

  public let excludedBundleIDs: Set<String>

  public init(
    userExcludedBundleIDs: Set<String> = [],
    mcpSourceAppBlocklist: Set<String> = []
  ) {
    var combined: Set<String> = []
    for bundleID in ClipboardCapturePolicy.defaultExcludedBundleIDs {
      let normalized = Self.normalize(bundleID)
      if !normalized.isEmpty { combined.insert(normalized) }
    }
    for bundleID in userExcludedBundleIDs {
      let normalized = Self.normalize(bundleID)
      if !normalized.isEmpty { combined.insert(normalized) }
    }
    let normalizedMCPBlocklist = mcpSourceAppBlocklist
      .map(Self.normalize)
      .filter { !$0.isEmpty }
    let cappedMCPBlocklist = Set(normalizedMCPBlocklist)
      .sorted()
      .prefix(Self.maximumMCPBlocklistEntries)
    combined.formUnion(cappedMCPBlocklist)
    self.excludedBundleIDs = combined
  }

  public func isBlocked(_ sourceBundleID: String?) -> Bool {
    guard let sourceBundleID else { return false }
    let normalized = Self.normalize(sourceBundleID)
    guard !normalized.isEmpty else { return false }
    return excludedBundleIDs.contains(normalized)
  }

  private static func normalize(_ value: String) -> String {
    value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }
}

public enum ClipboardMCPClient: String, CaseIterable, Identifiable, Sendable {
  case claudeCode = "Claude Code"
  case cursor = "Cursor"
  case codex = "Codex"

  public var id: String { rawValue }
  public var title: String { rawValue }
}

public enum ClipboardMCPConfigSnippets {
  public static let serverName = "mac-devpilot-clipboard"

  /// Self-contained stdio-to-Unix-domain-socket relay. The socket path is passed
  /// via `sys.argv[1]` (never interpolated into Python source) and verified with
  /// `os.lstat` (`S_ISSOCK` and `st_uid == os.getuid()`) before connecting.
  static let relayScript = """
    import os,select,socket,stat,sys
    p=sys.argv[1]
    if not os.path.isabs(p):
     raise SystemExit(1)
    try:
     st=os.lstat(p)
     if not stat.S_ISSOCK(st.st_mode) or st.st_uid!=os.getuid():
      raise SystemExit(1)
     s=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM)
     s.connect(p)
    except OSError:
     raise SystemExit(1)
    si,so=0,1
    rd=[si,s]
    try:
     while rd:
      r,_,_=select.select(rd,[],[])
      if si in r:
       d=os.read(si,65536)
       if not d:
        rd.remove(si)
        try:
         s.shutdown(socket.SHUT_WR)
        except OSError:
         pass
       else:
        s.sendall(d)
      if s in r:
       d=s.recv(65536)
       if not d:
        break
       v=memoryview(d)
       while v:
        v=v[os.write(so,v):]
    except (BrokenPipeError,OSError):
     pass
    finally:
     s.close()
    """

  public static func snippet(for client: ClipboardMCPClient, socketPath: String) -> String {
    switch client {
    case .claudeCode, .cursor:
      let escapedScript = escapeJSONString(relayScript)
      let escapedPath = escapeJSONString(socketPath)
      return """
        {
          "mcpServers": {
            "\(serverName)": {
              "command": "python3",
              "args": [
                "-c",
                \(escapedScript),
                \(escapedPath)
              ]
            }
          }
        }
        """
    case .codex:
      let escapedScript = escapeTOMLString(relayScript)
      let escapedPath = escapeTOMLString(socketPath)
      return """
        [mcp_servers.\(serverName)]
        command = "python3"
        args = ["-c", \(escapedScript), \(escapedPath)]
        """
    }
  }

  static func escapeJSONString(_ value: String) -> String {
    var result = "\""
    result.reserveCapacity(value.utf8.count + 2)
    for scalar in value.unicodeScalars {
      switch scalar.value {
      case 0x22: result.append("\\\"")
      case 0x5C: result.append("\\\\")
      case 0x08: result.append("\\b")
      case 0x0C: result.append("\\f")
      case 0x0A: result.append("\\n")
      case 0x0D: result.append("\\r")
      case 0x09: result.append("\\t")
      case 0x00..<0x20:
        result.append(String(format: "\\u%04x", scalar.value))
      default:
        result.unicodeScalars.append(scalar)
      }
    }
    result.append("\"")
    return result
  }

  static func escapeTOMLString(_ value: String) -> String {
    var result = "\""
    result.reserveCapacity(value.utf8.count + 2)
    for scalar in value.unicodeScalars {
      switch scalar.value {
      case 0x22: result.append("\\\"")
      case 0x5C: result.append("\\\\")
      case 0x08: result.append("\\b")
      case 0x0C: result.append("\\f")
      case 0x0A: result.append("\\n")
      case 0x0D: result.append("\\r")
      case 0x09: result.append("\\t")
      case 0x00..<0x20, 0x7F:
        result.append(String(format: "\\u%04x", scalar.value))
      default:
        result.unicodeScalars.append(scalar)
      }
    }
    result.append("\"")
    return result
  }
}

public struct ClipboardMCPEngine: Sendable {
  public static let protocolVersion = "2024-11-05"
  public static let supportedProtocolVersions: [String] = [
    "2025-06-18",
    "2025-03-26",
    "2024-11-05",
  ]
  public static let serverName = "MacDevPilot"
  public static let serverVersion = "1.0.0"

  static let defaultSearchLimit = 20
  static let maxSearchLimit = 50
  static let maxRecentAppsLimit = 50
  static let previewCharacterLimit = 200
  static let batchSize = 200
  static let maxScanEntries = ClipboardHistoryRepository.libraryEntries

  private static let itemNotFoundMessage = "Item not found"

  private let repository: ClipboardHistoryRepository
  private let accessPolicyProvider: @Sendable () -> ClipboardMCPAccessPolicy

  public init(
    repository: ClipboardHistoryRepository,
    accessPolicy: ClipboardMCPAccessPolicy = .init()
  ) {
    self.repository = repository
    self.accessPolicyProvider = { accessPolicy }
  }

  public init(
    repository: ClipboardHistoryRepository,
    accessPolicyProvider: @escaping @Sendable () -> ClipboardMCPAccessPolicy
  ) {
    self.repository = repository
    self.accessPolicyProvider = accessPolicyProvider
  }

  /// Screens every text-bearing field live via `ClipboardSecretScanner`.
  /// Zero `allowSensitive` bypass; never exposes rule identifiers or matched bytes.
  public static func isSecretBearing(_ entry: ClipboardEntry) -> Bool {
    let scanner = ClipboardSecretScanner.shared
    if !entry.text.isEmpty && scanner.firstMatch(in: entry.text) != nil {
      return true
    }
    let annotation = entry.annotation
    if !annotation.ocrText.isEmpty && scanner.firstMatch(in: annotation.ocrText) != nil {
      return true
    }
    if !annotation.note.isEmpty && scanner.firstMatch(in: annotation.note) != nil {
      return true
    }
    if !annotation.group.isEmpty && scanner.firstMatch(in: annotation.group) != nil {
      return true
    }
    for tag in annotation.tags {
      if !tag.isEmpty && scanner.firstMatch(in: tag) != nil {
        return true
      }
    }
    return false
  }

  public static func isEligible(
    _ entry: ClipboardEntry,
    policy: ClipboardMCPAccessPolicy
  ) -> Bool {
    !policy.isBlocked(entry.sourceBundleID) && !isSecretBearing(entry)
  }

  /// Handles a single NDJSON JSON-RPC 2.0 request payload.
  /// Returns `nil` for blank lines and notifications (e.g. `notifications/initialized`).
  public func handleRequest(_ requestData: Data) async -> Data? {
    if requestData.allSatisfy(Self.isASCIIWhitespace) {
      return nil
    }

    let parsed: ParsedRequest
    switch Self.parseRequest(requestData) {
    case .request(let request):
      parsed = request
    case .error(let errorResponse):
      return errorResponse
    }

    switch parsed.method {
    case "initialize":
      guard let id = parsed.id else { return nil }
      let negotiated = Self.negotiateProtocolVersion(requested: parsed.requestedProtocolVersion)
      return Self.encodeResult(
        id: id,
        result: [
          "protocolVersion": negotiated,
          "capabilities": ["tools": [String: Any]()],
          "serverInfo": [
            "name": Self.serverName,
            "version": Self.serverVersion,
          ],
        ])

    case "notifications/initialized":
      return nil

    case "ping":
      guard let id = parsed.id else { return nil }
      return Self.encodeResult(id: id, result: [String: Any]())

    case "tools/list":
      guard let id = parsed.id else { return nil }
      return Self.encodeResult(id: id, result: ["tools": Self.toolDefinitions()])

    case "tools/call":
      guard let id = parsed.id else { return nil }
      guard let call = parsed.toolCall else {
        return Self.encodeError(id: id, code: -32602, message: "Invalid params")
      }
      return await handleToolCall(id: id, call: call)

    default:
      guard let id = parsed.id else { return nil }
      if parsed.method.hasPrefix("notifications/") {
        return nil
      }
      return Self.encodeError(id: id, code: -32601, message: "Method not found")
    }
  }

  // MARK: - Tool dispatch

  private func handleToolCall(id: JSONRPCID, call: ToolCall) async -> Data? {
    let policy = accessPolicyProvider()
    do {
      switch call {
      case .getCurrent:
        let entry = try await fetchCurrentEligibleEntry(policy: policy)
        return Self.encodeToolJSONResult(id: id, payload: Self.currentItemPayload(entry))

      case .search(let params):
        let outcome = try await searchEligibleEntries(params: params, policy: policy)
        return Self.encodeToolJSONResult(id: id, payload: Self.searchPayload(outcome))

      case .getItem(let targetID):
        guard let targetID else {
          return Self.encodeToolError(id: id, message: Self.itemNotFoundMessage)
        }
        guard let entry = try await fetchEntry(byID: targetID),
          Self.isEligible(entry, policy: policy)
        else {
          return Self.encodeToolError(id: id, message: Self.itemNotFoundMessage)
        }
        return Self.encodeToolJSONResult(id: id, payload: Self.fullItemPayload(entry))

      case .listRecentApps(let limit):
        let apps = try await aggregateRecentApps(limit: limit, policy: policy)
        return Self.encodeToolJSONResult(id: id, payload: Self.recentAppsPayload(apps))
      }
    } catch is CancellationError {
      return nil
    } catch {
      return Self.encodeToolError(id: id, message: "Storage unavailable")
    }
  }

  // MARK: - Repository reads (bounded paging, never NSPasteboard)

  private func fetchCurrentEligibleEntry(
    policy: ClipboardMCPAccessPolicy
  ) async throws -> ClipboardEntry? {
    var repoOffset = 0
    let pageLimit = 50
    while repoOffset < Self.maxScanEntries {
      try Task.checkCancellation()
      let page = try await repository.page(
        offset: repoOffset, limit: pageLimit, query: "", pinnedOnly: false,
        kind: nil, category: nil, sourceKey: nil, since: nil)
      for entry in page.entries {
        if Self.isEligible(entry, policy: policy) {
          return entry
        }
      }
      repoOffset += page.entries.count
      if page.entries.isEmpty || repoOffset >= page.total {
        return nil
      }
    }
    return nil
  }

  private func searchEligibleEntries(
    params: SearchParams,
    policy: ClipboardMCPAccessPolicy
  ) async throws -> SearchOutcome {
    if let source = params.sourceBundleID, policy.isBlocked(source) {
      return SearchOutcome(items: [], total: 0, offset: params.offset, limit: params.limit)
    }
    if let since = params.sinceEpochSeconds, let until = params.untilEpochSeconds, since > until {
      return SearchOutcome(items: [], total: 0, offset: params.offset, limit: params.limit)
    }

    let sinceDate = params.sinceEpochSeconds.map { Date(timeIntervalSince1970: $0) }
    let untilDate = params.untilEpochSeconds.map { Date(timeIntervalSince1970: $0) }
    let normalizedSourceKey = params.sourceBundleID?.lowercased()

    for attempt in 0..<2 {
      var repoOffset = 0
      var total = 0
      var slice: [ClipboardEntry] = []
      slice.reserveCapacity(params.limit)
      var expectedRevision: UInt64?
      var restarted = false

      while repoOffset < Self.maxScanEntries {
        try Task.checkCancellation()
        let page = try await repository.page(
          offset: repoOffset, limit: Self.batchSize, query: params.query,
          pinnedOnly: false, kind: nil, category: params.category,
          sourceKey: normalizedSourceKey, since: sinceDate)
        if let expectedRevision, page.revision != expectedRevision, attempt == 0 {
          restarted = true
          break
        }
        expectedRevision = page.revision

        for entry in page.entries {
          if let untilDate, entry.copiedAt > untilDate {
            continue
          }
          guard Self.isEligible(entry, policy: policy) else {
            continue
          }
          if total >= params.offset && slice.count < params.limit {
            slice.append(entry)
          }
          total += 1
        }

        repoOffset += page.entries.count
        if page.entries.isEmpty || repoOffset >= page.total {
          break
        }
      }

      if !restarted {
        return SearchOutcome(
          items: slice, total: total, offset: params.offset, limit: params.limit)
      }
    }

    return SearchOutcome(items: [], total: 0, offset: params.offset, limit: params.limit)
  }

  private func fetchEntry(byID targetID: UUID) async throws -> ClipboardEntry? {
    var repoOffset = 0
    while repoOffset < Self.maxScanEntries {
      try Task.checkCancellation()
      let page = try await repository.page(
        offset: repoOffset, limit: Self.batchSize, query: "", pinnedOnly: false,
        kind: nil, category: nil, sourceKey: nil, since: nil)
      if let match = page.entries.first(where: { $0.id == targetID }) {
        return match
      }
      repoOffset += page.entries.count
      if page.entries.isEmpty || repoOffset >= page.total {
        return nil
      }
    }
    return nil
  }

  private func aggregateRecentApps(
    limit: Int,
    policy: ClipboardMCPAccessPolicy
  ) async throws -> [RecentAppSummary] {
    var counts: [String: (count: Int, latestCopiedAt: Date)] = [:]
    var repoOffset = 0
    while repoOffset < Self.maxScanEntries {
      try Task.checkCancellation()
      let page = try await repository.page(
        offset: repoOffset, limit: Self.batchSize, query: "", pinnedOnly: false,
        kind: nil, category: nil, sourceKey: nil, since: nil)
      for entry in page.entries {
        guard let rawBundleID = entry.sourceBundleID else { continue }
        let bundleID = rawBundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !bundleID.isEmpty else { continue }
        guard Self.isEligible(entry, policy: policy) else { continue }

        if let existing = counts[bundleID] {
          let latest = max(existing.latestCopiedAt, entry.copiedAt)
          counts[bundleID] = (existing.count + 1, latest)
        } else {
          counts[bundleID] = (1, entry.copiedAt)
        }
      }
      repoOffset += page.entries.count
      if page.entries.isEmpty || repoOffset >= page.total {
        break
      }
    }

    return counts.map {
      RecentAppSummary(
        bundleID: $0.key, count: $0.value.count, latestCopiedAt: $0.value.latestCopiedAt)
    }
    .sorted { left, right in
      if left.count != right.count { return left.count > right.count }
      if left.latestCopiedAt != right.latestCopiedAt {
        return left.latestCopiedAt > right.latestCopiedAt
      }
      return left.bundleID < right.bundleID
    }
    .prefix(limit)
    .map { $0 }
  }

  // MARK: - Request Parsing (Sendable boundary)

  private enum JSONRPCID: Sendable {
    case string(String)
    case number(Double, isInteger: Bool, intValue: Int64)
    case null

    var jsonValue: Any {
      switch self {
      case .string(let value): value
      case .number(let doubleValue, let isInteger, let intValue):
        isInteger ? NSNumber(value: intValue) : NSNumber(value: doubleValue)
      case .null: NSNull()
      }
    }
  }

  private struct SearchParams: Sendable {
    let query: String
    let category: ClipboardContentCategory?
    let sourceBundleID: String?
    let sinceEpochSeconds: Double?
    let untilEpochSeconds: Double?
    let limit: Int
    let offset: Int
  }

  private struct SearchOutcome: Sendable {
    let items: [ClipboardEntry]
    let total: Int
    let offset: Int
    let limit: Int
  }

  private struct RecentAppSummary: Sendable {
    let bundleID: String
    let count: Int
    let latestCopiedAt: Date
  }

  private enum ToolCall: Sendable {
    case getCurrent
    case search(SearchParams)
    case getItem(UUID?)
    case listRecentApps(limit: Int)
  }

  private struct ParsedRequest: Sendable {
    let id: JSONRPCID?
    let method: String
    let requestedProtocolVersion: String?
    let toolCall: ToolCall?
  }

  private enum ParseRequestOutcome: Sendable {
    case request(ParsedRequest)
    case error(Data?)
  }

  private enum ParseToolCallOutcome: Sendable {
    case call(ToolCall)
    case invalid(String)
  }

  private static func parseRequest(_ data: Data) -> ParseRequestOutcome {
    let object: Any
    do {
      object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    } catch {
      return .error(encodeError(id: .null, code: -32700, message: "Parse error"))
    }
    guard let dictionary = object as? [String: Any] else {
      return .error(encodeError(id: .null, code: -32600, message: "Invalid Request"))
    }

    let id = parseID(from: dictionary)
    guard let version = dictionary["jsonrpc"] as? String, version == "2.0",
      let method = dictionary["method"] as? String, !method.isEmpty
    else {
      return .error(encodeError(id: id ?? .null, code: -32600, message: "Invalid Request"))
    }

    var params: [String: Any] = [:]
    if let rawParams = dictionary["params"], !(rawParams is NSNull) {
      guard let dict = rawParams as? [String: Any] else {
        return .error(encodeError(id: id ?? .null, code: -32602, message: "Invalid params"))
      }
      params = dict
    }

    let requestedProtocolVersion =
      method == "initialize" ? (params["protocolVersion"] as? String) : nil

    var toolCall: ToolCall?
    if method == "tools/call" {
      switch parseToolCall(params) {
      case .call(let call):
        toolCall = call
      case .invalid(let message):
        guard let id else { return .error(nil) }
        return .error(encodeError(id: id, code: -32602, message: message))
      }
    }

    return .request(
      ParsedRequest(
        id: id,
        method: method,
        requestedProtocolVersion: requestedProtocolVersion,
        toolCall: toolCall))
  }

  private static func parseToolCall(_ params: [String: Any]) -> ParseToolCallOutcome {
    guard let name = params["name"] as? String, !name.isEmpty else {
      return .invalid("Invalid params")
    }
    var arguments: [String: Any] = [:]
    if let rawArgs = params["arguments"], !(rawArgs is NSNull) {
      guard let dict = rawArgs as? [String: Any] else {
        return .invalid("Invalid params")
      }
      arguments = dict
    }

    switch name {
    case "clipboard_get_current":
      return .call(.getCurrent)

    case "clipboard_search":
      let query: String
      if let rawQuery = arguments["query"], !(rawQuery is NSNull) {
        guard let stringValue = rawQuery as? String else { return .invalid("Invalid params") }
        query = stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
      } else {
        query = ""
      }

      let category: ClipboardContentCategory?
      if let rawCategory = arguments["category"], !(rawCategory is NSNull) {
        guard let stringValue = rawCategory as? String,
          let parsed = ClipboardContentCategory(rawValue: stringValue.lowercased())
        else { return .invalid("Invalid category") }
        category = parsed
      } else {
        category = nil
      }

      let sourceBundleID: String?
      if let rawSource = arguments["source_bundle_id"], !(rawSource is NSNull) {
        guard let stringValue = rawSource as? String else { return .invalid("Invalid params") }
        let trimmed = stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        sourceBundleID = trimmed.isEmpty ? nil : trimmed
      } else {
        sourceBundleID = nil
      }

      let sinceEpoch: Double?
      if let rawSince = arguments["since_epoch_seconds"], !(rawSince is NSNull) {
        guard let value = parseFiniteNumber(rawSince) else { return .invalid("Invalid params") }
        sinceEpoch = value
      } else {
        sinceEpoch = nil
      }

      let untilEpoch: Double?
      if let rawUntil = arguments["until_epoch_seconds"], !(rawUntil is NSNull) {
        guard let value = parseFiniteNumber(rawUntil) else { return .invalid("Invalid params") }
        untilEpoch = value
      } else {
        untilEpoch = nil
      }

      let limit: Int
      if let rawLimit = arguments["limit"], !(rawLimit is NSNull) {
        guard let value = parseStrictInt(rawLimit) else { return .invalid("Invalid params") }
        limit = min(max(value, 1), Self.maxSearchLimit)
      } else {
        limit = Self.defaultSearchLimit
      }

      let offset: Int
      if let rawOffset = arguments["offset"], !(rawOffset is NSNull) {
        guard let value = parseStrictInt(rawOffset) else { return .invalid("Invalid params") }
        offset = max(value, 0)
      } else {
        offset = 0
      }

      return .call(
        .search(
          SearchParams(
            query: query, category: category, sourceBundleID: sourceBundleID,
            sinceEpochSeconds: sinceEpoch, untilEpochSeconds: untilEpoch,
            limit: limit, offset: offset)))

    case "clipboard_get_item":
      guard let rawID = arguments["id"] as? String else {
        return .invalid("Invalid params")
      }
      if rawID.count == 36, let parsed = UUID(uuidString: rawID) {
        return .call(.getItem(parsed))
      }
      return .call(.getItem(nil))

    case "clipboard_list_recent_apps":
      let limit: Int
      if let rawLimit = arguments["limit"], !(rawLimit is NSNull) {
        guard let value = parseStrictInt(rawLimit) else { return .invalid("Invalid params") }
        limit = min(max(value, 1), Self.maxRecentAppsLimit)
      } else {
        limit = Self.defaultSearchLimit
      }
      return .call(.listRecentApps(limit: limit))

    default:
      return .invalid("Unknown tool")
    }
  }

  private static func parseID(from dictionary: [String: Any]) -> JSONRPCID? {
    guard dictionary.keys.contains("id"), let rawID = dictionary["id"] else {
      return nil
    }
    if rawID is NSNull {
      return .null
    }
    if let string = rawID as? String {
      return .string(string)
    }
    if let number = rawID as? NSNumber, !isBoolean(number) {
      let doubleValue = number.doubleValue
      guard doubleValue.isFinite else { return .null }
      let intValue = number.int64Value
      let isInteger = Double(intValue) == doubleValue && !isFloatingType(number)
      return .number(doubleValue, isInteger: isInteger, intValue: intValue)
    }
    return .null
  }

  private static func parseFiniteNumber(_ raw: Any) -> Double? {
    guard let number = raw as? NSNumber, !isBoolean(number) else { return nil }
    let value = number.doubleValue
    return value.isFinite ? value : nil
  }

  private static func parseStrictInt(_ raw: Any) -> Int? {
    guard let number = raw as? NSNumber, !isBoolean(number), !isFloatingType(number) else {
      return nil
    }
    let value = number.int64Value
    guard value >= Int64(Int.min) && value <= Int64(Int.max) else { return nil }
    return Int(value)
  }

  private static func isBoolean(_ number: NSNumber) -> Bool {
    CFGetTypeID(number) == CFBooleanGetTypeID()
  }

  private static func isFloatingType(_ number: NSNumber) -> Bool {
    let type = String(cString: number.objCType)
    return type == "f" || type == "d"
  }

  private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
    byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
  }

  private static func negotiateProtocolVersion(requested: String?) -> String {
    guard let requested, supportedProtocolVersions.contains(requested) else {
      return protocolVersion
    }
    return requested
  }

  // MARK: - Tool definitions (strictly read-only v1 surface)

  private static func toolDefinitions() -> [[String: Any]] {
    let readOnlyAnnotations: [String: Any] = [
      "readOnlyHint": true,
      "destructiveHint": false,
      "idempotentHint": true,
      "openWorldHint": false,
    ]
    return [
      [
        "name": "clipboard_get_current",
        "description":
          "Return the newest eligible clipboard history entry (text or OCR metadata; never polls live pasteboard or returns image bytes).",
        "inputSchema": [
          "type": "object",
          "properties": [String: Any](),
          "additionalProperties": false,
        ],
        "annotations": readOnlyAnnotations,
      ],
      [
        "name": "clipboard_search",
        "description":
          "Search eligible clipboard history entries with optional filters and pagination. Blocked apps and sensitive items are excluded before counting.",
        "inputSchema": [
          "type": "object",
          "properties": [
            "query": ["type": "string", "description": "Case-insensitive text search query."],
            "category": [
              "type": "string",
              "enum": ClipboardContentCategory.allCases.map(\.rawValue),
              "description": "Filter by content category.",
            ],
            "source_bundle_id": [
              "type": "string",
              "description": "Filter by source application bundle identifier.",
            ],
            "since_epoch_seconds": [
              "type": "number",
              "description": "Inclusive lower bound timestamp in Unix epoch seconds.",
            ],
            "until_epoch_seconds": [
              "type": "number",
              "description": "Inclusive upper bound timestamp in Unix epoch seconds.",
            ],
            "limit": [
              "type": "integer",
              "minimum": 1,
              "maximum": maxSearchLimit,
              "default": defaultSearchLimit,
            ],
            "offset": [
              "type": "integer",
              "minimum": 0,
              "default": 0,
            ],
          ],
          "additionalProperties": false,
        ],
        "annotations": readOnlyAnnotations,
      ],
      [
        "name": "clipboard_get_item",
        "description":
          "Return full metadata and text/OCR content for one eligible clipboard entry by UUID. Never returns image base64 payloads.",
        "inputSchema": [
          "type": "object",
          "properties": [
            "id": [
              "type": "string",
              "format": "uuid",
              "description": "UUID of the clipboard entry.",
            ]
          ],
          "required": ["id"],
          "additionalProperties": false,
        ],
        "annotations": readOnlyAnnotations,
      ],
      [
        "name": "clipboard_list_recent_apps",
        "description":
          "List source applications appearing in eligible clipboard history entries, ordered by count descending then recency descending.",
        "inputSchema": [
          "type": "object",
          "properties": [
            "limit": [
              "type": "integer",
              "minimum": 1,
              "maximum": maxRecentAppsLimit,
              "default": defaultSearchLimit,
            ]
          ],
          "additionalProperties": false,
        ],
        "annotations": readOnlyAnnotations,
      ],
    ]
  }

  // MARK: - Payload formatting

  private static func currentItemPayload(_ entry: ClipboardEntry?) -> [String: Any] {
    guard let entry else {
      return ["empty": true]
    }
    return [
      "empty": false,
      "item": fullItemPayload(entry),
    ]
  }

  private static func searchPayload(_ outcome: SearchOutcome) -> [String: Any] {
    [
      "items": outcome.items.map(summaryItemPayload),
      "total": outcome.total,
      "offset": outcome.offset,
      "limit": outcome.limit,
      "has_more": (outcome.offset + outcome.items.count) < outcome.total,
    ]
  }

  private static func recentAppsPayload(_ apps: [RecentAppSummary]) -> [String: Any] {
    [
      "apps": apps.map { app in
        [
          "bundle_id": app.bundleID,
          "count": app.count,
          "latest_copied_at": app.latestCopiedAt.timeIntervalSince1970,
          "latest_copied_at_iso": iso8601String(app.latestCopiedAt),
        ] as [String: Any]
      }
    ]
  }

  private static func summaryItemPayload(_ entry: ClipboardEntry) -> [String: Any] {
    var payload: [String: Any] = [
      "id": entry.id.uuidString,
      "kind": entry.kind.rawValue,
      "category": entry.category.rawValue,
      "copied_at": entry.copiedAt.timeIntervalSince1970,
      "copied_at_iso": iso8601String(entry.copiedAt),
      "source_bundle_id": entry.sourceBundleID ?? NSNull(),
      "is_pinned": entry.isPinned,
      "is_favorite": entry.annotation.isFavorite,
      "group": entry.annotation.group,
      "tags": entry.annotation.tags,
      "content_bytes": entry.contentBytes,
      "preview": truncate(entry.displayTitle, maxCharacters: previewCharacterLimit),
    ]
    if entry.kind == .image {
      payload["image_width"] = entry.imageWidth
      payload["image_height"] = entry.imageHeight
      if !entry.annotation.ocrText.isEmpty {
        payload["ocr_preview"] = truncate(
          entry.annotation.ocrText, maxCharacters: previewCharacterLimit)
      }
    }
    return payload
  }

  private static func fullItemPayload(_ entry: ClipboardEntry) -> [String: Any] {
    var payload = summaryItemPayload(entry)
    payload["note"] = entry.annotation.note
    switch entry.kind {
    case .text:
      payload["content"] = entry.text
    case .image:
      payload["content"] = entry.annotation.ocrText
    }
    return payload
  }

  private static func truncate(_ text: String, maxCharacters: Int) -> String {
    guard text.count > maxCharacters else { return text }
    guard maxCharacters > 1 else { return String(text.prefix(maxCharacters)) }
    return String(text.prefix(maxCharacters - 1)) + "…"
  }

  private static func iso8601String(_ date: Date) -> String {
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return formatter.string(from: date)
  }

  // MARK: - JSON-RPC encoding

  private static func encodeResult(id: JSONRPCID, result: [String: Any]) -> Data? {
    encodeJSONObject([
      "jsonrpc": "2.0",
      "id": id.jsonValue,
      "result": result,
    ])
  }

  private static func encodeToolJSONResult(id: JSONRPCID, payload: [String: Any]) -> Data? {
    guard let jsonTextData = encodeJSONObject(payload),
      let jsonText = String(data: jsonTextData, encoding: .utf8)
    else {
      return encodeError(id: id, code: -32603, message: "Internal error")
    }
    return encodeResult(
      id: id,
      result: [
        "content": [
          [
            "type": "text",
            "text": jsonText,
          ]
        ],
        "isError": false,
      ])
  }

  private static func encodeToolError(id: JSONRPCID, message: String) -> Data? {
    encodeResult(
      id: id,
      result: [
        "content": [
          [
            "type": "text",
            "text": message,
          ]
        ],
        "isError": true,
      ])
  }

  private static func encodeError(id: JSONRPCID, code: Int, message: String) -> Data? {
    encodeJSONObject([
      "jsonrpc": "2.0",
      "id": id.jsonValue,
      "error": [
        "code": code,
        "message": message,
      ],
    ])
  }

  private static func encodeJSONObject(_ object: [String: Any]) -> Data? {
    try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
  }
}
