import CryptoKit
import Foundation

public enum WorkflowLimits {
  public static let maxScriptBytes = 64 * 1_024
  public static let maxManifestBytes = 256 * 1_024
  public static let maxNodes = 32
  public static let maxEdges = 64
  public static let maxVariables = 64
  public static let maxInputFields = 64
  public static let maxVariableBytes = 4_096
  public static let maxNameBytes = 256
  public static let maxTimeoutSeconds = 120.0
  public static let maxNodeOutputBytes = 256 * 1_024
  public static let maxRunOutputBytes = 1 * 1_024 * 1_024
  public static let maxRunHistory = 20
  public static let maxQueuedRuns = 8
}

public enum WorkflowManifestError: Error, Equatable, Sendable {
  case manifestTooLarge
  case unsupportedVersion
  case unknownField(String)
  case invalidIdentifier
  case invalidName
  case invalidManifest
  case multipleGatewayNodes
  case duplicateNode
  case duplicateEdge
  case tooManyNodes
  case tooManyEdges
  case tooManyVariables
  case tooManyInputFields
  case invalidVariable
  case invalidInputField
  case invalidEdge
  case cycle
  case missingGatewayProfile(UUID)
  case gatewayPermissionRequired(UUID)
  case invalidTimeout
  case unsupportedAction
}

public enum WorkflowTrigger: String, Codable, CaseIterable, Hashable, Sendable {
  case manual
  case menu
}

public enum WorkflowInputType: String, Codable, CaseIterable, Hashable, Sendable {
  case text
  case json
}

public struct WorkflowInputField: Codable, Equatable, Hashable, Sendable {
  public let name: String
  public let type: WorkflowInputType
  public let required: Bool
  public let maxBytes: Int

  public init(
    name: String, type: WorkflowInputType = .text, required: Bool = true,
    maxBytes: Int = WorkflowLimits.maxNodeOutputBytes
  ) throws {
    guard WorkflowManifestValidation.isSafeIdentifier(name) else {
      throw WorkflowManifestError.invalidInputField
    }
    guard (1...WorkflowLimits.maxNodeOutputBytes).contains(maxBytes) else {
      throw WorkflowManifestError.invalidInputField
    }
    self.name = name
    self.type = type
    self.required = required
    self.maxBytes = maxBytes
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case name, type, required, maxBytes
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try WorkflowManifestValidation.rejectUnknownFields(decoder, allowed: CodingKeys.allCases)
    try self.init(
      name: container.decode(String.self, forKey: .name),
      type: container.decode(WorkflowInputType.self, forKey: .type),
      required: container.decode(Bool.self, forKey: .required),
      maxBytes: container.decode(Int.self, forKey: .maxBytes))
  }
}

public enum WorkflowPermission: Codable, Equatable, Hashable, Sendable {
  case localReadOnly
  case executeScript
  case gateway(UUID)

  fileprivate var sortKey: String {
    switch self {
    case .localReadOnly: "localReadOnly"
    case .executeScript: "executeScript"
    case .gateway(let id): "gateway." + id.uuidString
    }
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case type, profileID
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try WorkflowManifestValidation.rejectUnknownFields(decoder, allowed: CodingKeys.allCases)
    let type = try container.decode(String.self, forKey: .type)
    if type != "gateway" {
      try WorkflowManifestValidation.rejectUnknownFields(decoder, allowed: [CodingKeys.type])
    }
    switch type {
    case "localReadOnly": self = .localReadOnly
    case "executeScript": self = .executeScript
    case "gateway": self = .gateway(try container.decode(UUID.self, forKey: .profileID))
    default: throw WorkflowManifestError.unsupportedAction
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .executeScript:
      try container.encode("executeScript", forKey: .type)
    case .localReadOnly:
      try container.encode("localReadOnly", forKey: .type)
    case .gateway(let profileID):
      try container.encode("gateway", forKey: .type)
      try container.encode(profileID, forKey: .profileID)
    }
  }
}

