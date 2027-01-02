import Foundation

/// The mode currently owning input in the shared command panel.
public enum PanelMode: String, CaseIterable, Codable, Hashable, Sendable {
  case clipboard
  case service
  case port
  case tool
  case bot
  case fileSearch
  case workflow
}

/// Explicit scope gates for planned modes. New modes remain unavailable by default.
public struct PanelFeatureFlags: Equatable, Codable, Sendable {
  public var fileSearchEnabled: Bool
  public var workflowEnabled: Bool

  public init(fileSearchEnabled: Bool = false, workflowEnabled: Bool = false) {
    self.fileSearchEnabled = fileSearchEnabled
    self.workflowEnabled = workflowEnabled
  }

  public var findEnabled: Bool {
    get { fileSearchEnabled }
    set { fileSearchEnabled = newValue }
  }

  public var wfEnabled: Bool {
    get { workflowEnabled }
    set { workflowEnabled = newValue }
  }
}

/// The result of routing one submitted input value.
public struct PanelRoutingResult: Equatable, Sendable {
  public let mode: PanelMode
  public let text: String
  public let matchedPrefix: String?
  public let deferredForMarkedText: Bool

  public init(
    mode: PanelMode, text: String, matchedPrefix: String? = nil,
    deferredForMarkedText: Bool = false
  ) {
    self.mode = mode
    self.text = text
    self.matchedPrefix = matchedPrefix
    self.deferredForMarkedText = deferredForMarkedText
  }

  public var didSwitchMode: Bool {
    matchedPrefix != nil
  }
}

public enum FileSearchCommandParser {
  public static func isCommand(_ text: String) -> Bool {
    text == "find" || text == "/find"
  }

  static func parse(_ input: String) -> PanelRoutingResult? {
    guard
      let separator = input.prefix(6).firstIndex(where: { $0 == " " || $0 == "　" || $0 == "\t" }),
      isCommand(String(input[..<separator]))
    else { return nil }
    let end = input.index(after: separator)
    return PanelRoutingResult(
      mode: .fileSearch, text: String(input[end...]), matchedPrefix: String(input[..<end]))
  }
}

/// Pure routing for the shared panel. It performs no side effects or execution.
public enum PanelRouter {
  private static let commandModes: [(String, PanelMode)] = [
    ("/svc", .service), ("/port", .port), ("/tool", .tool), ("@bot", .bot),
  ]

  private static func isCommandSeparator(_ character: Character) -> Bool {
    character == " " || character == "　" || character == "\t"
  }

  public static func bareCommandPrefix(
    for input: String, featureFlags: PanelFeatureFlags = PanelFeatureFlags()
  ) -> String? {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.lowercased() == "@bot" {
      return "@bot "
    }
    switch trimmed {
    case "/svc": return "/svc "
    case "/port": return "/port "
    case "/tool": return "/tool "
    case "/find", "find": return featureFlags.fileSearchEnabled ? "/find " : nil
    case "/wf": return featureFlags.workflowEnabled ? "/wf " : nil
    default: return nil
    }
  }

  public static func route(
    input: String, currentMode: PanelMode = .clipboard,
    featureFlags: PanelFeatureFlags = PanelFeatureFlags(),
    hasMarkedText: Bool = false, clipboardSearchLocked: Bool = false
  ) -> PanelRoutingResult {
    if hasMarkedText {
      return PanelRoutingResult(
        mode: currentMode, text: input, deferredForMarkedText: true)
    }

    if clipboardSearchLocked || currentMode != .clipboard {
      return PanelRoutingResult(mode: currentMode, text: input)
    }

    if featureFlags.fileSearchEnabled, let result = FileSearchCommandParser.parse(input) {
      return result
    }

    var available = commandModes
    if featureFlags.workflowEnabled {
      available.append(("/wf", .workflow))
    }

    if let separator = input.prefix(6).firstIndex(where: isCommandSeparator) {
      let command = String(input[..<separator])
      if let (_, mode) = available.first(where: { $0.0 == command }) {
        let end = input.index(after: separator)
        return PanelRoutingResult(
          mode: mode, text: String(input[end...]), matchedPrefix: String(input[..<end]))
      }
    }

    return PanelRoutingResult(mode: .clipboard, text: input)
  }
}

public enum SensitiveClass: String, Codable, Hashable, Sendable {
  case standard
  case strict
}

/// The controller-assigned provenance of one action. Model text cannot assign this value.
public enum ActionOrigin: String, Codable, Hashable, Sendable {
  case userLiteral
  case localReadOnlyTool
  case clipboardFiltered
  case modelProposal
  case fileSearch
  case obsidianNote, emailMessage, wechatExport, wecomManualSnippet, companionMemoryL0, webSearchResult
  /// Explicitly selected, filtered companion cloud context; never a local L0 source.
  case companionCloudContext

  public var sensitiveClass: SensitiveClass {
    switch self {
    case .clipboardFiltered, .fileSearch, .modelProposal, .obsidianNote, .emailMessage,
      .wechatExport, .wecomManualSnippet, .companionMemoryL0, .companionCloudContext:
      .strict
    case .userLiteral, .localReadOnlyTool, .webSearchResult:
      .standard
    }
  }

  public var localOnly: Bool {
    self == .fileSearch
  }
}
