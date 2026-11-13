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
  /// Fixed diagnostics only: never include command output, environment or service logs.
  public var message: String {
    let detail: String =
      switch self {
      case .invalidConfiguration: "启动配置无效，请检查工作目录及启动选项。"
      case .missingWorkingDirectory: "工作目录不存在或无法访问，请检查服务配置。"
      case .missingPatch: "启动补丁不存在或无法访问，请检查工作目录中的补丁文件。"
      case .missingTool: "启动工具不可用，请检查 tmux、pnpm 和 Node 的安装。"
      case .portInUse: "服务端口已被占用，未启动新服务；请刷新状态并检查占用进程。"
      case .sessionAlreadyExists: "同名会话已存在，未启动新服务；请刷新状态。"
      case .unsafeSession: "无法核验会话及服务进程的安全归属；服务可能已运行，请刷新状态后重新核验。"
      case .identityChanged: "会话或进程身份已变化，无法确认操作结果；请刷新状态后重新核验。"
      case .confirmationExpired: "停止确认已过期，请重新点击停止并确认。"
      case .busy: "已有服务操作进行中，请等待完成后刷新状态。"
      case .queryFailed: "无法完整读取会话或进程状态，请刷新后重试。"
      case .timedOut: "操作等待超时，服务可能仍在运行；请刷新状态后再操作。"
      case .cancelled: "操作已取消，请刷新查看当前服务状态。"
      case .startFailed: "启动命令未正常完成，请检查依赖与配置，并刷新服务状态。"
      case .stopIncomplete: "停止后仍有会话或监听进程，请刷新状态；未执行强制结束。"
      case .notRunning: "未找到可核验的运行服务，请刷新状态。"

      }
    return "[\(rawValue)] \(detail)"
  }
}

public enum DshOperationResult: Equatable, Sendable {
  case succeeded
  case failed(DshLifecycleError)
}

/// Submission to the controlled executor does not prove that tmux delivered C-c.
/// Preflight refusals are distinguishable from failures after command submission.
public struct DshStopSubmissionResult: Equatable, Sendable {
  public let result: DshOperationResult
  public let didSubmit: Bool

  public init(result: DshOperationResult, didSubmit: Bool) {
    self.result = result
    self.didSubmit = didSubmit
  }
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
  func stopForPorts(
    _ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration,
    beforeSubmit: @escaping @Sendable () async throws -> Void
  ) async -> DshStopSubmissionResult
}

extension DshLifecycleManaging {
  /// Existing conformers cannot silently bypass the Ports pre-submission guard.
  public func stopForPorts(
    _ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration,
    beforeSubmit: @escaping @Sendable () async throws -> Void
  ) async -> DshStopSubmissionResult {
    DshStopSubmissionResult(result: .failed(.unsafeSession), didSubmit: false)
  }
}
