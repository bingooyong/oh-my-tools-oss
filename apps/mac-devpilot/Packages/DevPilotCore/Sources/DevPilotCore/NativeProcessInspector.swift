import Darwin
import Foundation

/// Exact OS observations used for a short-lived terminal-interruption proof.
/// No argv, environment or terminal output is collected.
struct DshProcessRecord: Hashable, Sendable {
  let pid: Int32
  let parentPID: Int32
  let uid: UInt32
  let startSeconds: UInt64
  let startMicroseconds: UInt64
  let processGroup: Int32
  let foregroundGroup: Int32
  let terminal: UInt32
  let executable: URL
  let workingDirectory: URL
}

/// A single-process native read observed a same-birth state transition (for example,
/// execve or terminal/process-group setup) between its before and after checks.
/// Strict paths (such as Stop) fail closed as `.identityChanged`; startup readiness
/// may retry or reacquire a complete consistent snapshot within its deadline.
struct DshTransientProcessTransition: Error, Equatable, Sendable {
  let pid: Int32
  let parentPID: Int32
  let uid: UInt32
  let startSeconds: UInt64
  let startMicroseconds: UInt64
  let reason: String
}

protocol DshProcessInspecting: Sendable {
  func record(for pid: Int32) throws -> DshProcessRecord
  func recordForStart(for pid: Int32) throws -> DshProcessRecord
  func members(of processGroup: Int32) throws -> [Int32]
  func hasExited(_ record: DshProcessRecord) -> Bool
}

extension DshProcessInspecting {
  func recordForStart(for pid: Int32) throws -> DshProcessRecord {
    try record(for: pid)
  }
}

/// Classifies native read failure without treating missing visibility as proof of exit.
struct DshNativeInspectionFailure: Error, Equatable, Sendable {
  enum Kind: Sendable { case exited, permissionDenied, workingDirectoryUnavailable, unavailable }
  let kind: Kind

  init(_ error: any Error) {
    switch error as? ProcessDetailsIssue {
    case .exited: kind = .exited
    case .permissionDenied: kind = .permissionDenied
    case .workingDirectoryUnavailable: kind = .workingDirectoryUnavailable
    default: kind = .unavailable
    }
  }
}

/// This inspector does not signal processes. A missing or changing identity fails closed.
struct NativeProcessInspector: DshProcessInspecting {
  func record(for pid: Int32) throws -> DshProcessRecord {
    try readRecord(for: pid, allowTransientTransition: false)
  }

  func recordForStart(for pid: Int32) throws -> DshProcessRecord {
    try readRecord(for: pid, allowTransientTransition: true)
  }

  private func readRecord(for pid: Int32, allowTransientTransition: Bool) throws -> DshProcessRecord
  {
    guard pid > 1 else { throw DshLifecycleError.unsafeSession }
    do {
      let before = try NativeProcessReader.bsdInfo(pid)
      let executable = try NativeProcessReader.executableURL(pid)
      let directory = try NativeProcessReader.workingDirectoryURL(pid)
      // General display accepts ordinary filesystem paths. The dsh terminal
      // proof still requires its stricter operand grammar and a complete cwd.
      guard before.realUID == before.uid,
        DshLaunchConfiguration.safeOperand(executable.path),
        DshLaunchConfiguration.safeOperand(directory.path)
      else { throw DshLifecycleError.unsafeSession }
      let after = try NativeProcessReader.bsdInfo(pid)
      let afterExecutable = try NativeProcessReader.executableURL(pid)
      guard before == after, afterExecutable == executable else {
        if allowTransientTransition,
          before.parent == after.parent,
          before.uid == after.uid,
          before.realUID == after.realUID,
          before.seconds == after.seconds,
          before.microseconds == after.microseconds
        {
          let reason: String
          if afterExecutable != executable {
            reason = "executableChanged"
          } else if before.terminal != after.terminal {
            reason = "terminalChanged"
          } else if before.foreground != after.foreground {
            reason = "foregroundGroupChanged"
          } else if before.group != after.group {
            reason = "processGroupChanged"
          } else {
            reason = "bsdStateChanged"
          }
          throw DshTransientProcessTransition(
            pid: pid, parentPID: before.parent, uid: before.uid,
            startSeconds: before.seconds, startMicroseconds: before.microseconds,
            reason: reason)
        }
        throw DshLifecycleError.identityChanged
      }
      return DshProcessRecord(
        pid: pid, parentPID: before.parent, uid: before.uid,
        startSeconds: before.seconds, startMicroseconds: before.microseconds,
        processGroup: before.group, foregroundGroup: before.foreground, terminal: before.terminal,
        executable: executable, workingDirectory: directory)
    } catch let error as DshLifecycleError {
      throw error
    } catch let error as DshTransientProcessTransition {
      throw error
    } catch {
      throw DshNativeInspectionFailure(error)
    }
  }

