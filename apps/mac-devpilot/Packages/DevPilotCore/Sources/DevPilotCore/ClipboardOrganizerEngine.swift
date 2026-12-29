import Foundation

/// Lightweight inference abstraction so `ClipboardOrganizerEngine` has zero compile dependency on
/// `LocalLLMRuntime` while remaining directly wireable to `OpenAICompatibleGateway` or local runtimes.
public protocol ClipboardOrganizingInference: Sendable {
  func completeJSON(systemPrompt: String, userPrompt: String) async throws -> String
}

public enum ClipboardFormatTag: String, CaseIterable, Codable, Equatable, Sendable {
  case json
  case url
  case shellCommand
  case stackTrace
  case code
  case plainText
  case image
}

public enum ClipboardRetentionRecommendation: String, Codable, Equatable, Sendable {
  case sensitiveTransient
  case keepForever
  case temporaryCleanup
}

public struct ClipboardOrganizerCandidate: Equatable, Sendable {
  public let entry: ClipboardEntry
  public let isSecretTransient: Bool

  public init(entry: ClipboardEntry, isSecretTransient: Bool = false) {
    self.entry = entry
    self.isSecretTransient = isSecretTransient
  }
}

public struct ClipboardOrganizerConfiguration: Equatable, Sendable {
  public var maxEntriesPerBatch: Int
  public var maxPromptBytesPerBatch: Int
  public var maxSnippetBytesPerEntry: Int
  public var maxTagsPerEntry: Int

  public init(
    maxEntriesPerBatch: Int = 15,
    maxPromptBytesPerBatch: Int = 12_000,
    maxSnippetBytesPerEntry: Int = 1_500,
    maxTagsPerEntry: Int = 5
  ) {
    self.maxEntriesPerBatch = max(1, maxEntriesPerBatch)
    self.maxPromptBytesPerBatch = max(512, maxPromptBytesPerBatch)
    self.maxSnippetBytesPerEntry = max(64, maxSnippetBytesPerEntry)
    self.maxTagsPerEntry = min(16, max(1, maxTagsPerEntry))
  }
}

public struct ClipboardOrganizeItem: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let formatTag: ClipboardFormatTag
  public let recommendation: ClipboardRetentionRecommendation
  public let reason: String
  public let proposedAnnotation: ClipboardAnnotation
  public let matchedSecretRule: ClipboardSecretScanner.Rule?
  public let usedInference: Bool

  public init(
    id: UUID,
    formatTag: ClipboardFormatTag,
    recommendation: ClipboardRetentionRecommendation,
    reason: String,
    proposedAnnotation: ClipboardAnnotation,
    matchedSecretRule: ClipboardSecretScanner.Rule? = nil,
    usedInference: Bool = false
  ) {
    self.id = id
    self.formatTag = formatTag
    self.recommendation = recommendation
    self.reason = reason
    self.proposedAnnotation = proposedAnnotation
    self.matchedSecretRule = matchedSecretRule
    self.usedInference = usedInference
  }
}

public struct ClipboardOrganizePlan: Equatable, Sendable {
  public let items: [ClipboardOrganizeItem]
  public let batchCount: Int

  public init(items: [ClipboardOrganizeItem], batchCount: Int) {
    self.items = items
    self.batchCount = batchCount
  }

  public var sensitiveItems: [ClipboardOrganizeItem] {
    items.filter { $0.recommendation == .sensitiveTransient }
  }

  public var keepForeverItems: [ClipboardOrganizeItem] {
    items.filter { $0.recommendation == .keepForever }
  }

  public var temporaryCleanupItems: [ClipboardOrganizeItem] {
    items.filter { $0.recommendation == .temporaryCleanup }
  }
}

public enum ClipboardOrganizerError: Error, Equatable, Sendable {
  case invalidModelResponse
}

public struct ClipboardOrganizerEngine: Sendable {
  private let inference: any ClipboardOrganizingInference
  private let configuration: ClipboardOrganizerConfiguration

  public init(
    inference: any ClipboardOrganizingInference,
    configuration: ClipboardOrganizerConfiguration = .init()
  ) {
    self.inference = inference
    self.configuration = configuration
  }

  public func organize(
    _ entries: [ClipboardEntry],
    secretTransientIDs: Set<UUID> = []
  ) async throws -> ClipboardOrganizePlan {
    let candidates = entries.map {
      ClipboardOrganizerCandidate(
        entry: $0,
        isSecretTransient: secretTransientIDs.contains($0.id)
      )
    }
    return try await organize(candidates)
  }

