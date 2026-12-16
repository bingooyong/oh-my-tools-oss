import CryptoKit
import Foundation

public struct WorkflowHotKey: Codable, Hashable, Sendable {
  public let keyCode: UInt32
  public let modifiers: UInt32

  public init(keyCode: UInt32, modifiers: UInt32) {
    self.keyCode = keyCode
    self.modifiers = modifiers
  }

  public var shortcut: SmartBreakShortcut? {
    guard let code = UInt16(exactly: keyCode), modifiers & ~0x1B00 == 0 else { return nil }
    let value = SmartBreakShortcut(
      keyCode: code, command: modifiers & 0x100 != 0,
      shift: modifiers & 0x200 != 0, option: modifiers & 0x800 != 0,
      control: modifiers & 0x1000 != 0)
    guard (try? value.validate()) != nil else { return nil }
    return value
  }
}

public struct WorkflowDocument: Identifiable, Codable, Equatable, Sendable {
  public enum NodeKind: String, Codable, CaseIterable, Sendable {
    case keyword, unsupported, base64Encode, base64Decode, trim, parseJSON, formatJSON
    case urlEncode, timestamp, uuid, password, clipboard, notification
    case minifyJSON, hashSHA256, runScript, result

    fileprivate var action: WorkflowAction? {
      switch self {
      case .keyword: .input
      case .base64Encode: .base64Encode
      case .base64Decode: .base64Decode
      case .trim: .trimLines
      case .parseJSON: .parseJSON
      case .formatJSON: .formatJSON
      case .minifyJSON: .minifyJSON
      case .urlEncode: .urlEncode
      case .timestamp: .timestamp
      case .hashSHA256: .hashSHA256
      case .clipboard, .result: .output
      case .runScript: nil
      case .unsupported, .uuid, .password, .notification: nil
      }
    }
  }

  public enum Argument: String, Codable, CaseIterable, Sendable {
    case required, optional, none
  }

  public struct PasswordOptions: Codable, Equatable, Sendable {
    public static let defaultLength = 20
    public static let allowedLengths = 1...128
    public static let defaults = Self()

    public var length: Int
    public var letters: Bool
    public var digits: Bool
    public var punctuation: Bool

    public init(
      length: Int = Self.defaultLength, letters: Bool = true, digits: Bool = true,
      punctuation: Bool = true
    ) {
      self.length = length
      self.letters = letters
      self.digits = digits
      self.punctuation = punctuation
    }

    public var isValid: Bool {
      Self.allowedLengths.contains(length) && (letters || digits || punctuation)
    }
  }

  public struct Node: Identifiable, Codable, Equatable, Sendable {
    public static let defaultX = 0.0
    public static let defaultY = 0.0
    public static let defaultArgument = Argument.optional
    public static let defaultWithSpace = true

    public var id: String
    public var kind: NodeKind
    public var x: Double
    public var y: Double
    public var keyword: String
    public var title: String
    public var subtitle: String
    public var argument: Argument
    public var withSpace: Bool
    public var sourceType: String?
    public var sourceVersion: Int?
    public var password: PasswordOptions
    public var script: WorkflowScript?
    public var hotKey: WorkflowHotKey?
    public var importedScriptSource: String?

    public var editableScript: WorkflowScript? {
      if let script { return script }
      if kind == .base64Encode || kind == .base64Decode {
        let source =
          kind == .base64Encode
          ? #"set -o pipefail; /usr/bin/base64 | /usr/bin/tr -d '\n'"#
          : """
          set -eo pipefail
          data=$(/usr/bin/tr '_-' '/+' | /usr/bin/tr -d '[:space:]')
          [[ -n "$data" ]] || exit 1
          case $((${#data} % 4)) in
            1) exit 1 ;;
            2) data+="==" ;;
            3) data+="=" ;;
          esac
          printf '%s' "$data" | /usr/bin/base64 --decode
          """
        return WorkflowScript(language: .bash, input: .stdin, source: source)
      }
      if let importedScriptSource {
        return WorkflowScript(language: .bash, source: importedScriptSource)
      }
      return nil
    }

