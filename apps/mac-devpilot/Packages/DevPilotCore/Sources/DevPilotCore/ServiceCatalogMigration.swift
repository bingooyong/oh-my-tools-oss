import Foundation

public struct ServiceCatalogMigrationPlan: Sendable {
  public let configuration: DevPilotConfiguration
  public let preferences: [String: ServiceCatalogPreferences]
}

public enum ServiceCatalogMigration {
  /// Pure conversion. No file, UserDefaults, tool discovery or lifecycle work occurs here.
  /// Invalid legacy execution fields fail instead of silently choosing another directory.
  public static func makePlan(legacy: MaintenancePreferences) throws -> ServiceCatalogMigrationPlan
  {
    _ = try DshLaunchConfiguration(
      workingDirectory: legacy.dshWorkingDirectory, skipBuild: legacy.dshSkipBuild)
    let colima = ServiceCatalogRecipes.colima()
    let dsh = ServiceCatalogRecipes.dsh(
      workingDirectory: legacy.dshWorkingDirectory, skipBuild: legacy.dshSkipBuild)
    let configuration = DevPilotConfiguration(
      schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: [colima, dsh])
    _ = try ConfigSnapshot(configuration: configuration)
    return ServiceCatalogMigrationPlan(
      configuration: configuration,
      preferences: [
        colima.id: ServiceCatalogPreferences(
          visible: legacy.showColima, autoStart: legacy.autoStartColima, sortIndex: 0),
        dsh.id: ServiceCatalogPreferences(
          visible: legacy.showDsh, autoStart: legacy.autoStartDsh, sortIndex: 1),
      ])
  }
}

/// Persistent local approval covers executable semantics; cosmetic edits are not new commands.
/// Runtime launch authorization still binds the complete immutable ConfigSnapshot digest.
public enum ServiceExecutionDigest {
  public static func make(service: ServiceDefinition, toolPaths: ToolPaths) throws
    -> ConfigurationDigest
  {
    struct Payload: Encodable {
      let serviceID: String
      let configuration: ServiceConfiguration
      let toolPaths: ToolPaths
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    let data = try encoder.encode(
      Payload(serviceID: service.id, configuration: service.config, toolPaths: toolPaths))
    return ConfigurationDigest(rawValue: CatalogStorageValidation.digest(data))
  }
}
