import Foundation

public enum ConfigurationValidator {
  public static func validate(_ configuration: DevPilotConfiguration) throws {
    guard configuration.schemaVersion == 1 else {
      throw ConfigurationError.unsupportedSchemaVersion
    }
    try validate(configuration.settings)
    try validate(configuration.toolPaths)

    var serviceIDs = Set<String>()
    var identities = Set<String>()
    for service in configuration.services {
      try validateIdentifier(service.id)
      guard serviceIDs.insert(service.id).inserted else {
        throw ConfigurationError.duplicateServiceID
      }
      try validate(service.config)
      let identity = serviceIdentity(for: service)
      guard identities.insert(identity).inserted else {
        throw ConfigurationError.duplicateServiceIdentity
      }
    }
  }

  private static func validate(_ settings: GlobalSettings) throws {
    guard (5...60).contains(settings.refreshSeconds),
      (1...16_777_216).contains(settings.maxOperationOutputBytes),
      (1...60).contains(settings.portStopGraceSeconds)
    else { throw ConfigurationError.invalidValue }
    guard settings.requireConfirmationForTerminate else { throw ConfigurationError.safetyInvariant }
  }

  private static func validate(_ paths: ToolPaths) throws {
    for path in [paths.colima, paths.tmux, paths.pnpm] {
      if path != "auto" { try validateToolPath(path) }
    }
  }

  private static func validate(_ configuration: ServiceConfiguration) throws {
    switch configuration {
    case .colima(let colima):
      try validateIdentifier(colima.profile)
    case .tmuxProcess(let tmux):
      try validateTmux(tmux)
    }
  }

  private static func validateTmux(_ configuration: TmuxProcessConfiguration) throws {
    try validateSessionName(configuration.tmuxSession)
    try validatePath(configuration.workingDirectory, allowWorkingDirectoryToken: false)
    try validateExecutable(configuration.executable)
    try validatePath(configuration.logFile, allowWorkingDirectoryToken: true)
    guard configuration.arguments.count <= 128,
      configuration.unsetEnvironment.count <= 64,
      configuration.environment.count <= 64,
      configuration.expectedPorts.count <= 32
    else { throw ConfigurationError.invalidValue }
    for argument in configuration.arguments { try validateArgument(argument) }
    for name in configuration.unsetEnvironment { try validateEnvironmentName(name) }
    for (name, value) in configuration.environment {
      try validateEnvironmentName(name)
      guard value.utf8.count <= 4_096, !value.contains("\u{0000}") else {
        throw ConfigurationError.invalidValue
      }
    }
    guard Set(configuration.unsetEnvironment).isDisjoint(with: Set(configuration.environment.keys))
    else {
      throw ConfigurationError.invalidValue
    }
    guard Set(configuration.expectedPorts).count == configuration.expectedPorts.count,
      configuration.expectedPorts.allSatisfy({ (1...65_535).contains($0) })
    else { throw ConfigurationError.invalidValue }
    guard configuration.safety.requireManagedOwnershipForStop,
      configuration.safety.rejectExternalPortOccupant
    else { throw ConfigurationError.safetyInvariant }
    try validateHealth(configuration.health)
  }

  private static func validateHealth(_ health: HTTPHealthConfiguration) throws {
    guard health.type == "http",
      (1...600).contains(health.startupTimeoutSeconds),
      (1...60).contains(health.probeIntervalSeconds),
      !health.allowedStatusRanges.isEmpty,
      health.allowedStatusRanges.count <= 16
    else { throw ConfigurationError.invalidValue }
    for range in health.allowedStatusRanges { try validateStatusRange(range) }
    _ = try LoopbackURLPolicy.validate(health.url)
  }

  private static func validateStatusRange(_ value: String) throws {
    let components = value.split(separator: "-", omittingEmptySubsequences: false)
    guard components.count == 2,
      let lower = Int(components[0]), let upper = Int(components[1]),
      (100...599).contains(lower), (100...599).contains(upper), lower <= upper
    else { throw ConfigurationError.invalidValue }
  }

  private static func validateIdentifier(_ value: String) throws {
    guard (1...128).contains(value.utf8.count), isASCIISafeIdentifier(value)
    else { throw ConfigurationError.invalidValue }
  }

  private static func validateSessionName(_ value: String) throws {
    guard (1...128).contains(value.utf8.count), isASCIISafeIdentifier(value) else {
      throw ConfigurationError.invalidValue
    }
  }