    public init(
      id: String = UUID().uuidString, kind: NodeKind, x: Double = Self.defaultX,
      y: Double = Self.defaultY, keyword: String = "", title: String = "", subtitle: String = "",
      argument: Argument = Self.defaultArgument, withSpace: Bool = Self.defaultWithSpace,
      sourceType: String? = nil, sourceVersion: Int? = nil,
      password: PasswordOptions = .defaults, script: WorkflowScript? = nil,
      hotKey: WorkflowHotKey? = nil
    ) {
      self.id = id
      self.kind = kind
      self.x = x
      self.y = y
      self.keyword = keyword
      self.title = title
      self.subtitle = subtitle
      self.argument = argument
      self.withSpace = withSpace
      self.sourceType = sourceType
      self.sourceVersion = sourceVersion
      self.password = password
      self.script = script
      self.hotKey = hotKey
    }
  }

  public struct Edge: Identifiable, Codable, Equatable, Sendable {
    public static let defaultModifiers = 0
    public static let defaultConditional = false

    public struct ID: Encodable, Hashable, Sendable {
      public let source: String
      public let destination: String
      public let modifiers: Int
      public let conditional: Bool
    }

    public var id: ID {
      ID(source: source, destination: destination, modifiers: modifiers, conditional: conditional)
    }
    public var source: String
    public var destination: String
    public var modifiers: Int
    public var conditional: Bool
    public var modifierSubtext: String?
    public var closesAlfred: Bool?

    public init(
      source: String, destination: String, modifiers: Int = Self.defaultModifiers,
      conditional: Bool = Self.defaultConditional, modifierSubtext: String? = nil,
      closesAlfred: Bool? = nil
    ) {
      self.source = source
      self.destination = destination
      self.modifiers = modifiers
      self.conditional = conditional
      self.modifierSubtext = modifierSubtext
      self.closesAlfred = closesAlfred
    }
  }

  public enum OutputKind: String, Codable, Equatable, Sendable {
    case text, clipboard, candidate
  }

  public enum NativeCandidate: Codable, Equatable, Sendable {
    case uuid
    case password(PasswordOptions)
  }

  public struct Entry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let trigger: Node
    public let manifest: WorkflowManifest?
    public let diagnostic: String?
    public let outputKind: OutputKind
    public let nativeCandidate: NativeCandidate?
    public let behaviorSignature: String
    public let sendsNotification: Bool
    public var hasScript: Bool { manifest?.permissions.contains(.executeScript) == true }
    public var isRunnable: Bool { manifest != nil || nativeCandidate != nil }