  /// A failed metadata read alone is not evidence of exit. Never signal or guess from visibility.
  func hasExited(_ record: DshProcessRecord) -> Bool {
    guard record.pid > 1 else { return false }
    var info = proc_bsdinfo()
    errno = 0
    let count = proc_pidinfo(
      record.pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
    if count == 0 { return errno == ESRCH }
    guard count == MemoryLayout<proc_bsdinfo>.size else { return false }
    return info.pbi_pid == UInt32(record.pid) && info.pbi_uid == record.uid
      && info.pbi_ruid == record.uid && info.pbi_start_tvsec == record.startSeconds
      && info.pbi_start_tvusec == record.startMicroseconds && info.pbi_status == SZOMB
  }

  func members(of processGroup: Int32) throws -> [Int32] {
    guard processGroup > 1 else { throw DshLifecycleError.unsafeSession }
    // An oversized process group is unsuitable for a bounded confirmation.
    var pids = [Int32](repeating: 0, count: 257)
    let bytes = pids.withUnsafeMutableBytes {
      proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(processGroup), $0.baseAddress, Int32($0.count))
    }
    guard bytes > 0, bytes % Int32(MemoryLayout<Int32>.size) == 0,
      bytes < pids.count * MemoryLayout<Int32>.size
    else { throw DshLifecycleError.unsafeSession }
    let result = Array(pids.prefix(Int(bytes) / MemoryLayout<Int32>.size))
    guard result.allSatisfy({ $0 > 1 }), Set(result).count == result.count else {
      throw DshLifecycleError.unsafeSession
    }
    return result.sorted()
  }

}

/// Supported libproc mechanics shared by general metadata and the stricter dsh inspector.
/// This boundary never reads argv, environment, terminal contents or sends a signal.
enum NativeProcessReader {
  struct BSDStamp: Equatable, Sendable {
    let parent: Int32
    let uid: UInt32
    let realUID: UInt32
    let seconds: UInt64
    let microseconds: UInt64
    let group: Int32
    let foreground: Int32
    let terminal: UInt32
  }

  static func bsdInfo(_ pid: Int32) throws -> BSDStamp {
    guard pid > 0 else { throw ProcessDetailsIssue.invalidPID }
    var info = proc_bsdinfo()
    errno = 0
    guard
      proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        == MemoryLayout<proc_bsdinfo>.size
    else { throw failure(errno) }
    guard info.pbi_pid == UInt32(pid), info.pbi_start_tvsec > 0,
      info.pbi_start_tvusec < 1_000_000,
      let parent = Int32(exactly: info.pbi_ppid), let group = Int32(exactly: info.pbi_pgid)
    else { throw ProcessDetailsIssue.unavailable }
    return BSDStamp(
      parent: parent, uid: info.pbi_uid, realUID: info.pbi_ruid, seconds: info.pbi_start_tvsec,
      microseconds: info.pbi_start_tvusec, group: group,
      foreground: Int32(bitPattern: info.e_tpgid), terminal: info.e_tdev)
  }

  static func executableURL(_ pid: Int32) throws -> URL {
    guard pid > 0 else { throw ProcessDetailsIssue.invalidPID }
    // Public PROC_PIDPATHINFO_MAXSIZE is a C macro expression (4 * MAXPATHLEN).
    var bytes = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
    errno = 0
    let count = bytes.withUnsafeMutableBytes {
      proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
    }
    guard count > 0 else { throw failure(errno) }
    guard let path = absolutePath(bytes) else { throw ProcessDetailsIssue.unavailable }
    return path
  }

  static func workingDirectoryURL(_ pid: Int32) throws -> URL {
    guard pid > 0 else { throw ProcessDetailsIssue.invalidPID }
    var vnode = proc_vnodepathinfo()
    errno = 0
    guard
      proc_pidinfo(
        pid, PROC_PIDVNODEPATHINFO, 0, &vnode, Int32(MemoryLayout<proc_vnodepathinfo>.size))
        == MemoryLayout<proc_vnodepathinfo>.size
    else { throw failure(errno) }
    let bytes = withUnsafeBytes(of: &vnode.pvi_cdir.vip_path) { Array($0) }
    guard let path = absolutePath(bytes) else {
      throw ProcessDetailsIssue.workingDirectoryUnavailable
    }
    return path
  }

  static func failure(_ code: Int32) -> ProcessDetailsIssue {
    switch code {
    case ESRCH: .exited
    case EPERM, EACCES: .permissionDenied
    default: .unavailable
    }
  }

  static func absolutePath(_ bytes: [UInt8]) -> URL? {
    guard let end = bytes.firstIndex(of: 0), end > 0,
      let text = String(bytes: bytes.prefix(end), encoding: .utf8), text.hasPrefix("/"),
      !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { return nil }
    let url = URL(fileURLWithPath: text).resolvingSymlinksInPath().standardizedFileURL
    return PathResolver.isAbsoluteFileURL(url) ? url : nil
  }
}