  private static func validateEnvironmentName(_ value: String) throws {
    guard (1...128).contains(value.utf8.count),
      let first = value.utf8.first,
      first == 95 || (65...90).contains(first) || (97...122).contains(first),
      value.utf8.allSatisfy({
        $0 == 95 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
      })
    else { throw ConfigurationError.invalidValue }
  }

  private static func validateExecutable(_ value: String) throws {
    guard (1...1_024).contains(value.utf8.count), !value.contains("\u{0000}") else {
      throw ConfigurationError.invalidValue
    }
    try validateTokenUse(value, allowHomeToken: false, allowWorkingDirectoryToken: false)
  }

  private static func validateToolPath(_ value: String) throws {
    guard value.hasPrefix("/") else { throw ConfigurationError.invalidValue }
    try validatePath(value, allowWorkingDirectoryToken: false)
  }

  private static func validatePath(_ value: String, allowWorkingDirectoryToken: Bool) throws {
    guard (1...4_096).contains(value.utf8.count), !value.contains("\u{0000}") else {
      throw ConfigurationError.invalidValue
    }
    try validateTokenUse(
      value, allowHomeToken: true, allowWorkingDirectoryToken: allowWorkingDirectoryToken)
    guard
      value.hasPrefix("/") || value.hasPrefix("${HOME}/")
        || (allowWorkingDirectoryToken && value.hasPrefix("${workingDirectory}/"))
    else { throw ConfigurationError.invalidValue }
  }

  private static func validateArgument(_ value: String) throws {
    guard value.utf8.count <= 4_096, !value.contains("\u{0000}") else {
      throw ConfigurationError.invalidValue
    }
    try validateTokenUse(value, allowHomeToken: true, allowWorkingDirectoryToken: true)
  }

  private static func validateTokenUse(
    _ value: String, allowHomeToken: Bool, allowWorkingDirectoryToken: Bool
  ) throws {
    guard value.contains("${") else { return }
    let approvedPrefix: String?
    if allowHomeToken, value.hasPrefix("${HOME}/") {
      approvedPrefix = "${HOME}/"
    } else if allowWorkingDirectoryToken, value.hasPrefix("${workingDirectory}/") {
      approvedPrefix = "${workingDirectory}/"
    } else {
      approvedPrefix = nil
    }
    guard let approvedPrefix,
      !value.dropFirst(approvedPrefix.count).contains("${")
    else { throw ConfigurationError.invalidToken }
  }

  private static func isASCIISafeIdentifier(_ value: String) -> Bool {
    value.utf8.allSatisfy { byte in
      byte == 45 || byte == 46 || byte == 95 || (48...57).contains(byte) || (65...90).contains(byte)
        || (97...122).contains(byte)
    }
  }

  private static func serviceIdentity(for service: ServiceDefinition) -> String {
    switch service.config {
    case .colima(let configuration): "colima:\(configuration.profile)"
    case .tmuxProcess(let configuration): "tmux:\(configuration.tmuxSession)"
    }
  }
}

public enum LoopbackURLPolicy {
  public static func validate(_ raw: String) throws -> URL {
    guard raw.utf8.count <= 2_048,
      let components = URLComponents(string: raw),
      let scheme = components.scheme?.lowercased(),
      ["http", "https"].contains(scheme),
      components.user == nil, components.password == nil,
      components.query == nil, components.fragment == nil,
      let host = components.host?.lowercased(),
      let encodedHost = components.percentEncodedHost,
      !encodedHost.contains("%"),
      isLoopbackHost(host),
      components.port.map({ (1...65_535).contains($0) }) ?? true,
      let url = components.url
    else { throw ConfigurationError.invalidLoopbackURL }
    return url
  }

  private static func isLoopbackHost(_ host: String) -> Bool {
    let normalizedHost = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    if normalizedHost == "localhost" || normalizedHost == "::1" { return true }
    let octets = normalizedHost.split(separator: ".", omittingEmptySubsequences: false)
    guard octets.count == 4, octets[0] == "127" else { return false }
    return octets.dropFirst().allSatisfy { component in
      guard !component.isEmpty, component.count <= 3, let value = Int(component) else {
        return false
      }
      return (0...255).contains(value) && String(value) == component
    }
  }
}