    public func validateInput(_ input: String) throws {
      guard input.utf8.count <= WorkflowLimits.maxNodeOutputBytes, !input.contains("\0") else {
        throw WorkflowRuntimeError.invalidInput
      }
      switch trigger.argument {
      case .required where input.isEmpty, .none where !input.isEmpty:
        throw WorkflowRuntimeError.invalidInput
      default:
        break
      }
    }
  }

  public enum ValidationError: Error, LocalizedError, Equatable, Sendable {
    case invalidDocument
    case missingKeyword
    case invalidKeyword(String)
    case keywordConflict(String)

    public var errorDescription: String? {
      switch self {
      case .invalidDocument: "工作流文档超出限制，或包含重复节点、重复连线或无效引用。"
      case .missingKeyword: "请添加关键词节点后再启用工作流。"
      case .invalidKeyword(let keyword): "请输入有效的关键词（当前为「\(keyword)」）。"
      case .keywordConflict(let keyword): "关键词「\(keyword)」已被其他工作流使用。"
      }
    }
  }

  public var id: UUID
  public var name: String
  public var isEnabled: Bool
  public var nodes: [Node]
  public var edges: [Edge]
  public var sourceDigest: String?
  public var sourceBundleID: String?
  public var sourceVersion: String?
  public var sourceCreator: String?
  public var sourceWebsite: String?
  private var base64ActionsReviewed: Bool?
  private var scriptActionsReviewed: Bool?

  public init(
    id: UUID = UUID(), name: String, isEnabled: Bool = false, nodes: [Node] = [],
    edges: [Edge] = [],
    sourceDigest: String? = nil, sourceBundleID: String? = nil, sourceVersion: String? = nil,
    sourceCreator: String? = nil, sourceWebsite: String? = nil
  ) {
    self.id = id
    self.name = name
    self.isEnabled = isEnabled
    self.nodes = nodes
    self.edges = edges
    self.sourceDigest = sourceDigest
    self.sourceBundleID = sourceBundleID
    self.sourceVersion = sourceVersion
    self.sourceCreator = sourceCreator
    self.sourceWebsite = sourceWebsite
  }

  public static func makeBlank() -> Self {
    Self(name: "新工作流", nodes: [Node(kind: .keyword, x: 40, y: 80)])
  }

  public func duplicated() -> Self {
    var copy = Self(
      name: name, nodes: nodes, edges: edges, sourceDigest: sourceDigest,
      sourceVersion: sourceVersion,
      sourceCreator: sourceCreator, sourceWebsite: sourceWebsite)
    copy.base64ActionsReviewed = base64ActionsReviewed
    copy.scriptActionsReviewed = scriptActionsReviewed
    return copy
  }

  public static func cloneBuiltIn(_ preset: BuiltInWorkflowPreset, keyword: String? = nil) -> Self {
    let sourceManifest = preset.manifest
    let argument: Argument =
      sourceManifest.inputSchema.isEmpty
        || sourceManifest.inputSchema.values.contains(where: \.required) ? .required : .optional
    let nodes = sourceManifest.nodes.enumerated().map { index, node in
      let kind: NodeKind
      switch node.action {
      case .input: kind = .keyword
      case .trimLines: kind = .trim
      case .parseJSON: kind = .parseJSON
      case .formatJSON: kind = .formatJSON
      case .minifyJSON: kind = .minifyJSON
      case .timestamp: kind = .timestamp
      case .base64Encode: kind = .base64Encode
      case .base64Decode: kind = .base64Decode
      case .urlEncode: kind = .urlEncode
      case .hashSHA256: kind = .hashSHA256
      case .output: kind = .clipboard
      default: kind = .unsupported
      }
      return Node(
        id: node.id.uuidString, kind: kind, x: 40 + Double(index) * 156, y: 80,
        keyword: kind == .keyword ? (keyword ?? preset.commandAlias + " copy") : "",
        title: kind == .keyword ? preset.name : "",
        subtitle: kind == .keyword ? preset.subtitle : "", argument: argument)
    }
    return Self(
      name: preset.name, nodes: nodes,
      edges: sourceManifest.edges.map {
        Edge(source: $0.from.uuidString, destination: $0.to.uuidString)
      })
  }

  public static func importAlfred(_ archive: AlfredWorkflowArchive) throws -> Self {
    let scriptFilter = "alfred.workflow.input.scriptfilter"
    var occupied = Set(archive.nodes.map(\.id))
    var scriptSteps: [String: String] = [:]
    var nodes: [Node] = []
    var edges: [Edge] = []
    for object in archive.nodes {
      let kind: NodeKind
      switch object.type {
      case "alfred.workflow.input.keyword", scriptFilter: kind = .keyword
      case "alfred.workflow.action.script" where object.inlineScript != nil: kind = .runScript
      case "alfred.workflow.output.clipboard": kind = .clipboard
      case "alfred.workflow.output.notification": kind = .notification
      default: kind = .unsupported
      }
      let argument: Argument
      switch object.argumentType {
      case 0: argument = .required
      case 2: argument = .none
      default: argument = .optional
      }
      nodes.append(
        Node(
          id: object.id, kind: kind, x: object.x, y: object.y, keyword: object.keyword ?? "",
          title: object.title, subtitle: object.subtitle, argument: argument,
          withSpace: object.withSpace, sourceType: object.type, sourceVersion: object.version,
          script: object.inlineScript))
      if kind == .unsupported, let source = object.rawScript,
        Self.validText(source, maxBytes: WorkflowLimits.maxScriptBytes)
      {
        nodes[nodes.count - 1].importedScriptSource = source
      }
      if object.type == scriptFilter {
        // Keep the original object's ID on the keyword and reroute its outgoing connections.
        var stepID = "script-filter-" + stableID([object.id]).uuidString
        while !occupied.insert(stepID).inserted { stepID += "-" }
        scriptSteps[object.id] = stepID
        nodes.append(
          Node(
            id: stepID, kind: .unsupported, x: object.x + 150, y: object.y, sourceType: object.type,
            sourceVersion: object.version,
            password: importedPasswordOptions(archive.variables)))
        edges.append(Edge(source: object.id, destination: stepID))
      }
    }
    edges += archive.edges.map {
      Edge(
        source: scriptSteps[$0.source] ?? $0.source, destination: $0.destination,
        modifiers: $0.modifiers, conditional: $0.conditional, modifierSubtext: $0.modifierSubtext,
        closesAlfred: $0.closesAlfred)
    }
    let originalBundleID = archive.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
    let bundleID: String
    if originalBundleID.isEmpty {
      let legacyIdentity = try JSONEncoder().encode(
        [archive.name, archive.createdBy ?? "", archive.website ?? ""])
      bundleID = "alfred.legacy." + digestHex(legacyIdentity)
    } else {
      bundleID = originalBundleID
    }
    let document = Self(
      name: archive.name, nodes: nodes, edges: edges, sourceDigest: archive.digest,
      sourceBundleID: bundleID, sourceVersion: archive.version.isEmpty ? nil : archive.version,
      sourceCreator: archive.createdBy, sourceWebsite: archive.website)
    try document.validateStructure()
    return document.resolvingLegacyBase64Actions()
  }

  // skynebula/Base64. Match the reviewed archive and original wiring, since users can
  // rename keywords and legacy documents omitted the Alfred script body.
  func resolvingLegacyBase64Actions() -> Self {
    guard sourceDigest == "7e320bffdba58acd8bb2166fbb0330827b4ce15d4e78ab76f27a69ab65f72fa3"
    else { return self }
    let actions: [(trigger: String, step: String, type: String, kind: NodeKind)] = [
      (
        "FC784E45-C6F4-42CF-A149-2F9EA7E4FA48", "22486A2E-E6B1-40A7-BD5C-57631EC9C919",
        "alfred.workflow.action.script", .base64Encode
      ),
      (
        "0429BD76-9A12-44F1-B2C2-2C2CE38BB98A", "2DC3B6A1-DD71-4317-A75F-ECA7ADD2C7C2",
        "alfred.workflow.action.script", .base64Decode
      ),
      (
        "922BAC94-6FB3-4298-8B7A-ED5ACF793550", "FF693CF4-5473-4A4E-A0D2-4576C2C41D95",
        "alfred.workflow.action.terminalcommand", .base64Encode
      ),
      (
        "19FFAE67-F890-4D4F-8EEE-313D984731E9", "CE3B7F7A-D7C7-44A8-9579-7573120FAEF0",
        "alfred.workflow.action.terminalcommand", .base64Decode
      ),
    ]
    var document = self
    for action in actions {
      guard let step = nodes.firstIndex(where: { $0.id == action.step }),
        nodes[step].sourceType == action.type,
        (base64ActionsReviewed == nil && nodes[step].kind == .unsupported)
          || (scriptActionsReviewed == nil && nodes[step].kind == action.kind
            && action.type == "alfred.workflow.action.script"),
        let trigger = nodes.firstIndex(where: { $0.id == action.trigger && $0.kind == .keyword }),
        edges.filter({ $0.destination == action.step }).map(\.source) == [action.trigger]
      else { continue }
      // Respect any subsequent manual change back to an unsupported step.
      document.base64ActionsReviewed = true
      document.nodes[step].kind = action.kind
      if action.type == "alfred.workflow.action.script" {
        document.scriptActionsReviewed = true
        document.nodes[step].script = Node(kind: action.kind).editableScript
        document.nodes[step].kind = .runScript
      }
      if action.type == "alfred.workflow.action.terminalcommand" {
        let encode = action.kind == .base64Encode
        if nodes[trigger].title == (encode ? "Encode in Terminal" : "Decode in Terminal") {
          document.nodes[trigger].title = encode ? "Base64 编码（工作台）" : "Base64 解码（工作台）"
        }
      }
    }
    return document
  }

  private static func importedPasswordOptions(_ variables: [String: String]) -> PasswordOptions {
    var options = PasswordOptions.defaults
    if let rawLength = variables["defaultLength"], let length = Int(rawLength),
      PasswordOptions.allowedLengths.contains(length)
    {
      options.length = length
    }
    func flag(_ key: String, default defaultValue: Bool) -> Bool {
      switch variables[key]?.lowercased() {
      case "true", "1", "yes": true
      case "false", "0", "no": false
      default: defaultValue
      }
    }
    options.letters = flag("letters", default: options.letters)
    options.digits = flag("digits", default: options.digits)
    options.punctuation = flag("punctuation", default: options.punctuation)
    return options
  }
}