public enum WorkflowAction: Codable, Equatable, Hashable, Sendable {
  case input
  case identity
  case trimLines
  case parseJSON
  case formatJSON
  case minifyJSON
  case timestamp
  case base64Encode
  case base64Decode
  case urlEncode
  case urlDecode
  case hashSHA256
  case runScript(WorkflowScript)
  private enum ScriptKey: String, CodingKey, CaseIterable { case language, input, source }
  case gateway(profileID: UUID, modelID: String, stream: Bool)
  case output

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case type, profileID, modelID, stream, script
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try WorkflowManifestValidation.rejectUnknownFields(decoder, allowed: CodingKeys.allCases)
    let type = try container.decode(String.self, forKey: .type)
    if type == "runScript" {
      try WorkflowManifestValidation.rejectUnknownFields(
        decoder, allowed: [CodingKeys.type, .script])
      let nested = try container.superDecoder(forKey: .script)
      try WorkflowManifestValidation.rejectUnknownFields(nested, allowed: ScriptKey.allCases)
      self = .runScript(try WorkflowScript(from: nested))
      return
    }
    let allowed: [CodingKeys] =
      type == "gateway" ? [.type, .profileID, .modelID, .stream] : [.type]
    try WorkflowManifestValidation.rejectUnknownFields(decoder, allowed: allowed)
    switch type {
    case "input": self = .input
    case "identity": self = .identity
    case "trimLines": self = .trimLines
    case "parseJSON": self = .parseJSON
    case "formatJSON": self = .formatJSON
    case "minifyJSON": self = .minifyJSON
    case "timestamp": self = .timestamp
    case "base64Encode": self = .base64Encode
    case "base64Decode": self = .base64Decode
    case "urlEncode": self = .urlEncode
    case "urlDecode": self = .urlDecode
    case "hashSHA256": self = .hashSHA256
    case "gateway":
      self = .gateway(
        profileID: try container.decode(UUID.self, forKey: .profileID),
        modelID: try container.decode(String.self, forKey: .modelID),
        stream: try container.decodeIfPresent(Bool.self, forKey: .stream) ?? false)
    case "output": self = .output
    default: throw WorkflowManifestError.unsupportedAction
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    switch self {
    case .input: try container.encode("input", forKey: .type)
    case .identity: try container.encode("identity", forKey: .type)
    case .trimLines: try container.encode("trimLines", forKey: .type)
    case .parseJSON: try container.encode("parseJSON", forKey: .type)
    case .formatJSON: try container.encode("formatJSON", forKey: .type)
    case .minifyJSON: try container.encode("minifyJSON", forKey: .type)
    case .timestamp: try container.encode("timestamp", forKey: .type)
    case .base64Encode: try container.encode("base64Encode", forKey: .type)
    case .base64Decode: try container.encode("base64Decode", forKey: .type)
    case .urlEncode: try container.encode("urlEncode", forKey: .type)
    case .urlDecode: try container.encode("urlDecode", forKey: .type)
    case .runScript(let script):
      try container.encode("runScript", forKey: .type)
      try container.encode(script, forKey: .script)
    case .hashSHA256: try container.encode("hashSHA256", forKey: .type)
    case .gateway(let profileID, let modelID, let stream):
      try container.encode("gateway", forKey: .type)
      try container.encode(profileID, forKey: .profileID)
      try container.encode(modelID, forKey: .modelID)
      try container.encode(stream, forKey: .stream)
    case .output: try container.encode("output", forKey: .type)
    }
  }

}

public struct WorkflowNode: Codable, Equatable, Hashable, Sendable {
  public let id: UUID
  public let name: String
  public let action: WorkflowAction

  public init(id: UUID = UUID(), name: String, action: WorkflowAction) throws {
    guard id != .zero else { throw WorkflowManifestError.invalidIdentifier }
    guard WorkflowManifestValidation.isSafeName(name) else {
      throw WorkflowManifestError.invalidName
    }
    self.id = id
    self.name = name
    self.action = action
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case id, name, action
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try WorkflowManifestValidation.rejectUnknownFields(decoder, allowed: CodingKeys.allCases)
    try self.init(
      id: container.decode(UUID.self, forKey: .id),
      name: container.decode(String.self, forKey: .name),
      action: container.decode(WorkflowAction.self, forKey: .action))
  }
}

public struct WorkflowEdge: Codable, Equatable, Hashable, Sendable {
  public let from: UUID
  public let to: UUID

  public init(from: UUID, to: UUID) throws {
    guard from != to else { throw WorkflowManifestError.invalidEdge }
    self.from = from
    self.to = to
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case from, to
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try WorkflowManifestValidation.rejectUnknownFields(decoder, allowed: CodingKeys.allCases)
    try self.init(
      from: container.decode(UUID.self, forKey: .from),
      to: container.decode(UUID.self, forKey: .to))
  }
}

public struct WorkflowManifest: Codable, Equatable, Sendable {
  public static let currentVersion = 1

  public let version: Int
  public let id: UUID
  public let name: String
  public let trigger: WorkflowTrigger
  public let nodes: [WorkflowNode]
  public let edges: [WorkflowEdge]
  public let inputSchema: [String: WorkflowInputField]
  public let variables: [String: String]
  public let permissions: Set<WorkflowPermission>
  public let timeoutSeconds: Double
  /// Decoding always creates a fresh review boundary, even for an identical re-import.
  public private(set) var importID: UUID?
  let executionOrder: [WorkflowNode]

