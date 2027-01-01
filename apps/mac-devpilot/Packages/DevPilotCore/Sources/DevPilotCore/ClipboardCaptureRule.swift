import Foundation

public struct ClipboardAutomationCatalog: Codable, Equatable, Sendable {
  public static let currentVersion = 1
  public static let maxRules = 32
  public static let maxConditionsPerRule = 8
  public static let maxActionsPerRule = 6
  public static let maximumEncodedBytes = 64 * 1024

  public let version: Int
  public var autoRulesEnabled: Bool
  public var rules: [ClipboardCaptureRule]

  public init(
    version: Int = Self.currentVersion,
    autoRulesEnabled: Bool = false,
    rules: [ClipboardCaptureRule] = []
  ) {
    self.version = version
    self.autoRulesEnabled = autoRulesEnabled
    self.rules = rules
  }
}

public struct ClipboardCaptureRule: Identifiable, Codable, Equatable, Sendable {
  public enum MatchLogic: String, Codable, Equatable, Sendable {
    case all
    case any
  }

  public enum Condition: Codable, Equatable, Sendable {
    case entryKind(ClipboardEntryKind)
    case formatTag(ClipboardFormatTag)
    case sourceBundleIDs([String])
    case containsText(String)
    case textPrefix(String)
    case textSuffix(String)
  }

  public enum Action: Codable, Equatable, Sendable {
    case skipCapture
    case assignGroup(String)
    case addTags([String])
    case setFavorite
  }

  public let id: UUID
  public var name: String
  public var enabled: Bool
  public var sortOrder: Int
  public var matchLogic: MatchLogic
  public var conditions: [Condition]
  public var actions: [Action]

  public init(
    id: UUID = UUID(),
    name: String,
    enabled: Bool = false,
    sortOrder: Int = 0,
    matchLogic: MatchLogic = .all,
    conditions: [Condition],
    actions: [Action]
  ) {
    self.id = id
    self.name = name
    self.enabled = enabled
    self.sortOrder = sortOrder
    self.matchLogic = matchLogic
    self.conditions = conditions
    self.actions = actions
  }
}

public struct ClipboardCaptureRuleOutcome: Equatable, Sendable {
  public var skipCapture: Bool
  public var group: String?
  public var tags: [String]
  public var setFavorite: Bool
  public var matchedRuleIDs: [UUID]

  public init(
    skipCapture: Bool = false,
    group: String? = nil,
    tags: [String] = [],
    setFavorite: Bool = false,
    matchedRuleIDs: [UUID] = []
  ) {
    self.skipCapture = skipCapture
    self.group = group
    self.tags = tags
    self.setFavorite = setFavorite
    self.matchedRuleIDs = matchedRuleIDs
  }
}

public enum ClipboardCaptureRuleEngine {
  public static let maxNameLength = 64
  public static let maxMatchTextLength = 128
  public static let maxMatchTextBytes = 256
  public static let maxBundleIDsPerCondition = 32
  public static let maxGroupLength = 64
  public static let maxTagLength = 32
  public static let maxTagsPerAction = 16
  public static let maxTagsPerOutcome = 16

  public static func validate(_ catalog: ClipboardAutomationCatalog) -> Bool {
    guard catalog.version == ClipboardAutomationCatalog.currentVersion,
      catalog.rules.count <= ClipboardAutomationCatalog.maxRules
    else { return false }

    var seenRuleIDs: Set<UUID> = []
    seenRuleIDs.reserveCapacity(catalog.rules.count)

    for rule in catalog.rules {
      guard seenRuleIDs.insert(rule.id).inserted,
        isValidBoundedText(rule.name, maxLength: maxNameLength),
        (1...ClipboardAutomationCatalog.maxConditionsPerRule).contains(rule.conditions.count),
        (1...ClipboardAutomationCatalog.maxActionsPerRule).contains(rule.actions.count),
        rule.conditions.allSatisfy(isValidCondition),
        rule.actions.allSatisfy(isValidAction)
      else { return false }
    }

    guard let encoded = try? JSONEncoder().encode(catalog),
      encoded.count <= ClipboardAutomationCatalog.maximumEncodedBytes
    else { return false }

    return true
  }

