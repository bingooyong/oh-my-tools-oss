import Foundation

/// The only editable inputs to the fixed dsh launch template.
public struct DshLaunchConfiguration: Equatable, Sendable {
  public let workingDirectory: URL
  public let skipBuild: Bool

  public init(workingDirectory: String, skipBuild: Bool = true) throws {
    guard workingDirectory.hasPrefix("/"), Self.safeOperand(workingDirectory) else {
      throw DshLifecycleError.invalidConfiguration
    }
    let directory = URL(fileURLWithPath: workingDirectory, isDirectory: true).standardizedFileURL
    guard PathResolver.isAbsoluteFileURL(directory), Self.safeOperand(directory.path) else {
      throw DshLifecycleError.invalidConfiguration
    }
    self.workingDirectory = directory
    self.skipBuild = skipBuild
  }

  /// tmux parses its own command and format syntax even when no shell is involved.
  static func safeOperand(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 4_096 && !value.contains(";")
      && !value.contains("#{") && !value.contains("#(") && !value.contains("${")
      && !value.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
  }
}

public enum DshLifecycleError: String, Error, Equatable, Sendable {
  case invalidConfiguration, missingWorkingDirectory, missingPatch, missingTool
  case portInUse, sessionAlreadyExists, unsafeSession, identityChanged
  case confirmationExpired, busy, queryFailed, timedOut, cancelled
  case startFailed, stopIncomplete, notRunning
}

public enum DshOperationResult: Equatable, Sendable {
  case succeeded
  case failed(DshLifecycleError)
}

/// Display-only confirmation data. The controller privately retains the complete proof.
public struct DshStopConfirmation: Identifiable, Equatable, Sendable {
  public let id: UUID
  public let sessionName: String
  public let workingDirectory: String
  public let listenerPIDs: [Int32]
  public let expiresAt: Date

  public init(
    id: UUID = UUID(), sessionName: String, workingDirectory: String,
    listenerPIDs: [Int32], expiresAt: Date
  ) {
    self.id = id
    self.sessionName = sessionName
    self.workingDirectory = workingDirectory
    self.listenerPIDs = listenerPIDs
    self.expiresAt = expiresAt
  }
}

public protocol DshLifecycleManaging: Sendable {
  func start(configuration: DshLaunchConfiguration) async -> DshOperationResult
  func prepareStop(configuration: DshLaunchConfiguration) async throws -> DshStopConfirmation
  func stop(_ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration) async
    -> DshOperationResult
}
