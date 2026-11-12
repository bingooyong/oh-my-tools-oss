import CryptoKit
import Foundation

/// Display data backed by a private, expiring record held by its action controller.
/// A PID or a modified copy of this value never grants signal authority.
public struct PortActionConfirmation: Equatable, Sendable, Identifiable {
  public let id: UUID
  public let action: PortAuditAction
  public let pid: Int32
  public let processName: String
  public let executableURL: URL
  public let sockets: [PortSocketObservation]
  public let expiresAt: Date
  public let serviceName: String?
  public let workingDirectory: URL?
  public var ports: [UInt16] { Set(sockets.map(\.port)).sorted() }

  init(
    id: UUID, action: PortAuditAction, pid: Int32, processName: String,
    executableURL: URL, sockets: [PortSocketObservation], expiresAt: Date,
    serviceName: String? = nil, workingDirectory: URL? = nil
  ) {
    self.id = id
    self.action = action
    self.pid = pid
    self.processName = processName
    self.executableURL = executableURL
    self.sockets = sockets
    self.expiresAt = expiresAt
    self.serviceName = serviceName
    self.workingDirectory = workingDirectory
  }
}

public struct PortActionResult: Equatable, Sendable {
  public let outcome: PortAuditOutcome
  public let reason: PortAuditReason
  public let didAct: Bool
  public let auditWriteFailed: Bool

  public init(
    outcome: PortAuditOutcome, reason: PortAuditReason, didAct: Bool,
    auditWriteFailed: Bool = false
  ) {
    self.outcome = outcome
    self.reason = reason
    self.didAct = didAct
    self.auditWriteFailed = auditWriteFailed
  }

  public var message: String {
    if auditWriteFailed && didAct { return "请求已提交，但结果审计写入失败；请刷新状态。" }
    if auditWriteFailed { return "未执行动作，审计写入失败。" }
    return PortActionError(reason: reason).message
  }
}

public struct PortActionError: Error, Equatable, Sendable {
  public let reason: PortAuditReason
  public init(reason: PortAuditReason) { self.reason = reason }

  public var message: String {
    switch reason {
    case .policyDisabled: "普通进程结束功能尚未开启，请在端口设置中启用。"
    case .policyChanged: "端口设置已更改，请重新检查并确认。"
    case .identityUnavailable: "无法核验进程身份，已保留原进程。"
    case .identityChanged: "进程身份已变化，请重新选择目标。"
    case .socketsChanged: "进程的监听端口已变化，请重新确认影响范围。"
    case .associationChanged: "服务归属已变化，请重新检查服务状态。"
    case .protectedProcess: "此进程受保护，请使用对应服务的控制入口。"
    case .permissionDenied: "当前用户没有操作此进程的权限。"
    case .expired: "确认已过期，请重新确认。"
    case .invalidProof: "确认已失效或已使用，请重新确认。"
    case .cancelled: "操作已取消。"
    case .unsupportedCapability: "当前系统未提供已验证的身份绑定强制结束能力。"
    case .auditUnavailable: "无法写入操作审计，未执行动作。"
    case .targetExited: "原进程已退出，当前可见范围未发现原监听端点。"
    case .listenersReleased: "当前可见范围未发现原监听端点，原进程仍在运行。"
    case .reoccupied: "原监听端点仍被占用或已被其他进程重新占用。"
    case .stillRunning: "进程仍在运行并监听，未强制结束。"
    case .queryFailed, .unverified: "无法确认操作后的状态，请重新刷新。"
    case .signalFailed: "未能发送结束请求，请重新检查进程状态。"
    case .serviceFailed: "服务停止未完成，请检查服务状态。"
    case .timedOut: "等待超时，请重新刷新状态。"
    case .busy: "已有操作或确认正在进行，请稍后再试。"
    case .invalidRequest: "无法处理此操作请求。"
    case .confirmed: "已确认操作。"
    }
  }
}

public protocol PortTerminating: Sendable {
  func prepare(pid: Int32) async throws -> PortActionConfirmation
  func confirm(_ confirmation: PortActionConfirmation) async -> PortActionResult
  func cancel(_ confirmation: PortActionConfirmation) async
}

enum PortActionDigest {
  static func identity(_ stamp: NativeIdentityStamp) -> String {
    let fields = [
      String(stamp.pid), String(stamp.realUID), String(stamp.effectiveUID),
      String(stamp.startSeconds), String(stamp.startMicroseconds), stamp.executableURL.path,
    ]
    var data = Data()
    for field in fields {
      data.append(contentsOf: "\(field.utf8.count):".utf8)
      data.append(contentsOf: field.utf8)
    }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}
