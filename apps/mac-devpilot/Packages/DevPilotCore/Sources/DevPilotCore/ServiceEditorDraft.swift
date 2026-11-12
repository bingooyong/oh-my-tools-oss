import Foundation

public struct ServiceKeyValueDraft: Equatable, Sendable {
  public var key: String
  public var value: String

  public init(key: String, value: String) {
    self.key = key
    self.value = value
  }
}

public enum ServiceFieldValue: Equatable, Sendable {
  case text(String)
  case boolean(Bool)
  case integer(Int)
  case stringList([String])
  case ports([Int])
  case keyValueList([ServiceKeyValueDraft])
}

public enum ServiceEditorError: Error, Equatable, Sendable {
  case invalidField(ServiceFieldID)
  case readOnlyField(ServiceFieldID)
  case duplicateEnvironmentKey
  case invalidDisplayName
  case copyIdentityUnavailable
}

/// An editable value snapshot. It performs no filesystem or service operations.
public struct ServiceEditorDraft: Equatable, Sendable {
  public let id: String
  public let kind: ServiceKind
  public var name: String
  public var enabled: Bool
  public var values: [ServiceFieldID: ServiceFieldValue]

  public init(service: ServiceDefinition) {
    id = service.id
    kind = service.kind
    name = service.name
    enabled = service.enabled
    switch service.config {
    case .colima(let configuration):
      values = [.profile: .text(configuration.profile)]
    case .tmuxProcess(let configuration):
      values = [
        .tmuxSession: .text(configuration.tmuxSession),
        .workingDirectory: .text(configuration.workingDirectory),
        .executable: .text(configuration.executable),
        .arguments: .stringList(configuration.arguments),
        .unsetEnvironment: .stringList(configuration.unsetEnvironment),
        .environment: .keyValueList(
          configuration.environment.keys.sorted().map {
            ServiceKeyValueDraft(key: $0, value: configuration.environment[$0] ?? "")
          }),
        .logFile: .text(configuration.logFile),
        .expectedPorts: .ports(configuration.expectedPorts),
        .healthURL: .text(configuration.health.url),
        .healthStatusRanges: .stringList(configuration.health.allowedStatusRanges),
        .startupTimeoutSeconds: .integer(configuration.health.startupTimeoutSeconds),
        .probeIntervalSeconds: .integer(configuration.health.probeIntervalSeconds),
        .requireManagedOwnershipForStop: .boolean(
          configuration.safety.requireManagedOwnershipForStop),
        .rejectExternalPortOccupant: .boolean(configuration.safety.rejectExternalPortOccupant),
      ]
    }
  }

  public var descriptor: ServiceEditorDescriptor {
    // A malformed draft keeps the generic field list, not a guessed recipe.
    guard let definition = try? uncheckedDefinition() else {
      return ServiceEditorDescriptor.forKind(kind)
    }
    return ServiceEditorDescriptor.forService(definition)
  }

  public func value(for field: ServiceFieldID) -> ServiceFieldValue? {
    switch field {
    case .id: return .text(id)
    case .name: return .text(name)
    case .enabled: return .boolean(enabled)
    case .skipBuild:
      guard hasDshArguments, case .stringList(let arguments) = values[.arguments] else {
        return nil
      }
      return .boolean(arguments.contains("--skip-build"))
    default: return values[field]
    }
  }

  public mutating func setValue(_ value: ServiceFieldValue, for field: ServiceFieldID) throws {
    guard let descriptor = descriptor.fields.first(where: { $0.id == field }) else {
      throw ServiceEditorError.invalidField(field)
    }
    guard !descriptor.readOnly else { throw ServiceEditorError.readOnlyField(field) }
    guard Self.accepts(value, control: descriptor.control) else {
      throw ServiceEditorError.invalidField(field)
    }
    switch (field, value) {
    case (.name, .text(let name)): self.name = name
    case (.enabled, .boolean(let enabled)): self.enabled = enabled
    case (.skipBuild, .boolean(let skipBuild)):
      guard hasDshArguments else { throw ServiceEditorError.invalidField(field) }
      values[.arguments] = .stringList(ServiceCatalogRecipes.dshArguments(skipBuild: skipBuild))
    default: values[field] = value
    }
  }

  /// Validate in the complete document so duplicate IDs or runtime identities are rejected.
  public func definition(in configuration: DevPilotConfiguration) throws -> ServiceDefinition {
    let definition = try uncheckedDefinition()
    var services = configuration.services
    if let index = services.firstIndex(where: { $0.id == id }) {
      services[index] = definition
    } else {
      services.append(definition)
    }
    _ = try ConfigSnapshot(
      configuration: DevPilotConfiguration(
        schemaVersion: configuration.schemaVersion, settings: configuration.settings,
        toolPaths: configuration.toolPaths, services: services))
    return definition
  }

