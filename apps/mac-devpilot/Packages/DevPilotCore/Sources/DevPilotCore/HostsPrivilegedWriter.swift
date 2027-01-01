import CryptoKit
import Darwin
import Foundation

public struct HostsWriteRequest: Equatable, Sendable {
  public let proposedContent: String
  public let expectedBeforeHash: String
  public let flushDNS: Bool

  public init(proposedContent: String, expectedBeforeHash: String, flushDNS: Bool = true) {
    self.proposedContent = proposedContent
    self.expectedBeforeHash = expectedBeforeHash
    self.flushDNS = flushDNS
  }
}

public struct HostsWriteOutcome: Equatable, Sendable {
  public let appliedHash: String
  public let dnsFlushWarning: String?

  public init(appliedHash: String, dnsFlushWarning: String? = nil) {
    self.appliedHash = appliedHash
    self.dnsFlushWarning = dnsFlushWarning
  }
}

public enum HostsWriteError: LocalizedError, Equatable, Sendable {
  case payloadTooLarge
  case invalidUTF8OrNUL
  case invalidExpectedHash
  case targetIsSymlink
  case targetIsImmutable
  case targetNotRegularFile
  case externalDriftDetected
  case stagedHashMismatch
  case userCancelled
  case elevationFailed(String)
  case stagingFailed

  public var errorDescription: String? {
    switch self {
    case .payloadTooLarge:
      return "Hosts 内容超过 5 MiB 上限，已拒绝写入。"
    case .invalidUTF8OrNUL:
      return "Hosts 内容包含无效 UTF-8 编码或 NUL 空字节，已拒绝写入。"
    case .invalidExpectedHash:
      return "基线 SHA-256 校验值格式无效，已拒绝写入。"
    case .targetIsSymlink:
      return "目标 Hosts 文件是符号链接，出于安全考虑已拒绝写入。"
    case .targetIsImmutable:
      return "目标 Hosts 文件设置了不可变标志（uchg/schg），无法写入。"
    case .targetNotRegularFile:
      return "目标 Hosts 路径不是常规文件，已拒绝写入。"
    case .externalDriftDetected:
      return "检测到系统 Hosts 文件已被外部修改，请重新加载并核对差异后再应用。"
    case .stagedHashMismatch:
      return "暂存 Hosts 文件校验失败，未修改系统文件。"
    case .userCancelled:
      return "已取消管理员授权，未修改系统 Hosts 文件。"
    case .elevationFailed(let detail):
      let trimmed = detail.trimmingCharacters(in: .whitespacesAndNewlines)
      if trimmed.isEmpty {
        return "提权写入系统 Hosts 文件失败。"
      }
      return trimmed
    case .stagingFailed:
      return "无法创建安全的私密暂存文件，已中止写入。"
    }
  }
}

public protocol HostsElevationExecuting: Sendable {
  func executeElevatedReplace(
    stagedFilePath: String,
    stagedHash: String,
    targetPath: String,
    expectedBeforeHash: String,
    flushDNS: Bool
  ) async throws -> String?
}

public enum HostsElevationScript {
  public static let dnsHupWarningToken = "WARN_DNS_HUP_FAILED"
  public static let dnsHupWarningMessage = "Hosts 已写入，但刷新 mDNSResponder 失败，请手动重试。"
  public static let dscacheWarningMessage = "Hosts 已写入，但刷新 DNS 缓存（dscacheutil）失败，请手动重试。"
  public static let combinedDNSWarningMessage =
    "Hosts 已写入，但刷新 DNS 缓存（mDNSResponder / dscacheutil）失败，请手动重试。"