// MARK: - Publishing and command lookup

extension WorkflowDocument {
  static let maxDocumentNodes = 256
  static let maxDocumentEdges = 512
  private static let keywordLocale = Locale(identifier: "en_US_POSIX")
  private static let reservedKeywords = Set(
    BuiltInWorkflowCatalog.deterministicPresets().map { foldedKeyword($0.commandAlias) })

  public func validateForPublish(against documents: [Self]) throws {
    try validateStructure()
    let keywords = nodes.filter { $0.kind == .keyword }.map(\.keyword)
    guard !keywords.isEmpty else { throw ValidationError.missingKeyword }
    var occupied = Self.reservedKeywords
    occupied.formUnion(
      documents.filter { $0.isEnabled && $0.id != id }.flatMap { document in
        document.nodes.filter { $0.kind == .keyword }.map { Self.foldedKeyword($0.keyword) }
      })
    for keyword in keywords {
      guard Self.isValidKeyword(keyword) else { throw ValidationError.invalidKeyword(keyword) }
      guard occupied.insert(Self.foldedKeyword(keyword)).inserted else {
        throw ValidationError.keywordConflict(keyword)
      }
    }
  }

  func validateStructure() throws {
    let nodeIDs = Set(nodes.map(\.id))
    guard id != UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)),
      !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      Self.validText(name, maxBytes: WorkflowLimits.maxNameBytes),
      sourceDigest.map({ Self.validText($0, maxBytes: 128) }) ?? true,
      sourceBundleID.map({ Self.validText($0, maxBytes: 512) }) ?? true,
      [sourceVersion, sourceCreator, sourceWebsite].compactMap({ $0 }).allSatisfy({
        Self.validText($0, maxBytes: 4_096)
      }),
      nodes.count <= Self.maxDocumentNodes, edges.count <= Self.maxDocumentEdges,
      nodeIDs.count == nodes.count, Set(edges.map(\.id)).count == edges.count,
      nodes.allSatisfy(Self.isValidNode),
      edges.allSatisfy({
        nodeIDs.contains($0.source) && nodeIDs.contains($0.destination) && $0.modifiers >= 0
          && ($0.modifierSubtext.map { Self.validText($0, maxBytes: 4_096) } ?? true)
      })
    else { throw ValidationError.invalidDocument }
  }

  private static func isValidNode(_ node: Node) -> Bool {
    !node.id.isEmpty && validText(node.id, maxBytes: 256)
      && (-1_000_000...1_000_000).contains(node.x) && (-1_000_000...1_000_000).contains(node.y)
      && validText(node.keyword, maxBytes: 512) && validText(node.title, maxBytes: 1_024)
      && validText(node.subtitle, maxBytes: 2_048)
      && (node.hotKey.map { $0.shortcut != nil } ?? true)
      && (node.script.map { validText($0.source, maxBytes: WorkflowLimits.maxScriptBytes) } ?? true)
      && (node.importedScriptSource.map { validText($0, maxBytes: WorkflowLimits.maxScriptBytes) }
        ?? true)
      && (node.sourceType.map { validText($0, maxBytes: 512) } ?? true)
  }

  private static func validText(_ value: String, maxBytes: Int) -> Bool {
    value.utf8.count <= maxBytes && !value.contains("\0")
  }

  private static func isValidKeyword(_ keyword: String) -> Bool {
    !keyword.isEmpty && keyword.utf8.count <= 512
      && keyword.first?.isWhitespace == false && keyword.last?.isWhitespace == false
      && keyword.allSatisfy { !$0.isWhitespace || $0 == " " }
      && !keyword.unicodeScalars.contains {
        CharacterSet.controlCharacters.contains($0)
      }
  }

  private static func foldedKeyword(_ keyword: String) -> String {
    keyword.folding(options: [.caseInsensitive], locale: keywordLocale)
      .precomposedStringWithCanonicalMapping
  }

  public struct KeywordMatch: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
      case exact, prefix
    }

    public let keyword: String
    public let input: String
    public let kind: Kind
    public let separator: Character?
  }

  /// Matches the longest whole keyword and consumes at most one whitespace separator.
  /// A partial keyword carries no payload and is suitable only for candidate discovery.
  public static func longestKeywordMatch(_ rawText: String, keywords: [String]) -> KeywordMatch? {
    let command = rawText.drop(while: \.isWhitespace)
    let partial = !command.isEmpty && command.utf8.count <= 512 ? String(command) : nil
    var exact: (match: KeywordMatch, span: String.Index)?
    var prefix: KeywordMatch?
    for keyword in keywords where isValidKeyword(keyword) {
      if let range = command.range(
        of: keyword, options: [.anchored, .caseInsensitive],
        locale: keywordLocale)
      {
        let suffix = command[range.upperBound...]
        if suffix.isEmpty || suffix.first?.isWhitespace == true {
          if exact.map({ range.upperBound > $0.span }) ?? true {
            exact = (
              KeywordMatch(
                keyword: keyword, input: String(suffix.dropFirst()), kind: .exact,
                separator: suffix.first),
              range.upperBound
            )
          }
          continue
        }
      }
      if let partial, prefix == nil,
        keyword.range(
          of: partial, options: [.anchored, .caseInsensitive],
          locale: keywordLocale) != nil
      {
        prefix = KeywordMatch(keyword: keyword, input: "", kind: .prefix, separator: nil)
      }
    }
    return exact?.match ?? prefix
  }
}