  public init(
    version: Int = WorkflowManifest.currentVersion, id: UUID = UUID(), name: String,
    trigger: WorkflowTrigger = .manual, nodes: [WorkflowNode], edges: [WorkflowEdge] = [],
    inputSchema: [String: WorkflowInputField] = [:], variables: [String: String] = [:],
    permissions: Set<WorkflowPermission> = [],
    timeoutSeconds: Double = WorkflowLimits.maxTimeoutSeconds
  ) throws {
    guard version == Self.currentVersion else { throw WorkflowManifestError.unsupportedVersion }
    guard id != .zero else { throw WorkflowManifestError.invalidIdentifier }
    guard WorkflowManifestValidation.isSafeName(name) else {
      throw WorkflowManifestError.invalidName
    }
    guard !nodes.isEmpty, nodes.count <= WorkflowLimits.maxNodes else {
      throw nodes.isEmpty ? WorkflowManifestError.invalidEdge : WorkflowManifestError.tooManyNodes
    }
    guard edges.count <= WorkflowLimits.maxEdges else {
      throw WorkflowManifestError.tooManyEdges
    }
    guard inputSchema.count <= WorkflowLimits.maxInputFields else {
      throw WorkflowManifestError.tooManyInputFields
    }
    guard variables.count <= WorkflowLimits.maxVariables else {
      throw WorkflowManifestError.tooManyVariables
    }
    guard timeoutSeconds.isFinite, (0.1...WorkflowLimits.maxTimeoutSeconds).contains(timeoutSeconds)
    else { throw WorkflowManifestError.invalidTimeout }
    guard Set(nodes.map(\.id)).count == nodes.count else {
      throw WorkflowManifestError.duplicateNode
    }
    guard Set(edges).count == edges.count else {
      throw WorkflowManifestError.duplicateEdge
    }
    for (key, value) in variables {
      guard WorkflowManifestValidation.isSafeIdentifier(key),
        value.utf8.count <= WorkflowLimits.maxVariableBytes, !value.contains("\0")
      else { throw WorkflowManifestError.invalidVariable }
    }
    for (key, field) in inputSchema where key != field.name {
      throw WorkflowManifestError.invalidInputField
    }
    let nodeIDs = Set(nodes.map(\.id))
    for edge in edges where !nodeIDs.contains(edge.from) || !nodeIDs.contains(edge.to) {
      throw WorkflowManifestError.invalidEdge
    }
    executionOrder = try WorkflowManifestValidation.order(nodes: nodes, edges: edges)
    var gatewayID: UUID?
    var hasScript = false
    for node in nodes {
      if case .runScript(let script) = node.action {
        guard !script.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
          !script.source.contains("\0"), script.source.utf8.count <= WorkflowLimits.maxScriptBytes
        else { throw WorkflowManifestError.invalidManifest }
        hasScript = true
      }
      guard case .gateway(let profileID, let modelID, _) = node.action else { continue }
      guard gatewayID == nil else { throw WorkflowManifestError.multipleGatewayNodes }
      guard profileID != .zero, WorkflowManifestValidation.isSafeName(modelID) else {
        throw WorkflowManifestError.invalidIdentifier
      }
      guard permissions.contains(.gateway(profileID)) else {
        throw WorkflowManifestError.gatewayPermissionRequired(profileID)
      }
      gatewayID = profileID
    }
    guard hasScript == permissions.contains(.executeScript) else {
      throw WorkflowManifestError.unsupportedAction
    }
    for case .gateway(let id) in permissions where id != gatewayID {
      throw WorkflowManifestError.unsupportedAction
    }
    self.version = version
    self.id = id
    self.name = name
    self.trigger = trigger
    self.nodes = nodes
    self.edges = edges
    self.inputSchema = inputSchema
    self.variables = variables
    self.permissions = permissions
    self.timeoutSeconds = timeoutSeconds
    if hasScript, try JSONEncoder().encode(self).count > WorkflowLimits.maxManifestBytes {
      throw WorkflowManifestError.manifestTooLarge
    }
  }

  public static func decode(
    _ data: Data, availableGatewayProfileIDs: Set<UUID> = []
  ) throws -> WorkflowManifest {
    guard data.count <= WorkflowLimits.maxManifestBytes else {
      throw WorkflowManifestError.manifestTooLarge
    }
    let manifest: WorkflowManifest
    do {
      try CatalogJSONPreflight.validate(data, maximumBytes: WorkflowLimits.maxManifestBytes)
      manifest = try JSONDecoder().decode(Self.self, from: data)
    } catch let error as WorkflowManifestError {
      throw error
    } catch {
      throw WorkflowManifestError.invalidManifest
    }
    for permission in manifest.permissions {
      guard case .gateway(let profileID) = permission else { continue }
      guard availableGatewayProfileIDs.contains(profileID) else {
        throw WorkflowManifestError.missingGatewayProfile(profileID)
      }
    }
    return manifest
  }