  public static func evaluate(
    catalog: ClipboardAutomationCatalog,
    kind: ClipboardEntryKind,
    text: String,
    category: ClipboardContentCategory,
    sourceBundleID: String?
  ) -> ClipboardCaptureRuleOutcome {
    guard catalog.autoRulesEnabled else {
      return ClipboardCaptureRuleOutcome()
    }

    let formatTag: ClipboardFormatTag =
      kind == .image
      ? .image
      : ClipboardOrganizerEngine.detectFormatTag(forText: text, fallbackCategory: category)
    let normalizedSource = sourceBundleID?.lowercased()

    let enabledRules = catalog.rules
      .filter(\.enabled)
      .sorted { lhs, rhs in
        if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
        return lhs.id.uuidString < rhs.id.uuidString
      }

    var outcome = ClipboardCaptureRuleOutcome()
    var seenTags: Set<String> = []

    for rule in enabledRules {
      guard !rule.conditions.isEmpty else { continue }
      let matched: Bool
      switch rule.matchLogic {
      case .all:
        matched = rule.conditions.allSatisfy {
          matches(
            $0, kind: kind, text: text, formatTag: formatTag, normalizedSource: normalizedSource)
        }
      case .any:
        matched = rule.conditions.contains {
          matches(
            $0, kind: kind, text: text, formatTag: formatTag, normalizedSource: normalizedSource)
        }
      }
      guard matched else { continue }

      outcome.matchedRuleIDs.append(rule.id)

      for action in rule.actions {
        switch action {
        case .skipCapture:
          return ClipboardCaptureRuleOutcome(
            skipCapture: true,
            group: nil,
            tags: [],
            setFavorite: false,
            matchedRuleIDs: outcome.matchedRuleIDs
          )
        case .assignGroup(let rawGroup):
          guard outcome.group == nil else { continue }
          let trimmed = rawGroup.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty {
            outcome.group = trimmed
          }
        case .addTags(let rawTags):
          for rawTag in rawTags {
            guard outcome.tags.count < maxTagsPerOutcome else { break }
            let trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenTags.insert(trimmed).inserted else { continue }
            outcome.tags.append(trimmed)
          }
        case .setFavorite:
          outcome.setFavorite = true
        }
      }
    }

    return outcome
  }

  // MARK: - Condition Matching

  private static func matches(
    _ condition: ClipboardCaptureRule.Condition,
    kind: ClipboardEntryKind,
    text: String,
    formatTag: ClipboardFormatTag,
    normalizedSource: String?
  ) -> Bool {
    switch condition {
    case .entryKind(let expected):
      return kind == expected
    case .formatTag(let expected):
      return formatTag == expected
    case .sourceBundleIDs(let bundleIDs):
      guard let normalizedSource else { return false }
      return bundleIDs.contains(normalizedSource)
    case .containsText(let needle):
      guard !needle.isEmpty else { return false }
      return text.range(of: needle, options: [.caseInsensitive]) != nil
    case .textPrefix(let prefix):
      guard !prefix.isEmpty else { return false }
      return text.range(of: prefix, options: [.caseInsensitive, .anchored]) != nil
    case .textSuffix(let suffix):
      guard !suffix.isEmpty else { return false }
      return text.range(of: suffix, options: [.caseInsensitive, .anchored, .backwards]) != nil
    }
  }

  // MARK: - Validation Helpers

  private static func isValidCondition(_ condition: ClipboardCaptureRule.Condition) -> Bool {
    switch condition {
    case .entryKind, .formatTag:
      return true
    case .sourceBundleIDs(let ids):
      return !ids.isEmpty && ids.count <= maxBundleIDsPerCondition
        && ids.allSatisfy(isValidNormalizedBundleID)
    case .containsText(let value), .textPrefix(let value), .textSuffix(let value):
      return !value.isEmpty
        && value.count <= maxMatchTextLength
        && value.utf8.count <= maxMatchTextBytes
        && !hasControlCharacters(value)
    }
  }

  private static func isValidAction(_ action: ClipboardCaptureRule.Action) -> Bool {
    switch action {
    case .skipCapture, .setFavorite:
      return true
    case .assignGroup(let group):
      return isValidBoundedText(group, maxLength: maxGroupLength)
    case .addTags(let tags):
      return (1...maxTagsPerAction).contains(tags.count)
        && tags.allSatisfy { isValidBoundedText($0, maxLength: maxTagLength) }
    }
  }

  private static func isValidBoundedText(_ value: String, maxLength: Int) -> Bool {
    guard !hasControlCharacters(value), value.count <= maxLength else { return false }
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return !trimmed.isEmpty && trimmed.count <= maxLength
  }

  private static func isValidNormalizedBundleID(_ id: String) -> Bool {
    guard id == id.lowercased(),
      ClipboardHistoryRepository.validBundleID(id) == id,
      !id.hasPrefix("."),
      !id.hasSuffix("."),
      !id.contains("..")
    else { return false }
    return true
  }

  private static func hasControlCharacters(_ value: String) -> Bool {
    value.unicodeScalars.contains { scalar in
      scalar.value < 0x20 || scalar.value == 0x7F || (0x80...0x9F).contains(scalar.value)
    }
  }
}