  /// Copies are disabled and use a new ID/runtime identity. UI preferences are not copied here.
  public func duplicated(existingServices: [ServiceDefinition], identifier: UUID = UUID()) throws
    -> Self
  {
    let source = try uncheckedDefinition()
    let suffix = identifier.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
    let serviceIDs = Set(existingServices.map(\.id))
    let identities = Set(existingServices.map(Self.runtimeIdentity))
    for attempt in 0..<1_000 {
      let ending = "-copy-\(suffix.prefix(8))" + (attempt == 0 ? "" : "-\(attempt)")
      let copiedID = String(id.prefix(128 - ending.utf8.count)) + ending
      let config: ServiceConfiguration
      switch source.config {
      case .colima(let original):
        config = .colima(
          ColimaConfiguration(profile: String(original.profile.prefix(80)) + ending))
      case .tmuxProcess(let original):
        config = .tmuxProcess(
          TmuxProcessConfiguration(
            tmuxSession: String(original.tmuxSession.prefix(80)) + ending,
            workingDirectory: original.workingDirectory, executable: original.executable,
            arguments: original.arguments, unsetEnvironment: original.unsetEnvironment,
            environment: original.environment,
            logFile: "${workingDirectory}/tmp/\(copiedID).log",
            expectedPorts: original.expectedPorts, health: original.health, safety: original.safety)
        )
      }
      let candidate = ServiceDefinition(
        id: copiedID, name: String(name.prefix(248)) + " 副本", enabled: false, config: config)
      guard !serviceIDs.contains(candidate.id),
        !identities.contains(Self.runtimeIdentity(candidate))
      else { continue }
      let draft = Self(service: candidate)
      _ = try draft.definition(
        in: DevPilotConfiguration(
          schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(),
          services: existingServices))
      return draft
    }
    throw ServiceEditorError.copyIdentityUnavailable
  }

  private var hasDshArguments: Bool {
    guard case .text(let executable) = values[.executable],
      case .stringList(let arguments) = values[.arguments]
    else { return false }
    return ServiceCatalogRecipes.hasDshArguments(executable: executable, arguments: arguments)
  }

  private func uncheckedDefinition() throws -> ServiceDefinition {
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      name.utf8.count <= 1_024,
      !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { throw ServiceEditorError.invalidDisplayName }
    let fields = ServiceEditorDescriptor.forKind(kind).fields
    let expected = Set(fields.map(\.id)).subtracting([.id, .name, .enabled])
    if let unexpected = values.keys.first(where: { !expected.contains($0) }) {
      throw ServiceEditorError.invalidField(unexpected)
    }
    let config: ServiceConfiguration
    switch kind {
    case .colima:
      config = .colima(ColimaConfiguration(profile: try text(.profile)))
    case .tmuxProcess:
      config = .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: try text(.tmuxSession), workingDirectory: try text(.workingDirectory),
          executable: try text(.executable), arguments: try strings(.arguments),
          unsetEnvironment: try strings(.unsetEnvironment), environment: try environment(),
          logFile: try text(.logFile), expectedPorts: try ports(),
          health: HTTPHealthConfiguration(
            url: try text(.healthURL), allowedStatusRanges: try strings(.healthStatusRanges),
            startupTimeoutSeconds: try integer(.startupTimeoutSeconds),
            probeIntervalSeconds: try integer(.probeIntervalSeconds)),
          safety: ServiceSafety(
            requireManagedOwnershipForStop: try boolean(.requireManagedOwnershipForStop),
            rejectExternalPortOccupant: try boolean(.rejectExternalPortOccupant))))
    }
    return ServiceDefinition(id: id, name: name, enabled: enabled, config: config)
  }

  private func text(_ id: ServiceFieldID) throws -> String {
    guard case .text(let value) = values[id] else { throw ServiceEditorError.invalidField(id) }
    return value
  }

  private func strings(_ id: ServiceFieldID) throws -> [String] {
    guard case .stringList(let value) = values[id] else {
      throw ServiceEditorError.invalidField(id)
    }
    return value
  }

  private func integer(_ id: ServiceFieldID) throws -> Int {
    guard case .integer(let value) = values[id] else { throw ServiceEditorError.invalidField(id) }
    return value
  }

  private func boolean(_ id: ServiceFieldID) throws -> Bool {
    guard case .boolean(let value) = values[id] else { throw ServiceEditorError.invalidField(id) }
    return value
  }

  private func ports() throws -> [Int] {
    guard case .ports(let value) = values[.expectedPorts] else {
      throw ServiceEditorError.invalidField(.expectedPorts)
    }
    return value
  }

  private func environment() throws -> [String: String] {
    guard case .keyValueList(let rows) = values[.environment] else {
      throw ServiceEditorError.invalidField(.environment)
    }
    var values: [String: String] = [:]
    for row in rows {
      guard values.updateValue(row.value, forKey: row.key) == nil else {
        throw ServiceEditorError.duplicateEnvironmentKey
      }
    }
    return values
  }

  private static func accepts(_ value: ServiceFieldValue, control: ServiceFieldControl) -> Bool {
    switch (control, value) {
    case (.text, .text), (.path, .text), (.loopbackURL, .text), (.toggle, .boolean),
      (.integer, .integer), (.stringList, .stringList), (.ports, .ports),
      (.keyValueList, .keyValueList):
      true
    default: false
    }
  }

  private static func runtimeIdentity(_ service: ServiceDefinition) -> String {
    switch service.config {
    case .colima(let configuration): "colima:\(configuration.profile)"
    case .tmuxProcess(let configuration): "tmux:\(configuration.tmuxSession)"
    }
  }
}