// MARK: - Per-keyword compilation

extension WorkflowDocument {
  public func compiledEntries() -> [Entry] {
    let triggers = nodes.filter { $0.kind == .keyword }
    guard (try? validateStructure()) != nil else {
      return triggers.map { blocked($0, "工作流文档无效。") }
    }
    let nodesByID = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
    let outgoing = Dictionary(grouping: edges, by: \.source)
    return triggers.map { compile($0, nodesByID: nodesByID, outgoing: outgoing) }
  }

  private struct Behavior: Encodable {
    struct Step: Encodable {
      let id: String
      let kind: NodeKind
      let script: WorkflowScript?
    }

    let hotKey: WorkflowHotKey?
    let notification: Bool?
    let version = 1
    let entryID: UUID
    let keyword: String
    let argument: Argument
    let withSpace: Bool
    let steps: [Step]
    // Edge identities contain the routing fields and omit source display metadata.
    let edges: [Edge.ID]
    let outputKind: OutputKind
    let nativeCandidate: NativeCandidate?
  }

  private typealias Subgraph = (nodes: [Node], edges: [Edge])

  private enum CompileError: Error {
    case invalid(String)
  }

  private func compile(_ trigger: Node, nodesByID: [String: Node], outgoing: [String: [Edge]])
    -> Entry
  {
    do {
      guard Self.isValidKeyword(trigger.keyword) else {
        throw CompileError.invalid("请为入口设置有效的关键词。")
      }
      let graph = try reachableGraph(from: trigger, nodesByID: nodesByID, outgoing: outgoing)
      let includesNotification = graph.nodes.contains { $0.kind == .notification }
      let isPassword = graph.nodes.contains { $0.kind == .password }
      let executable: Subgraph = (
        graph.nodes.filter { $0.kind != .notification },
        graph.edges.filter { nodesByID[$0.destination]?.kind != .notification }
      )
      let candidate = try nativeCandidate(in: executable, trigger: trigger)
      let output = try outputKind(
        for: executable, candidate: candidate, outgoingNotification: includesNotification)
      let entryID = entryID(for: trigger)
      let signature = try Self.behaviorSignature(
        Behavior(
          hotKey: trigger.hotKey, notification: includesNotification ? true : nil,
          entryID: entryID, keyword: Self.foldedKeyword(trigger.keyword),
          argument: trigger.argument,
          withSpace: trigger.withSpace,
          steps: executable.nodes.map {
            Behavior.Step(id: $0.id, kind: $0.kind, script: $0.kind == .runScript ? $0.script : nil)
          },
          edges: executable.edges.map(\.id), outputKind: output, nativeCandidate: candidate))
      let manifest =
        candidate == nil
        ? try Self.makeManifest(
          for: executable, trigger: trigger, entryID: entryID, signature: signature)
        : nil
      return Entry(
        id: entryID, trigger: trigger, manifest: manifest,
        diagnostic: includesNotification ? (isPassword ? "密码候选已关闭通知。" : "运行完成后发送通知。") : nil,
        outputKind: output, nativeCandidate: candidate, behaviorSignature: signature,
        sendsNotification: includesNotification && !isPassword)
    } catch CompileError.invalid(let diagnostic) {
      return blocked(trigger, diagnostic)
    } catch {
      return blocked(trigger, "流程无法编译。请检查步骤数量和连线。")
    }
  }