  public func organize(_ candidates: [ClipboardOrganizerCandidate]) async throws -> ClipboardOrganizePlan {
    guard !candidates.isEmpty else {
      return ClipboardOrganizePlan(items: [], batchCount: 0)
    }

    var itemsByID: [UUID: ClipboardOrganizeItem] = [:]
    itemsByID.reserveCapacity(candidates.count)

    var nonSensitiveCandidates: [(candidate: ClipboardOrganizerCandidate, formatTag: ClipboardFormatTag)] = []
    nonSensitiveCandidates.reserveCapacity(candidates.count)

    // L0 triage FIRST: secret scan + transient flag + deterministic format tagging.
    for candidate in candidates {
      let entry = candidate.entry
      let formatTag = Self.detectFormatTag(for: entry)

      if let secretRule = Self.firstSecretMatch(in: entry) {
        itemsByID[entry.id] = ClipboardOrganizeItem(
          id: entry.id,
          formatTag: formatTag,
          recommendation: .sensitiveTransient,
          reason: "Detected sensitive credential (\(secretRule.identifier)); recommended for shred/delete.",
          proposedAnnotation: entry.annotation,
          matchedSecretRule: secretRule,
          usedInference: false
        )
        continue
      }

      if candidate.isSecretTransient {
        itemsByID[entry.id] = ClipboardOrganizeItem(
          id: entry.id,
          formatTag: formatTag,
          recommendation: .sensitiveTransient,
          reason: "Marked as secret transient; recommended for shred/delete.",
          proposedAnnotation: entry.annotation,
          matchedSecretRule: nil,
          usedInference: false
        )
        continue
      }

      nonSensitiveCandidates.append((candidate, formatTag))
    }

    // L1 batched inference on non-sensitive entries only.
    let batches = buildBatches(from: nonSensitiveCandidates)
    for batch in batches {
      let userPrompt = try encodeBatchPrompt(batch)
      let rawResponse = try await inference.completeJSON(
        systemPrompt: Self.systemPrompt,
        userPrompt: userPrompt
      )
      let proposalsByID = try Self.decodeProposals(from: rawResponse)

      for item in batch {
        let entry = item.entry
        if let proposal = proposalsByID[entry.id] {
          let sanitized = sanitizeProposal(
            proposal,
            for: entry,
            formatTag: item.formatTag
          )
          itemsByID[entry.id] = sanitized
        } else {
          itemsByID[entry.id] = Self.fallbackItem(for: entry, formatTag: item.formatTag)
        }
      }
    }

    let orderedItems = candidates.compactMap { itemsByID[$0.entry.id] }
    return ClipboardOrganizePlan(items: orderedItems, batchCount: batches.count)
  }

  // MARK: - L0 Secret Triage

  private static func firstSecretMatch(in entry: ClipboardEntry) -> ClipboardSecretScanner.Rule? {
    let scanner = ClipboardSecretScanner.shared
    let surfaces = [
      entry.text,
      entry.annotation.ocrText,
      entry.annotation.note,
      entry.annotation.group,
    ] + entry.annotation.tags

    for surface in surfaces where !surface.isEmpty {
      if let match = scanner.firstMatch(in: surface) {
        return match.rule
      }
    }
    return nil
  }

  // MARK: - L0 Deterministic Format Tagging

  public static func detectFormatTag(for entry: ClipboardEntry) -> ClipboardFormatTag {
    if entry.kind == .image {
      return .image
    }
    return detectFormatTag(forText: entry.text, fallbackCategory: entry.category)
  }

  static func detectFormatTag(
    forText text: String,
    fallbackCategory: ClipboardContentCategory? = nil
  ) -> ClipboardFormatTag {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return .plainText }