  public var stableDigest: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    guard let data = try? encoder.encode(self) else { return "" }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(version, forKey: .version)
    try container.encode(id, forKey: .id)
    try container.encode(name, forKey: .name)
    try container.encode(trigger, forKey: .trigger)
    try container.encode(nodes, forKey: .nodes)
    try container.encode(edges, forKey: .edges)
    try container.encode(inputSchema, forKey: .inputSchema)
    try container.encode(variables, forKey: .variables)
    // Set iteration order varies between processes. Sort before hashing or exporting.
    let sortedPermissions = permissions.sorted { $0.sortKey < $1.sortKey }
    try container.encode(sortedPermissions, forKey: .permissions)
    try container.encode(timeoutSeconds, forKey: .timeoutSeconds)
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case version, id, name, trigger, nodes, edges, inputSchema, variables, permissions,
      timeoutSeconds
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    try WorkflowManifestValidation.rejectUnknownFields(decoder, allowed: CodingKeys.allCases)
    let version = try container.decode(Int.self, forKey: .version)
    guard version == Self.currentVersion else { throw WorkflowManifestError.unsupportedVersion }
    let permissions =
      try container.decodeIfPresent([WorkflowPermission].self, forKey: .permissions) ?? []
    guard Set(permissions).count == permissions.count else {
      throw WorkflowManifestError.invalidManifest
    }
    try self.init(
      version: version,
      id: container.decode(UUID.self, forKey: .id),
      name: container.decode(String.self, forKey: .name),
      trigger: container.decode(WorkflowTrigger.self, forKey: .trigger),
      nodes: container.decode([WorkflowNode].self, forKey: .nodes),
      edges: container.decode([WorkflowEdge].self, forKey: .edges),
      inputSchema: container.decodeIfPresent(
        [String: WorkflowInputField].self, forKey: .inputSchema)
        ?? [:],
      variables: container.decodeIfPresent([String: String].self, forKey: .variables) ?? [:],
      permissions: Set(permissions),
      timeoutSeconds: container.decodeIfPresent(Double.self, forKey: .timeoutSeconds)
        ?? WorkflowLimits.maxTimeoutSeconds)
    importID = UUID()
  }
}

public struct WorkflowManifestImporter: Sendable {
  public let availableGatewayProfileIDs: Set<UUID>

  public init(availableGatewayProfileIDs: Set<UUID> = []) {
    self.availableGatewayProfileIDs = availableGatewayProfileIDs
  }

  public enum Import: Sendable {
    case pendingReview(WorkflowManifest)
    case unsupportedVersion(Int, original: Data)
  }

  public func importManifest(_ data: Data) throws -> Import {
    do {
      return .pendingReview(
        try WorkflowManifest.decode(
          data, availableGatewayProfileIDs: availableGatewayProfileIDs))
    } catch WorkflowManifestError.unsupportedVersion {
      struct Header: Decodable { let version: Int }
      let header = try JSONDecoder().decode(Header.self, from: data)
      return .unsupportedVersion(header.version, original: data)
    }
  }
}

private enum WorkflowManifestValidation {
  static func isSafeIdentifier(_ value: String) -> Bool {
    guard (1...128).contains(value.utf8.count) else { return false }
    return value.utf8.allSatisfy {
      $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0) || (65...90).contains($0)
        || (97...122).contains($0)
    }
  }

  static func isSafeName(_ value: String) -> Bool {
    guard !value.isEmpty, value.utf8.count <= WorkflowLimits.maxNameBytes else { return false }
    return !value.contains("\0") && !value.unicodeScalars.contains { $0.value < 0x20 }
  }

  static func rejectUnknownFields<K: CodingKey>(
    _ decoder: Decoder, allowed: [K]
  ) throws {
    // An enum-keyed container silently drops unknown keys from allKeys.
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    let allowedNames = Set(allowed.map(\.stringValue))
    if let unknown = container.allKeys.map(\.stringValue).first(where: {
      !allowedNames.contains($0)
    }) {
      throw WorkflowManifestError.unknownField(unknown)
    }
  }

  static func order(nodes: [WorkflowNode], edges: [WorkflowEdge]) throws -> [WorkflowNode] {
    var remaining = nodes
    var ordered: [WorkflowNode] = []
    var visited = Set<UUID>()
    let inputs = Dictionary(grouping: edges, by: \.to)
    while !remaining.isEmpty {
      guard
        let next = remaining.firstIndex(where: { node in
          (inputs[node.id] ?? []).allSatisfy { visited.contains($0.from) }
        })
      else { throw WorkflowManifestError.cycle }
      let node = remaining.remove(at: next)
      ordered.append(node)
      visited.insert(node.id)
    }
    return ordered
  }
}

extension UUID {
  fileprivate static let zero = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
}