  private func reachableGraph(
    from trigger: Node, nodesByID: [String: Node], outgoing: [String: [Edge]]
  ) throws -> Subgraph {
    var visited = Set<String>()
    var pending = [trigger.id]
    var edges: [Edge] = []
    var incoming = Set<String>()
    while let id = pending.popLast() {
      guard visited.insert(id).inserted, let node = nodesByID[id] else {
        throw CompileError.invalid("入口包含循环连线。")
      }
      let next = outgoing[id] ?? []
      switch node.kind {
      case .keyword where id != trigger.id:
        throw CompileError.invalid("入口不能连接到另一个关键词节点。")
      case .unsupported:
        throw CompileError.invalid("请替换不兼容的节点「\(node.sourceType ?? node.id)」。")
      case .runScript:
        guard let script = node.script,
          !script.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
          throw CompileError.invalid("请先填写脚本。")
        }
      case .result where next.contains(where: { nodesByID[$0.destination]?.kind != .notification }),
        .clipboard
      where next.contains(where: { nodesByID[$0.destination]?.kind != .notification }),
        .notification where !next.isEmpty:
        throw CompileError.invalid("输出节点必须位于分支末尾。")
      default: break
      }
      for edge in next {
        guard edge.modifiers == 0, !edge.conditional else {
          throw CompileError.invalid("请替换带有修饰键或条件的连线。")
        }
        guard incoming.insert(edge.destination).inserted else {
          throw CompileError.invalid("同一入口不能将多条分支合并到一个节点。")
        }
        edges.append(edge)
        pending.append(edge.destination)
      }
    }
    return (
      nodes.filter { visited.contains($0.id) }.sorted { $0.id < $1.id },
      edges.sorted { ($0.source, $0.destination) < ($1.source, $1.destination) }
    )
  }

  private func nativeCandidate(in graph: Subgraph, trigger: Node) throws -> NativeCandidate? {
    let candidates = graph.nodes.filter { $0.kind == .uuid || $0.kind == .password }
    guard let generator = candidates.first else { return nil }
    guard candidates.count == 1, graph.nodes.count <= 3,
      graph.edges.contains(where: { $0.source == trigger.id && $0.destination == generator.id }),
      graph.nodes.allSatisfy({
        $0.id == trigger.id || $0.id == generator.id || $0.kind == .clipboard || $0.kind == .result
      }),
      graph.edges.filter({ $0.destination != generator.id }).allSatisfy({
        $0.source == generator.id
      })
    else { throw CompileError.invalid("候选生成节点须直接连接关键词，只能接入可选的剪贴板或结果输出。") }
    if generator.kind == .uuid { return .uuid }
    guard generator.password.isValid else {
      throw CompileError.invalid("请设置 1–128 位密码并至少启用一种字符集。")
    }
    return .password(generator.password)
  }

  private func outputKind(
    for graph: Subgraph, candidate: NativeCandidate?, outgoingNotification: Bool
  ) throws -> OutputKind {
    if candidate != nil { return .candidate }
    guard graph.nodes.count > 1 || outgoingNotification else {
      throw CompileError.invalid("请为关键词连接至少一个可执行节点。")
    }
    guard graph.nodes.contains(where: { $0.kind == .clipboard }) else { return .text }
    let parents = Set(graph.edges.map(\.source))
    let terminal = graph.nodes.filter { !parents.contains($0.id) }
    guard terminal.count == 1 else {
      throw CompileError.invalid("剪贴板输出需要唯一的结果分支。")
    }
    return .clipboard
  }

  private static func makeManifest(
    for graph: Subgraph, trigger: Node, entryID: UUID, signature: String
  ) throws -> WorkflowManifest {
    let nodes = try graph.nodes.map { node in
      let action: WorkflowAction
      if node.kind == .runScript, let script = node.script {
        action = .runScript(script)
      } else if let value = node.kind.action {
        action = value
      } else {
        throw WorkflowManifestError.unsupportedAction
      }
      return try WorkflowNode(
        id: stableID([entryID.uuidString, node.id]), name: node.kind.rawValue, action: action)
    }
    let edges = try graph.edges.map { edge in
      try WorkflowEdge(
        from: stableID([entryID.uuidString, edge.source]),
        to: stableID([entryID.uuidString, edge.destination]))
    }
    let inputFields: [String: WorkflowInputField] =
      trigger.argument == .none
      ? [:]
      : ["input": try WorkflowInputField(name: "input", required: trigger.argument == .required)]
    return try WorkflowManifest(
      id: entryID, name: "Workflow " + entryID.uuidString, nodes: nodes, edges: edges,
      inputSchema: inputFields, variables: ["behaviorSignature": signature],
      permissions: graph.nodes.contains { $0.kind == .runScript }
        ? [.executeScript] : [.localReadOnly], timeoutSeconds: 15)
  }

  private func blocked(_ trigger: Node, _ diagnostic: String) -> Entry {
    let id = entryID(for: trigger)
    let behavior = [
      "blocked", id.uuidString, Self.foldedKeyword(trigger.keyword),
      trigger.argument.rawValue, String(trigger.withSpace), diagnostic,
    ]
    return Entry(
      id: id, trigger: trigger, manifest: nil, diagnostic: diagnostic, outputKind: .text,
      nativeCandidate: nil, behaviorSignature: Self.digestHex(Self.identityPayload(behavior)),
      sendsNotification: false)
  }

  private func entryID(for trigger: Node) -> UUID {
    Self.stableID(["WorkflowDocument.Entry", id.uuidString, trigger.id])
  }

  private static func behaviorSignature(_ behavior: Behavior) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try digestHex(encoder.encode(behavior))
  }

  private static func digestHex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private static func stableID(_ parts: [String]) -> UUID {
    var bytes = Array(SHA256.hash(data: identityPayload(parts)).prefix(16))
    bytes[6] = 0x80 | (bytes[6] & 0x0F)
    bytes[8] = 0x80 | (bytes[8] & 0x3F)
    return UUID(
      uuid: (
        bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
        bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
      ))
  }

  private static func identityPayload(_ parts: [String]) -> Data {
    // Length-prefix components because imported IDs can contain separators.
    let components = parts.map(\.precomposedStringWithCanonicalMapping)
    return Data(components.map { "\($0.utf8.count):\($0)" }.joined().utf8)
  }
}