    if isJSON(trimmed) {
      return .json
    }
    if isURL(trimmed) {
      return .url
    }
    if isStackTrace(trimmed) {
      return .stackTrace
    }
    if isShellCommand(trimmed) {
      return .shellCommand
    }
    if isCode(trimmed, fallbackCategory: fallbackCategory) {
      return .code
    }
    return .plainText
  }

  private static func isJSON(_ trimmed: String) -> Bool {
    guard (trimmed.hasPrefix("{") && trimmed.hasSuffix("}"))
      || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
    else { return false }
    return (try? JSONSerialization.jsonObject(with: Data(trimmed.utf8))) != nil
  }

  private static func isURL(_ trimmed: String) -> Bool {
    let lower = trimmed.prefix(8).lowercased()
    guard lower.hasPrefix("https://") || lower.hasPrefix("http://"),
      trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
      let url = URL(string: trimmed, encodingInvalidCharacters: false),
      let host = url.host, !host.isEmpty
    else { return false }
    return true
  }

  private static func isStackTrace(_ trimmed: String) -> Bool {
    if trimmed.contains("Traceback (most recent call last):")
      || trimmed.contains("Exception in thread ")
      || trimmed.contains("Fatal error:")
      || (trimmed.contains("Thread ") && trimmed.contains(" Crashed:"))
      || (trimmed.contains("goroutine ") && trimmed.contains("[running]:"))
    {
      return true
    }

    let lines = trimmed.split(whereSeparator: \.isNewline)
    guard lines.count >= 2 else { return false }

    var frameLines = 0
    for rawLine in lines {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.hasPrefix("at ") && line.contains("(") && line.contains(":") {
        frameLines += 1
      } else if line.hasPrefix("File \"") && line.contains("\", line ") {
        frameLines += 1
      } else if isAppleCrashFrame(line) {
        frameLines += 1
      }
      if frameLines >= 2 {
        return true
      }
    }
    return false
  }

  private static func isAppleCrashFrame(_ line: String) -> Bool {
    guard let first = line.first, first.isNumber else { return false }
    return line.contains(" 0x") && line.contains(" + ")
  }

  private static func isShellCommand(_ trimmed: String) -> Bool {
    if trimmed.hasPrefix("#!/") {
      return true
    }
    let lines = trimmed.split(whereSeparator: \.isNewline)
    guard let firstRaw = lines.first else { return false }
    var first = firstRaw.trimmingCharacters(in: .whitespaces)
    if first.hasPrefix("$ ") {
      first = String(first.dropFirst(2)).trimmingCharacters(in: .whitespaces)
      if !first.isEmpty {
        return true
      }
    }

    let commandPrefixes = [
      "git ", "swift ", "pnpm ", "npm ", "yarn ", "bun ", "docker ", "docker-compose ",
      "kubectl ", "helm ", "terraform ", "curl ", "wget ", "ssh ", "scp ", "rsync ",
      "sudo ", "brew ", "pip ", "pip3 ", "python ", "python3 ", "node ", "deno ",
      "cargo ", "go ", "make ", "cmake ", "xcodebuild ", "ls ", "cd ", "mkdir ",
      "rm ", "cp ", "mv ", "chmod ", "chown ", "export ", "env ", "grep ", "rg ",
      "find ", "sed ", "awk ", "jq ", "cat ", "echo ", "kill ", "lsof ", "ps ",
    ]
    if commandPrefixes.contains(where: { first.hasPrefix($0) }) {
      return true
    }
    if lines.count <= 4,
      trimmed.contains(" && ") || trimmed.contains(" || ") || trimmed.contains(" | ")
    {
      return !trimmed.contains("{") && !trimmed.contains("func ") && !trimmed.contains("function ")
    }
    return false
  }

  private static func isCode(
    _ trimmed: String,
    fallbackCategory: ClipboardContentCategory?
  ) -> Bool {
    if trimmed.hasPrefix("```") || fallbackCategory == .code {
      return true
    }
    let opening = trimmed.prefix(128)
    let prefixes = [
      "func ", "class ", "struct ", "enum ", "protocol ", "extension ",
      "def ", "function ", "const ", "let ", "var ", "import ",
      "public func ", "private func ", "internal func ", "export ",
    ]
    if prefixes.contains(where: { opening.hasPrefix($0) }),
      opening.contains(where: { "{(=;".contains($0) }) || trimmed.contains("\n")
    {
      return true
    }
    if opening.lowercased().hasPrefix("select "), trimmed.localizedCaseInsensitiveContains(" from ") {
      return true
    }
    return false
  }

  // MARK: - Batching & Prompt Encoding

  private struct PromptItem: Encodable {
    let id: String
    let kind: String
    let formatTag: String
    let isPinned: Bool
    let sourceBundleID: String?
    let snippet: String
  }

  private struct PromptEnvelope: Encodable {
    let items: [PromptItem]
  }

  private struct PreparedBatchItem {
    let entry: ClipboardEntry
    let formatTag: ClipboardFormatTag
    let promptItem: PromptItem
    let estimatedBytes: Int
  }

  private func buildBatches(
    from candidates: [(candidate: ClipboardOrganizerCandidate, formatTag: ClipboardFormatTag)]
  ) -> [[PreparedBatchItem]] {
    guard !candidates.isEmpty else { return [] }

    let encoder = JSONEncoder()
    var batches: [[PreparedBatchItem]] = []
    var currentBatch: [PreparedBatchItem] = []
    var currentBytes = 16 // {"items":[]}

    for (candidate, formatTag) in candidates {
      let entry = candidate.entry
      let rawSnippet: String
      if entry.kind == .image {
        rawSnippet = entry.annotation.ocrText.isEmpty ? entry.displayTitle : entry.annotation.ocrText
      } else {
        rawSnippet = entry.text
      }
      let boundedSnippet = Self.truncateUTF8(rawSnippet, maxBytes: configuration.maxSnippetBytesPerEntry)
      let promptItem = PromptItem(
        id: entry.id.uuidString,
        kind: entry.kind.rawValue,
        formatTag: formatTag.rawValue,
        isPinned: entry.isPinned,
        sourceBundleID: entry.sourceBundleID,
        snippet: boundedSnippet
      )
      let itemBytes = ((try? encoder.encode(promptItem).count) ?? boundedSnippet.utf8.count + 128) + 1
      let prepared = PreparedBatchItem(
        entry: entry,
        formatTag: formatTag,
        promptItem: promptItem,
        estimatedBytes: itemBytes
      )

      let exceedsCount = currentBatch.count >= configuration.maxEntriesPerBatch
      let exceedsBytes = !currentBatch.isEmpty && (currentBytes + itemBytes > configuration.maxPromptBytesPerBatch)
      if exceedsCount || exceedsBytes {
        batches.append(currentBatch)
        currentBatch = [prepared]
        currentBytes = 16 + itemBytes
      } else {
        currentBatch.append(prepared)
        currentBytes += itemBytes
      }
    }

    if !currentBatch.isEmpty {
      batches.append(currentBatch)
    }
    return batches
  }

  private func encodeBatchPrompt(_ batch: [PreparedBatchItem]) throws -> String {
    let envelope = PromptEnvelope(items: batch.map(\.promptItem))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(envelope)
    return String(decoding: data, as: UTF8.self)
  }

  private static func truncateUTF8(_ text: String, maxBytes: Int) -> String {
    guard text.utf8.count > maxBytes else { return text }
    var bytes = 0
    var endIndex = text.startIndex
    for index in text.indices {
      let charBytes = text[index].utf8.count
      if bytes + charBytes > maxBytes {
        break
      }
      bytes += charBytes
      endIndex = text.index(after: index)
    }
    return String(text[..<endIndex])
  }

  // MARK: - Response Parsing & Sanitization

  private struct ModelResponseEnvelope: Decodable {
    let items: [ModelItemProposal]
  }

  private struct ModelItemProposal: Decodable {
    let id: String
    let group: String?
    let tags: [String]?
    let note: String?
    let recommendation: String?
    let reason: String?
  }

  private static let systemPrompt = """
    You are a local clipboard history organizer. For each entry in `items`, return a JSON object:
    {"items":[{"id":"<uuid>","group":"<short group>","tags":["<tag>"],"note":"<one-line note>","recommendation":"keepForever|temporaryCleanup","reason":"<short reason>"}]}
    Constraints:
    - Keep `group` concise (<= 64 chars), `tags` <= 5 items (each <= 32 chars), and `note` as a single concise line.
    - Recommend `keepForever` for reusable snippets, references, configs, or pinned items; `temporaryCleanup` for one-off or ephemeral text.
    - Output strict JSON only, without prose.
    """

  private static func decodeProposals(from raw: String) throws -> [UUID: ModelItemProposal] {
    let cleaned = stripMarkdownCodeFences(raw)
    guard let data = cleaned.data(using: .utf8) else {
      throw ClipboardOrganizerError.invalidModelResponse
    }
    let decoder = JSONDecoder()
    let proposals: [ModelItemProposal]
    if let envelope = try? decoder.decode(ModelResponseEnvelope.self, from: data) {
      proposals = envelope.items
    } else if let array = try? decoder.decode([ModelItemProposal].self, from: data) {
      proposals = array
    } else {
      throw ClipboardOrganizerError.invalidModelResponse
    }

    var map: [UUID: ModelItemProposal] = [:]
    for proposal in proposals {
      if let uuid = UUID(uuidString: proposal.id) {
        map[uuid] = proposal
      }
    }
    return map
  }

  private static func stripMarkdownCodeFences(_ raw: String) -> String {
    var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.hasPrefix("```") {
      if let firstNewline = trimmed.firstIndex(of: "\n") {
        trimmed = String(trimmed[trimmed.index(after: firstNewline)...])
      }
      if trimmed.hasSuffix("```") {
        trimmed = String(trimmed.dropLast(3))
      }
      trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return trimmed
  }

  private func sanitizeProposal(
    _ proposal: ModelItemProposal,
    for entry: ClipboardEntry,
    formatTag: ClipboardFormatTag
  ) -> ClipboardOrganizeItem {
    let group = Self.sanitizeSingleLine(proposal.group ?? "", maxChars: 64)
    let tags = Self.sanitizeTags(
      proposal.tags ?? [],
      maxCount: configuration.maxTagsPerEntry,
      maxChars: 32
    )
    let note = Self.sanitizeSingleLine(proposal.note ?? "", maxChars: 240)
    let ocrText = entry.kind == .image ? entry.annotation.ocrText : ""

    let candidateAnnotation = ClipboardAnnotation(
      isFavorite: entry.annotation.isFavorite,
      group: group,
      tags: tags,
      note: note,
      ocrText: ocrText
    )

    let validatedAnnotation: ClipboardAnnotation
    if let validated = try? candidateAnnotation.validated(for: entry.kind) {
      validatedAnnotation = validated
    } else if let existingValidated = try? entry.annotation.validated(for: entry.kind) {
      validatedAnnotation = existingValidated
    } else {
      validatedAnnotation = ClipboardAnnotation(
        isFavorite: entry.annotation.isFavorite,
        ocrText: ocrText
      )
    }

    let recommendation = Self.parseRecommendation(
      proposal.recommendation,
      isPinned: entry.isPinned
    )
    let rawReason = Self.sanitizeSingleLine(proposal.reason ?? "", maxChars: 160)
    let reason: String
    if !rawReason.isEmpty, ClipboardSecretScanner.shared.firstMatch(in: rawReason) == nil {
      reason = rawReason
    } else {
      reason = Self.defaultReason(for: recommendation, formatTag: formatTag)
    }

    return ClipboardOrganizeItem(
      id: entry.id,
      formatTag: formatTag,
      recommendation: recommendation,
      reason: reason,
      proposedAnnotation: validatedAnnotation,
      matchedSecretRule: nil,
      usedInference: true
    )
  }

  private static func sanitizeSingleLine(_ text: String, maxChars: Int) -> String {
    let collapsed = text
      .components(separatedBy: .newlines)
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .joined(separator: " ")
      .trimmingCharacters(in: .whitespacesAndNewlines)
    if collapsed.count <= maxChars {
      return collapsed
    }
    return String(collapsed.prefix(maxChars)).trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private static func sanitizeTags(_ rawTags: [String], maxCount: Int, maxChars: Int) -> [String] {
    var seen: Set<String> = []
    var result: [String] = []
    for raw in rawTags {
      let cleaned = sanitizeSingleLine(raw, maxChars: maxChars)
      guard !cleaned.isEmpty else { continue }
      let key = cleaned.lowercased()
      if seen.insert(key).inserted {
        result.append(cleaned)
        if result.count >= maxCount {
          break
        }
      }
    }
    return result
  }

  private static func parseRecommendation(
    _ raw: String?,
    isPinned: Bool
  ) -> ClipboardRetentionRecommendation {
    switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "keepforever", "keep_forever", "keep":
      return .keepForever
    case "temporarycleanup", "temporary_cleanup", "cleanup", "temporary":
      return .temporaryCleanup
    default:
      return isPinned ? .keepForever : .temporaryCleanup
    }
  }

  private static func fallbackItem(
    for entry: ClipboardEntry,
    formatTag: ClipboardFormatTag
  ) -> ClipboardOrganizeItem {
    let recommendation: ClipboardRetentionRecommendation =
      (entry.isPinned || entry.annotation.isFavorite) ? .keepForever : .temporaryCleanup
    let annotation = (try? entry.annotation.validated(for: entry.kind)) ?? ClipboardAnnotation()
    return ClipboardOrganizeItem(
      id: entry.id,
      formatTag: formatTag,
      recommendation: recommendation,
      reason: defaultReason(for: recommendation, formatTag: formatTag),
      proposedAnnotation: annotation,
      matchedSecretRule: nil,
      usedInference: false
    )
  }

  private static func defaultReason(
    for recommendation: ClipboardRetentionRecommendation,
    formatTag: ClipboardFormatTag
  ) -> String {
    switch recommendation {
    case .sensitiveTransient:
      return "Sensitive content detected; recommended for shred/delete."
    case .keepForever:
      return "Reusable \(formatTag.rawValue) entry; recommended to keep."
    case .temporaryCleanup:
      return "Transient \(formatTag.rawValue) entry; safe to clean up."
    }
  }
}
