import Darwin
import Foundation

public enum ProcessProtectionDecision: Equatable, Sendable {
  case allowed
  case refused(PortAuditReason)
}

/// Conservative, identity-based policy used before a generic TERM operation.
/// Display names and port numbers never make a process eligible.
public struct ProcessProtectionPolicy: Sendable {
  public let currentProcessID: Int32
  public let currentUserID: UInt32
  public let protectedPorts: Set<UInt16>

  public init(
    currentProcessID: Int32 = ProcessInfo.processInfo.processIdentifier,
    currentUserID: UInt32 = getuid(), protectedPorts: Set<UInt16> = []
  ) {
    self.currentProcessID = currentProcessID
    self.currentUserID = currentUserID
    self.protectedPorts = protectedPorts
  }

  func evaluate(
    pid: Int32, stamp: NativeIdentityStamp, sockets: [PortSocketObservation],
    protectedAncestorPIDs: Set<Int32> = []
  ) -> ProcessProtectionDecision {
    guard pid > 1, stamp.pid == pid else { return .refused(.protectedProcess) }
    guard pid != currentProcessID, !protectedAncestorPIDs.contains(pid) else {
      return .refused(.protectedProcess)
    }
    guard stamp.realUID == currentUserID, stamp.effectiveUID == currentUserID,
      stamp.realUID == stamp.effectiveUID
    else { return .refused(.permissionDenied) }
    guard stamp.startSeconds > 0, stamp.startMicroseconds < 1_000_000,
      PathResolver.isAbsoluteFileURL(stamp.executableURL),
      !stamp.executableURL.path.unicodeScalars.contains(
        where: CharacterSet.controlCharacters.contains),
      stamp.executableURL.path != "/"
    else { return .refused(.identityUnavailable) }
    guard !sockets.isEmpty,
      sockets.allSatisfy({
        $0.pid == pid && $0.uid == stamp.effectiveUID && $0.port > 0
          && !$0.address.isEmpty && !$0.fileDescriptor.isEmpty
          && !$0.processName.isEmpty
          && $0.identity.map { PortSocketObservation.sameInstance($0, stamp.identity()) } != false
      })
    else { return .refused(.identityUnavailable) }
    guard sockets.allSatisfy({ !protectedPorts.contains($0.port) })
    else { return .refused(.protectedProcess) }
    let path = stamp.executableURL.standardizedFileURL.path
    let protectedRoots = ["/System", "/usr/libexec", "/usr/sbin", "/sbin"]
    let protectedExecutables: Set<String> = [
      "/usr/bin/sudo", "/usr/bin/login", "/usr/bin/security", "/usr/bin/launchctl",
      "/usr/bin/ssh-agent",
    ]
    guard !protectedRoots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }),
      !protectedExecutables.contains(path),
      !["MacDevPilot", "DevPilotRunner", "MacDevPilotRunner"].contains(
        stamp.executableURL.lastPathComponent)
    else {
      return .refused(.protectedProcess)
    }
    return .allowed
  }
}
