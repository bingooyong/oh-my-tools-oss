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

protocol DshProcessInspecting: Sendable {
  func record(for pid: Int32) throws -> DshProcessRecord
  func members(of processGroup: Int32) throws -> [Int32]
}

/// This inspector does not signal processes. A missing or changing identity fails closed.
struct NativeProcessInspector: DshProcessInspecting {
  func record(for pid: Int32) throws -> DshProcessRecord {
    guard pid > 1 else { throw DshLifecycleError.unsafeSession }
    let before = try Self.bsdInfo(pid)
    // proc_info.h defines PROC_PIDPATHINFO_MAXSIZE as (4 * MAXPATHLEN), a macro
    // expression the Swift importer does not expose as a constant.
    var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
    let pathSize = path.withUnsafeMutableBytes {
      proc_pidpath(pid, $0.baseAddress, UInt32($0.count))
    }
    guard pathSize > 0, let executable = Self.absolutePath(path) else {
      throw DshLifecycleError.unsafeSession
    }
    var vnode = proc_vnodepathinfo()
    guard
      proc_pidinfo(
        pid, PROC_PIDVNODEPATHINFO, 0, &vnode, Int32(MemoryLayout<proc_vnodepathinfo>.size))
        == MemoryLayout<proc_vnodepathinfo>.size
    else { throw DshLifecycleError.unsafeSession }
    let cwdBytes = withUnsafeBytes(of: &vnode.pvi_cdir.vip_path) { Array($0) }
    guard let directory = Self.absolutePath(cwdBytes) else {
      throw DshLifecycleError.unsafeSession
    }
    let after = try Self.bsdInfo(pid)
    guard before == after else { throw DshLifecycleError.identityChanged }
    return DshProcessRecord(
      pid: pid, parentPID: before.parent, uid: before.uid,
      startSeconds: before.seconds, startMicroseconds: before.microseconds,
      processGroup: before.group, foregroundGroup: before.foreground, terminal: before.terminal,
      executable: executable, workingDirectory: directory)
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

  private struct BSDStamp: Equatable {
    let parent: Int32
    let uid: UInt32
    let seconds: UInt64
    let microseconds: UInt64
    let group: Int32
    let foreground: Int32
    let terminal: UInt32
  }

  private static func bsdInfo(_ pid: Int32) throws -> BSDStamp {
    var info = proc_bsdinfo()
    guard
      proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        == MemoryLayout<proc_bsdinfo>.size,
      info.pbi_pid == UInt32(pid), info.pbi_start_tvsec > 0,
      info.pbi_start_tvusec < 1_000_000,
      let parent = Int32(exactly: info.pbi_ppid), let group = Int32(exactly: info.pbi_pgid)
    else { throw DshLifecycleError.unsafeSession }
    return BSDStamp(
      parent: parent, uid: info.pbi_uid, seconds: info.pbi_start_tvsec,
      microseconds: info.pbi_start_tvusec, group: group,
      foreground: Int32(bitPattern: info.e_tpgid), terminal: info.e_tdev)
  }

  private static func absolutePath(_ bytes: [UInt8]) -> URL? {
    guard let end = bytes.firstIndex(of: 0), end > 0,
      let text = String(bytes: bytes.prefix(end), encoding: .utf8), text.hasPrefix("/"),
      DshLaunchConfiguration.safeOperand(text)
    else { return nil }
    return URL(fileURLWithPath: text).resolvingSymlinksInPath().standardizedFileURL
  }
}