  // Constant AppleScript source: zero dynamic interpolation of user data.
  // All arguments flow strictly via `on run argv` -> `quoted form of` -> POSIX `$1..$5`.
  public static let appleScriptSource: String = #"""
    on run argv
      if (count of argv) is not 5 then error "Invalid argument count" number 2
      set stagedPath to item 1 of argv as text
      set stagedHash to item 2 of argv as text
      set targetPath to item 3 of argv as text
      set beforeHash to item 4 of argv as text
      set flushFlag to item 5 of argv as text
      set shellScript to "set -eu; umask 077; PATH=/usr/bin:/bin:/usr/sbin:/sbin; staged=$1; stagedHash=$2; target=$3; beforeHash=$4; flushFlag=$5; [ ! -L \"$target\" ] || exit 41; [ -f \"$target\" ] || exit 42; flags=$(/bin/ls -ldO -- \"$target\" | /usr/bin/awk '{print $5}'); case \"$flags\" in *uchg*|*schg*) exit 43 ;; esac; current=$(/usr/bin/openssl dgst -sha256 -r \"$target\" | /usr/bin/awk '{print $1}'); [ \"$current\" = \"$beforeHash\" ] || exit 44; [ ! -L \"$staged\" ] && [ -f \"$staged\" ] || exit 46; target_dir=$(/usr/bin/dirname -- \"$target\"); tmp=$(/usr/bin/mktemp \"$target_dir/.macdevpilot-hosts.XXXXXX\") || exit 47; trap '/bin/rm -f \"$tmp\"' EXIT; /bin/dd if=\"$staged\" of=\"$tmp\" bs=65536 count=81 2>/dev/null || exit 47; bytes=$(/usr/bin/wc -c < \"$tmp\" | /usr/bin/tr -d ' '); [ \"$bytes\" -le 5242880 ] || exit 45; actual=$(/usr/bin/openssl dgst -sha256 -r \"$tmp\" | /usr/bin/awk '{print $1}'); [ \"$actual\" = \"$stagedHash\" ] || exit 46; /usr/sbin/chown 0:0 \"$tmp\" && /bin/chmod 0644 \"$tmp\" && /bin/mv -f \"$tmp\" \"$target\" && trap - EXIT; if [ \"$flushFlag\" = \"1\" ]; then /usr/bin/killall -HUP mDNSResponder 2>/dev/null || printf 'WARN_DNS_HUP_FAILED\\n'; fi"
      set shellCommand to "/bin/sh -c " & quoted form of shellScript & " -- " & quoted form of stagedPath & " " & quoted form of stagedHash & " " & quoted form of targetPath & " " & quoted form of beforeHash & " " & quoted form of flushFlag
      return do shell script shellCommand with administrator privileges
    end run
    """#

  public static func isValidSHA256Hex(_ value: String) -> Bool {
    guard value.utf8.count == 64 else { return false }
    for byte in value.utf8 {
      let isDigit = byte >= 0x30 && byte <= 0x39
      let isLowerHex = byte >= 0x61 && byte <= 0x66
      if !isDigit && !isLowerHex {
        return false
      }
    }
    return true
  }

  public static func validatePath(_ path: String) throws {
    guard !path.isEmpty, path.utf8.first == 0x2F else {
      throw HostsWriteError.elevationFailed("路径参数必须为非空绝对路径，已拒绝写入。")
    }
    for byte in path.utf8 {
      if byte == 0x27 || byte == 0x0A || byte == 0x0D || byte == 0x00 {
        throw HostsWriteError.elevationFailed("路径参数包含非法字符，已拒绝写入。")
      }
    }
    if path.split(separator: "/").contains("..") {
      throw HostsWriteError.elevationFailed("路径参数不允许包含上级目录引用（..），已拒绝写入。")
    }
  }

  public static func validateArguments(
    stagedFilePath: String,
    stagedHash: String,
    targetPath: String,
    expectedBeforeHash: String
  ) throws {
    guard isValidSHA256Hex(expectedBeforeHash) else {
      throw HostsWriteError.invalidExpectedHash
    }
    guard isValidSHA256Hex(stagedHash) else {
      throw HostsWriteError.stagedHashMismatch
    }
    try validatePath(stagedFilePath)
    try validatePath(targetPath)
  }

  public static func parseWarning(fromStdout stdout: String) -> String? {
    let lines = stdout.components(separatedBy: CharacterSet(charactersIn: "\r\n"))
    let trimSet = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\r\n"))
    for line in lines {
      if line.trimmingCharacters(in: trimSet) == dnsHupWarningToken {
        return dnsHupWarningMessage
      }
    }
    return nil
  }

  public static func mapFailure(exitCode: Int32, stderr: String) -> HostsWriteError {
    if let mapped = mapCode(exitCode) {
      return mapped
    }

    let lowered = stderr.lowercased()
    if lowered.contains("user canceled") || stderr.contains("(-128)") {
      return .userCancelled
    }

    if let embeddedCode = extractTrailingErrorCode(from: stderr),
      let mapped = mapCode(embeddedCode)
    {
      return mapped
    }

    if exitCode == 47 || extractTrailingErrorCode(from: stderr) == 47 {
      return .elevationFailed("写入临时 Hosts 文件失败，请检查目标目录权限后重试。")
    }

    if exitCode != 0 {
      return .elevationFailed("提权写入系统 Hosts 文件失败（退出码 \(exitCode)）。")
    }
    return .elevationFailed("提权写入系统 Hosts 文件失败。")
  }

  static func combineDNSWarnings(hupWarning: String?, dscacheFailed: Bool) -> String? {
    switch (hupWarning != nil, dscacheFailed) {
    case (true, true):
      return combinedDNSWarningMessage
    case (true, false):
      return hupWarning
    case (false, true):
      return dscacheWarningMessage
    case (false, false):
      return nil
    }
  }

  private static func mapCode(_ code: Int32) -> HostsWriteError? {
    switch code {
    case 41: return .targetIsSymlink
    case 42: return .targetNotRegularFile
    case 43: return .targetIsImmutable
    case 44: return .externalDriftDetected
    case 45: return .payloadTooLarge
    case 46: return .stagedHashMismatch
    case -128: return .userCancelled
    default: return nil
    }
  }

  private static func extractTrailingErrorCode(from stderr: String) -> Int32? {
    let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.hasSuffix(")"), let openIndex = trimmed.lastIndex(of: "(") else {
      return nil
    }
    let start = trimmed.index(after: openIndex)
    let end = trimmed.index(before: trimmed.endIndex)
    guard start < end else { return nil }
    return Int32(trimmed[start..<end])
  }
}

public struct SystemHostsElevationExecutor: HostsElevationExecuting {
  public static let osascriptExecutablePath = "/usr/bin/osascript"
  public static let dscacheutilExecutablePath = "/usr/bin/dscacheutil"
  public static let maxCapturedOutputBytes = 64 * 1024

  private let elevationTimeout: Duration
  private let dnsFlushTimeout: Duration

  public init(
    elevationTimeout: Duration = .seconds(180),
    dnsFlushTimeout: Duration = .seconds(5)
  ) {
    self.elevationTimeout = elevationTimeout
    self.dnsFlushTimeout = dnsFlushTimeout
  }

  public func executeElevatedReplace(
    stagedFilePath: String,
    stagedHash: String,
    targetPath: String,
    expectedBeforeHash: String,
    flushDNS: Bool
  ) async throws -> String? {
    try HostsElevationScript.validateArguments(
      stagedFilePath: stagedFilePath,
      stagedHash: stagedHash,
      targetPath: targetPath,
      expectedBeforeHash: expectedBeforeHash
    )
    let flushFlag = flushDNS ? "1" : "0"
    let scriptData = Data(HostsElevationScript.appleScriptSource.utf8)
    let result: BoundedProcessResult
    do {
      result = try await BoundedProcessRunner.run(
        executablePath: Self.osascriptExecutablePath,
        arguments: ["-", stagedFilePath, stagedHash, targetPath, expectedBeforeHash, flushFlag],
        stdinData: scriptData,
        timeout: elevationTimeout,
        outputLimit: Self.maxCapturedOutputBytes
      )
    } catch BoundedProcessError.timedOut {
      throw HostsWriteError.elevationFailed("等待管理员授权或写入 Hosts 超时，请重试。")
    } catch BoundedProcessError.cancelled {
      throw HostsWriteError.userCancelled
    } catch {
      throw HostsWriteError.elevationFailed("无法启动系统授权进程。")
    }

    if result.terminationStatus != 0 || result.wasUncleanExit {
      let stderrString = String(decoding: result.stderr, as: UTF8.self)
      throw HostsElevationScript.mapFailure(exitCode: result.terminationStatus, stderr: stderrString)
    }

    let stdoutString = String(decoding: result.stdout, as: UTF8.self)
    let hupWarning = HostsElevationScript.parseWarning(fromStdout: stdoutString)

    guard flushDNS else {
      return hupWarning
    }

    let dscacheFailed: Bool
    do {
      let flushResult = try await BoundedProcessRunner.run(
        executablePath: Self.dscacheutilExecutablePath,
        arguments: ["-flushcache"],
        stdinData: nil,
        timeout: dnsFlushTimeout,
        outputLimit: Self.maxCapturedOutputBytes
      )
      dscacheFailed = flushResult.terminationStatus != 0 || flushResult.wasUncleanExit
    } catch {
      dscacheFailed = true
    }

    return HostsElevationScript.combineDNSWarnings(
      hupWarning: hupWarning,
      dscacheFailed: dscacheFailed
    )
  }
}

public actor HostsPrivilegedWriter {
  public static let maxPayloadBytes = 5 * 1024 * 1024

  private let targetURL: URL
  private let stagingDirectoryURL: URL
  private let executor: any HostsElevationExecuting

  public init(
    targetURL: URL = URL(fileURLWithPath: "/etc/hosts"),
    stagingDirectoryURL: URL = HostsPrivilegedWriter.defaultStagingDirectoryURL(),
    executor: any HostsElevationExecuting = SystemHostsElevationExecutor()
  ) {
    self.targetURL = targetURL
    self.stagingDirectoryURL = stagingDirectoryURL
    self.executor = executor
  }

  public static func defaultStagingDirectoryURL() -> URL {
    if let appSupport = FileManager.default.urls(
      for: .applicationSupportDirectory,
      in: .userDomainMask
    ).first {
      return appSupport
        .appendingPathComponent("MacDevPilot", isDirectory: true)
        .appendingPathComponent("hosts-staging", isDirectory: true)
    }
    return URL(fileURLWithPath: "/private/tmp/dp-hosts-stage-\(getuid())", isDirectory: true)
  }

  public func apply(_ request: HostsWriteRequest) async throws -> HostsWriteOutcome {
    guard Self.isValidSHA256Hex(request.expectedBeforeHash) else {
      throw HostsWriteError.invalidExpectedHash
    }

    guard let payloadData = request.proposedContent.data(using: .utf8) else {
      throw HostsWriteError.invalidUTF8OrNUL
    }
    guard !payloadData.contains(0) else {
      throw HostsWriteError.invalidUTF8OrNUL
    }
    guard payloadData.count <= Self.maxPayloadBytes else {
      throw HostsWriteError.payloadTooLarge
    }

    try precheckTarget(expectedBeforeHash: request.expectedBeforeHash)

    let stagedPath = try createPrivateStagedFile(containing: payloadData)
    defer {
      _ = Darwin.unlink(stagedPath)
    }

    let stagedHash = Self.sha256Hex(of: payloadData)
    try HostsElevationScript.validateArguments(
      stagedFilePath: stagedPath,
      stagedHash: stagedHash,
      targetPath: targetURL.path,
      expectedBeforeHash: request.expectedBeforeHash
    )
    let warning = try await executor.executeElevatedReplace(
      stagedFilePath: stagedPath,
      stagedHash: stagedHash,
      targetPath: targetURL.path,
      expectedBeforeHash: request.expectedBeforeHash,
      flushDNS: request.flushDNS
    )
    return HostsWriteOutcome(appliedHash: stagedHash, dnsFlushWarning: warning)
  }

  // MARK: - Validation & Prechecks

  static func isValidSHA256Hex(_ value: String) -> Bool {
    HostsElevationScript.isValidSHA256Hex(value)
  }

  static func sha256Hex(of data: Data) -> String {
    let digest = SHA256.hash(data: data)
    return digest.map { String(format: "%02x", $0) }.joined()
  }

  private func precheckTarget(expectedBeforeHash: String) throws {
    try HostsElevationScript.validatePath(targetURL.path)
    guard HostsElevationScript.isValidSHA256Hex(expectedBeforeHash) else {
      throw HostsWriteError.invalidExpectedHash
    }
    let fd = targetURL.path.withCString { cPath in
      Darwin.open(cPath, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    }
    guard fd >= 0 else {
      switch errno {
      case ELOOP:
        throw HostsWriteError.targetIsSymlink
      case ENOENT, ENXIO:
        throw HostsWriteError.targetNotRegularFile
      default:
        throw HostsWriteError.elevationFailed("无法读取目标 Hosts 文件（errno \(errno)）。")
      }
    }
    defer { _ = Darwin.close(fd) }

    var st = stat()
    guard Darwin.fstat(fd, &st) == 0 else {
      throw HostsWriteError.elevationFailed("无法检查目标 Hosts 文件状态。")
    }
    guard (st.st_mode & S_IFMT) == S_IFREG else {
      throw HostsWriteError.targetNotRegularFile
    }
    if (st.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE)) != 0 {
      throw HostsWriteError.targetIsImmutable
    }
    if st.st_size < 0 || st.st_size > Int64(Self.maxPayloadBytes) {
      throw HostsWriteError.payloadTooLarge
    }

    let currentData = try readBoundedBytes(from: fd, maxBytes: Self.maxPayloadBytes)
    let currentHash = Self.sha256Hex(of: currentData)
    guard currentHash == expectedBeforeHash else {
      throw HostsWriteError.externalDriftDetected
    }
  }

  private func readBoundedBytes(from fd: Int32, maxBytes: Int) throws -> Data {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
      let count = buffer.withUnsafeMutableBytes { rawBuffer in
        Darwin.read(fd, rawBuffer.baseAddress, rawBuffer.count)
      }
      if count > 0 {
        if result.count + count > maxBytes {
          throw HostsWriteError.payloadTooLarge
        }
        result.append(buffer, count: count)
      } else if count == 0 {
        break
      } else if errno == EINTR {
        continue
      } else {
        throw HostsWriteError.elevationFailed("读取目标 Hosts 文件失败。")
      }
    }
    return result
  }

  // MARK: - Private Staging

  private func ensurePrivateStagingDirectory() throws {
    let path = stagingDirectoryURL.path
    if Darwin.mkdir(path, 0o700) != 0 {
      if errno == ENOENT {
        let parentURL = stagingDirectoryURL.deletingLastPathComponent()
        do {
          try FileManager.default.createDirectory(
            at: parentURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
          )
        } catch {
          throw HostsWriteError.stagingFailed
        }
        if Darwin.mkdir(path, 0o700) != 0 && errno != EEXIST {
          throw HostsWriteError.stagingFailed
        }
      } else if errno != EEXIST {
        throw HostsWriteError.stagingFailed
      }
    }

    var st = stat()
    let lstatResult = path.withCString { Darwin.lstat($0, &st) }
    guard lstatResult == 0 else {
      throw HostsWriteError.stagingFailed
    }
    guard (st.st_mode & S_IFMT) == S_IFDIR,
      st.st_uid == Darwin.getuid(),
      (st.st_mode & 0o777) == 0o700
    else {
      throw HostsWriteError.stagingFailed
    }
  }

  private func createPrivateStagedFile(containing data: Data) throws -> String {
    try ensurePrivateStagingDirectory()

    let fileName = "stage-\(UUID().uuidString.lowercased()).hosts"
    let stagedURL = stagingDirectoryURL.appendingPathComponent(fileName, isDirectory: false)
    let stagedPath = stagedURL.path

    let fd = stagedPath.withCString { cPath in
      Darwin.open(cPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    }
    guard fd >= 0 else {
      throw HostsWriteError.stagingFailed
    }

    var keepFile = false
    defer {
      if !keepFile {
        _ = Darwin.unlink(stagedPath)
      }
    }

    var closeSucceeded = false
    defer {
      if !closeSucceeded {
        _ = Darwin.close(fd)
      }
    }

    var st = stat()
    guard Darwin.fstat(fd, &st) == 0,
      (st.st_mode & S_IFMT) == S_IFREG,
      st.st_uid == Darwin.getuid(),
      st.st_nlink == 1,
      (st.st_mode & 0o777) == 0o600
    else {
      throw HostsWriteError.stagingFailed
    }

    try writeAll(data, to: fd)

    guard Darwin.fsync(fd) == 0 else {
      throw HostsWriteError.stagingFailed
    }
    let closeRC = Darwin.close(fd)
    closeSucceeded = true
    guard closeRC == 0 else {
      throw HostsWriteError.stagingFailed
    }

    keepFile = true
    return stagedPath
  }

  private func writeAll(_ data: Data, to fd: Int32) throws {
    try data.withUnsafeBytes { rawBuffer in
      guard let base = rawBuffer.baseAddress else { return }
      var written = 0
      let total = rawBuffer.count
      while written < total {
        let count = Darwin.write(fd, base.advanced(by: written), total - written)
        if count > 0 {
          written += count
        } else if count < 0 && errno == EINTR {
          continue
        } else {
          throw HostsWriteError.stagingFailed
        }
      }
    }
  }
}

// MARK: - Bounded Process Runner (No Shell, No Deadlocks)

private enum BoundedProcessError: Error {
  case launchFailed
  case timedOut
  case cancelled
}

private struct BoundedProcessResult: Sendable {
  let terminationStatus: Int32
  let wasUncleanExit: Bool
  let stdout: Data
  let stderr: Data
}

private enum BoundedProcessRunner {
  static func run(
    executablePath: String,
    arguments: [String],
    stdinData: Data?,
    timeout: Duration,
    outputLimit: Int
  ) async throws -> BoundedProcessResult {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executablePath)
    process.arguments = arguments
    process.environment = [
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
      "LC_ALL": "C",
    ]

    let stdinPipe = stdinData != nil ? Pipe() : nil
    let stdoutPipe = Pipe()
    let stderrPipe = Pipe()
    if let stdinPipe {
      process.standardInput = stdinPipe
    } else {
      process.standardInput = FileHandle.nullDevice
    }
    process.standardOutput = stdoutPipe
    process.standardError = stderrPipe

    let state = ProcessRunState(process: process)

    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        state.setContinuation(continuation)

        let group = DispatchGroup()
        let stdoutCollector = BoundedPipeCollector(limit: outputLimit)
        let stderrCollector = BoundedPipeCollector(limit: outputLimit)

        group.enter()
        DispatchQueue.global(qos: .utility).async {
          drain(handle: stdoutPipe.fileHandleForReading, into: stdoutCollector)
          group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
          drain(handle: stderrPipe.fileHandleForReading, into: stderrCollector)
          group.leave()
        }

        if let stdinData, let stdinPipe {
          DispatchQueue.global(qos: .userInitiated).async {
            writeAndClose(data: stdinData, to: stdinPipe.fileHandleForWriting)
          }
        }

        process.terminationHandler = { terminated in
          if let terminationError = state.terminationError {
            state.finish(with: .failure(terminationError))
            return
          }
          let status = terminated.terminationStatus
          let unclean = terminated.terminationReason != .exit
          group.notify(queue: .global(qos: .utility)) {
            if let terminationError = state.terminationError {
              state.finish(with: .failure(terminationError))
              return
            }
            state.finish(
              with: .success(
                BoundedProcessResult(
                  terminationStatus: status,
                  wasUncleanExit: unclean,
                  stdout: stdoutCollector.snapshot(),
                  stderr: stderrCollector.snapshot()
                )
              )
            )
          }
        }

        do {
          try process.run()
        } catch {
          try? stdoutPipe.fileHandleForReading.close()
          try? stderrPipe.fileHandleForReading.close()
          try? stdinPipe?.fileHandleForWriting.close()
          state.finish(with: .failure(BoundedProcessError.launchFailed))
          return
        }

        if state.markStartedAndCheckEarlyCancel() {
          state.terminate(error: .cancelled)
          return
        }

        let timeoutNanos = durationToNanoseconds(timeout)
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + .nanoseconds(timeoutNanos))
        timer.setEventHandler {
          state.terminate(error: .timedOut)
        }
        state.setTimer(timer)
        timer.resume()
      }
    } onCancel: {
      state.terminate(error: .cancelled)
    }
  }

  private static func drain(handle: FileHandle, into collector: BoundedPipeCollector) {
    defer { try? handle.close() }
    while true {
      let chunk = handle.availableData
      if chunk.isEmpty {
        break
      }
      collector.append(chunk)
    }
  }

  private static func writeAndClose(data: Data, to handle: FileHandle) {
    defer { try? handle.close() }
    let fd = handle.fileDescriptor
    data.withUnsafeBytes { rawBuffer in
      guard let base = rawBuffer.baseAddress else { return }
      var written = 0
      let total = rawBuffer.count
      while written < total {
        let count = Darwin.write(fd, base.advanced(by: written), total - written)
        if count > 0 {
          written += count
        } else if count < 0 && errno == EINTR {
          continue
        } else {
          break
        }
      }
    }
  }

  private static func durationToNanoseconds(_ duration: Duration) -> Int {
    let components = duration.components
    let seconds = max(0, components.seconds)
    let attoseconds = max(0, components.attoseconds)
    let nanos = seconds.multipliedReportingOverflow(by: 1_000_000_000)
    if nanos.overflow {
      return Int.max
    }
    let total = nanos.partialValue.addingReportingOverflow(attoseconds / 1_000_000_000)
    if total.overflow || total.partialValue > Int64(Int.max) {
      return Int.max
    }
    return Int(total.partialValue)
  }
}

private final class BoundedPipeCollector: @unchecked Sendable {
  private let lock = NSLock()
  private let limit: Int
  private var buffer = Data()

  init(limit: Int) {
    self.limit = limit
  }

  func append(_ chunk: Data) {
    lock.lock()
    defer { lock.unlock() }
    guard buffer.count < limit else { return }
    let remaining = limit - buffer.count
    if chunk.count <= remaining {
      buffer.append(chunk)
    } else {
      buffer.append(chunk.prefix(remaining))
    }
  }

  func snapshot() -> Data {
    lock.lock()
    defer { lock.unlock() }
    return buffer
  }
}

private final class ProcessRunState: @unchecked Sendable {
  private let lock = NSLock()
  private let process: Process
  private var continuation: CheckedContinuation<BoundedProcessResult, any Error>?
  private var timer: (any DispatchSourceTimer)?
  private var killTimer: (any DispatchSourceTimer)?
  private var hasStarted = false
  private var terminating = false
  private var finished = false
  private var cancelledEarly = false
  private var pendingError: BoundedProcessError?

  init(process: Process) {
    self.process = process
  }

  var terminationError: BoundedProcessError? {
    lock.lock()
    defer { lock.unlock() }
    return pendingError
  }

  func markStartedAndCheckEarlyCancel() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    hasStarted = true
    return cancelledEarly
  }

  func setContinuation(_ continuation: CheckedContinuation<BoundedProcessResult, any Error>) {
    lock.lock()
    defer { lock.unlock() }
    self.continuation = continuation
  }

  func setTimer(_ timer: any DispatchSourceTimer) {
    lock.lock()
    if finished || terminating {
      lock.unlock()
      timer.cancel()
      return
    }
    self.timer = timer
    lock.unlock()
  }

  private func setKillTimer(_ newTimer: any DispatchSourceTimer) {
    lock.lock()
    if finished {
      lock.unlock()
      newTimer.cancel()
      return
    }
    let previous = killTimer
    killTimer = newTimer
    lock.unlock()
    previous?.cancel()
  }

  func finish(with result: Result<BoundedProcessResult, any Error>) {
    lock.lock()
    guard !finished else {
      lock.unlock()
      return
    }
    finished = true
    let cont = continuation
    continuation = nil
    let activeTimer = timer
    timer = nil
    let activeKillTimer = killTimer
    killTimer = nil
    lock.unlock()

    activeTimer?.cancel()
    activeKillTimer?.cancel()
    cont?.resume(with: result)
  }

  func terminate(error: BoundedProcessError) {
    lock.lock()
    if finished || terminating {
      lock.unlock()
      return
    }
    if !hasStarted {
      cancelledEarly = true
      if pendingError == nil {
        pendingError = error
      }
      lock.unlock()
      return
    }
    if !process.isRunning {
      lock.unlock()
      return
    }
    terminating = true
    if pendingError == nil {
      pendingError = error
    }
    let effectiveError = pendingError ?? error
    let activeTimer = timer
    timer = nil
    lock.unlock()

    activeTimer?.cancel()
    let pid = process.processIdentifier
    process.terminate()

    // Wait for `terminationHandler` to resume after actual child exit.
    // Escalate to SIGKILL and a final bounded fallback if SIGTERM is ignored.
    let escalationTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    escalationTimer.schedule(deadline: .now() + .seconds(2))
    escalationTimer.setEventHandler { [weak self] in
      self?.escalateKillOrFallback(pid: pid, error: effectiveError)
    }
    setKillTimer(escalationTimer)
    escalationTimer.resume()
  }

  private func escalateKillOrFallback(pid: pid_t, error: BoundedProcessError) {
    lock.lock()
    guard !finished else {
      lock.unlock()
      return
    }
    lock.unlock()

    if pid > 0, process.isRunning {
      _ = Darwin.kill(pid, SIGKILL)
    }

    let finalTimer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    finalTimer.schedule(deadline: .now() + .seconds(1))
    finalTimer.setEventHandler { [weak self] in
      self?.finish(with: .failure(error))
    }
    setKillTimer(finalTimer)
    finalTimer.resume()
  }
}
