import Darwin
import Foundation

public struct HostsStoreLoadResult: Equatable, Sendable {
  public let document: HostsWorkspaceDocument
  public let needsReset: Bool
  public let hasOriginalBackup: Bool

  public init(
    document: HostsWorkspaceDocument,
    needsReset: Bool,
    hasOriginalBackup: Bool
  ) {
    self.document = document
    self.needsReset = needsReset
    self.hasOriginalBackup = hasOriginalBackup
  }
}

public enum HostsStoreError: LocalizedError, Equatable, Sendable {
  case unsafeStorage
  case invalidDocument
  case readFailed
  case writeFailed
  case backupFailed

  public var errorDescription: String? {
    switch self {
    case .unsafeStorage:
      return "hosts 配置存储目录或文件权限不安全，已拒绝操作。"
    case .invalidDocument:
      return "hosts 方案数据不符合规范，无法保存。"
    case .readFailed:
      return "读取 hosts 配置或备份失败。"
    case .writeFailed:
      return "保存 hosts 配置失败。"
    case .backupFailed:
      return "写入 hosts 备份失败。"
    }
  }
}

public actor HostsStore {
  public static let workspaceFilename = "workspace.json"
  public static let backupsDirectoryName = "backups"
  public static let originalBackupFilename = "original.hosts"
  private static let maxWorkspaceBytes = 32 * 1024 * 1024

  public nonisolated let directoryURL: URL

  public nonisolated var backupsDirectoryURL: URL {
    directoryURL.appendingPathComponent(Self.backupsDirectoryName, isDirectory: true)
  }

  public static func defaultDirectoryURL() -> URL {
    if let appSupport = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first {
      return appSupport
        .appendingPathComponent("MacDevPilot", isDirectory: true)
        .appendingPathComponent("hosts", isDirectory: true)
    }
    return URL(fileURLWithPath: "/private/tmp/dp-hosts-\(getuid())", isDirectory: true)
  }

  public init(directoryURL: URL = HostsStore.defaultDirectoryURL()) {
    self.directoryURL = directoryURL.standardizedFileURL
  }

  /// Loads `workspace.json`. On corrupt, unsupported, or unsafe content, returns an empty default
  /// document with `needsReset == true` while leaving the existing on-disk bytes untouched.
  public func load() -> HostsStoreLoadResult {
    let hasBackup = hasOriginalBackup()
    do {
      guard let dirFD = try openExistingPrivateDirectory(at: directoryURL) else {
        return HostsStoreLoadResult(
          document: HostsWorkspaceDocument(),
          needsReset: false,
          hasOriginalBackup: false
        )
      }
      defer { _ = close(dirFD) }

      guard let data = try readPrivateFile(
        dirFD: dirFD,
        name: Self.workspaceFilename,
        allowedMode: 0o600,
        maxBytes: Self.maxWorkspaceBytes
      ) else {
        return HostsStoreLoadResult(
          document: HostsWorkspaceDocument(),
          needsReset: false,
          hasOriginalBackup: hasBackup
        )
      }

      let decoder = JSONDecoder()
      decoder.dateDecodingStrategy = .iso8601
      let decoded = try decoder.decode(HostsWorkspaceDocument.self, from: data)
      guard HostsAggregator.isValidDocument(decoded) else {
        return HostsStoreLoadResult(
          document: HostsWorkspaceDocument(),
          needsReset: true,
          hasOriginalBackup: hasBackup
        )
      }
      return HostsStoreLoadResult(
        document: decoded,
        needsReset: false,
        hasOriginalBackup: hasBackup
      )
    } catch {
      return HostsStoreLoadResult(
        document: HostsWorkspaceDocument(),
        needsReset: true,
        hasOriginalBackup: hasBackup
      )
    }
  }

  public func save(_ document: HostsWorkspaceDocument) throws {
    guard HostsAggregator.isValidDocument(document) else {
      throw HostsStoreError.invalidDocument
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    encoder.dateEncodingStrategy = .iso8601
    let data: Data
    do {
      data = try encoder.encode(document)
    } catch {
      throw HostsStoreError.writeFailed
    }
    guard data.count <= Self.maxWorkspaceBytes else {
      throw HostsStoreError.writeFailed
    }

    let dirFD = try openOrCreatePrivateDirectory(at: directoryURL)
    defer { _ = close(dirFD) }

    // Fail closed if an existing workspace entry violates private regular-file invariants.
    var existing = stat()
    if fstatat(dirFD, Self.workspaceFilename, &existing, AT_SYMLINK_NOFOLLOW) == 0 {
      guard Self.isPrivateFile(existing, allowedMode: 0o600, maxBytes: Self.maxWorkspaceBytes)
      else {
        throw HostsStoreError.unsafeStorage
      }
    } else if errno != ENOENT {
      throw HostsStoreError.unsafeStorage
    }

    try atomicWritePrivateFile(dirFD: dirFD, name: Self.workspaceFilename, data: data)
  }

  public func reset() throws -> HostsWorkspaceDocument {
    let empty = HostsWorkspaceDocument()
    try save(empty)
    return empty
  }

  /// Writes `backups/original.hosts` once with mode `0400` (`O_CREAT | O_EXCL | O_NOFOLLOW`).
  /// Returns `true` if newly captured, `false` if an original backup already existed.
  public func captureOriginalBaselineIfMissing(rawBytes: Data, sha256Hex: String) throws -> Bool {
    guard rawBytes.count <= HostsSizeCaps.maxAggregatedBytes else {
      throw HostsStoreError.backupFailed
    }
    guard HostsBaselineReader.sha256Hex(rawBytes) == sha256Hex.lowercased() else {
      throw HostsStoreError.backupFailed
    }

    let backupsFD = try openOrCreateBackupsDirectory()
    defer { _ = close(backupsFD) }
    return try writeOnceReadOnlyBackup(
      backupsFD: backupsFD,
      name: Self.originalBackupFilename,
      data: rawBytes
    )
  }

  public func hasOriginalBackup() -> Bool {
    guard let dirFD = try? openExistingPrivateDirectory(at: directoryURL) else {
      return false
    }
    defer { _ = close(dirFD) }

    guard let backupsFD = try? openExistingChildPrivateDirectory(
      parentFD: dirFD,
      name: Self.backupsDirectoryName
    ) else {
      return false
    }
    defer { _ = close(backupsFD) }

    var status = stat()
    guard fstatat(backupsFD, Self.originalBackupFilename, &status, AT_SYMLINK_NOFOLLOW) == 0 else {
      return false
    }
    return Self.isPrivateFile(
      status,
      allowedMode: 0o400,
      maxBytes: HostsSizeCaps.maxAggregatedBytes
    )
  }

  public func readOriginalBaseline() throws -> HostsBaselineSnapshot? {
    guard let dirFD = try openExistingPrivateDirectory(at: directoryURL) else {
      return nil
    }
    defer { _ = close(dirFD) }

    guard let backupsFD = try openExistingChildPrivateDirectory(
      parentFD: dirFD,
      name: Self.backupsDirectoryName
    ) else {
      return nil
    }
    defer { _ = close(backupsFD) }

    guard let data = try readPrivateFile(
      dirFD: backupsFD,
      name: Self.originalBackupFilename,
      allowedMode: 0o400,
      maxBytes: HostsSizeCaps.maxAggregatedBytes
    ) else {
      return nil
    }

    do {
      let decoded = try HostsBaselineReader.decodeStrict(data)
      return HostsBaselineSnapshot(
        rawBytes: data,
        decodedText: decoded.text,
        sha256Hex: HostsBaselineReader.sha256Hex(data),
        detectedEncoding: decoded.encoding,
        hadCRLF: decoded.hadCRLF,
        isImmutable: false,
        byteCount: data.count
      )
    } catch {
      throw HostsStoreError.readFailed
    }
  }

  public func savePreConversionBackupIfMissing(rawBytes: Data, label: String) throws {
    guard rawBytes.count <= HostsSizeCaps.maxAggregatedBytes else {
      throw HostsStoreError.backupFailed
    }
    let sanitizedLabel = Self.sanitizeBackupLabel(label)
    guard !sanitizedLabel.isEmpty else {
      throw HostsStoreError.backupFailed
    }
    let filename = sanitizedLabel.hasSuffix(".bin") ? sanitizedLabel : "\(sanitizedLabel).bin"

    let backupsFD = try openOrCreateBackupsDirectory()
    defer { _ = close(backupsFD) }
    _ = try writeOnceReadOnlyBackup(backupsFD: backupsFD, name: filename, data: rawBytes)
  }

  // MARK: - Private POSIX helpers

  private func openOrCreatePrivateDirectory(at url: URL) throws -> Int32 {
    guard PathResolver.isAbsoluteFileURL(url), !url.path.utf8.contains(0) else {
      throw HostsStoreError.unsafeStorage
    }
    let resolved = url.standardizedFileURL
    var pathStatus = stat()
    if lstat(resolved.path, &pathStatus) != 0 {
      guard errno == ENOENT else { throw HostsStoreError.unsafeStorage }
      let parent = resolved.deletingLastPathComponent()
      var parentStatus = stat()
      if lstat(parent.path, &parentStatus) != 0 {
        guard errno == ENOENT else { throw HostsStoreError.unsafeStorage }
        do {
          try FileManager.default.createDirectory(
            at: parent,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
          )
        } catch {
          throw HostsStoreError.writeFailed
        }
      }
      guard mkdir(resolved.path, 0o700) == 0 || errno == EEXIST else {
        throw HostsStoreError.writeFailed
      }
    }

    guard let fd = try openExistingPrivateDirectory(at: resolved) else {
      throw HostsStoreError.unsafeStorage
    }
    return fd
  }

  private func openExistingPrivateDirectory(at url: URL) throws -> Int32? {
    guard PathResolver.isAbsoluteFileURL(url), !url.path.utf8.contains(0) else {
      throw HostsStoreError.unsafeStorage
    }
    let resolved = url.standardizedFileURL
    var pathStatus = stat()
    if lstat(resolved.path, &pathStatus) != 0 {
      if errno == ENOENT { return nil }
      throw HostsStoreError.unsafeStorage
    }
    guard Self.isPrivateDirectory(pathStatus) else {
      throw HostsStoreError.unsafeStorage
    }

    let fd = open(resolved.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else {
      throw HostsStoreError.unsafeStorage
    }
    var heldStatus = stat()
    guard fstat(fd, &heldStatus) == 0,
      Self.isPrivateDirectory(heldStatus),
      heldStatus.st_dev == pathStatus.st_dev,
      heldStatus.st_ino == pathStatus.st_ino
    else {
      _ = close(fd)
      throw HostsStoreError.unsafeStorage
    }
    return fd
  }

  private func openOrCreateBackupsDirectory() throws -> Int32 {
    let dirFD = try openOrCreatePrivateDirectory(at: directoryURL)
    defer { _ = close(dirFD) }

    var existing = stat()
    if fstatat(dirFD, Self.backupsDirectoryName, &existing, AT_SYMLINK_NOFOLLOW) != 0 {
      guard errno == ENOENT else { throw HostsStoreError.unsafeStorage }
      guard mkdirat(dirFD, Self.backupsDirectoryName, 0o700) == 0 || errno == EEXIST else {
        throw HostsStoreError.backupFailed
      }
    }

    guard let backupsFD = try openExistingChildPrivateDirectory(
      parentFD: dirFD,
      name: Self.backupsDirectoryName
    ) else {
      throw HostsStoreError.unsafeStorage
    }
    return backupsFD
  }

  private func openExistingChildPrivateDirectory(parentFD: Int32, name: String) throws -> Int32? {
    var pathStatus = stat()
    if fstatat(parentFD, name, &pathStatus, AT_SYMLINK_NOFOLLOW) != 0 {
      if errno == ENOENT { return nil }
      throw HostsStoreError.unsafeStorage
    }
    guard Self.isPrivateDirectory(pathStatus) else {
      throw HostsStoreError.unsafeStorage
    }
    let fd = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else {
      throw HostsStoreError.unsafeStorage
    }
    var heldStatus = stat()
    guard fstat(fd, &heldStatus) == 0,
      Self.isPrivateDirectory(heldStatus),
      heldStatus.st_dev == pathStatus.st_dev,
      heldStatus.st_ino == pathStatus.st_ino
    else {
      _ = close(fd)
      throw HostsStoreError.unsafeStorage
    }
    return fd
  }

  private func readPrivateFile(
    dirFD: Int32,
    name: String,
    allowedMode: mode_t,
    maxBytes: Int
  ) throws -> Data? {
    guard Self.isSafeLeafName(name) else {
      throw HostsStoreError.unsafeStorage
    }

    var pathStatus = stat()
    if fstatat(dirFD, name, &pathStatus, AT_SYMLINK_NOFOLLOW) != 0 {
      if errno == ENOENT { return nil }
      throw HostsStoreError.readFailed
    }
    guard Self.isPrivateFile(pathStatus, allowedMode: allowedMode, maxBytes: maxBytes) else {
      throw HostsStoreError.unsafeStorage
    }

    let fd = openat(dirFD, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else {
      throw HostsStoreError.unsafeStorage
    }
    defer { _ = close(fd) }

    var heldStatus = stat()
    guard fstat(fd, &heldStatus) == 0,
      Self.isPrivateFile(heldStatus, allowedMode: allowedMode, maxBytes: maxBytes),
      Self.sameFile(pathStatus, heldStatus)
    else {
      throw HostsStoreError.unsafeStorage
    }

    var result = Data()
    result.reserveCapacity(min(Int(heldStatus.st_size), maxBytes))
    var buffer = [UInt8](repeating: 0, count: 65_536)
    while true {
      let count = Darwin.read(fd, &buffer, buffer.count)
      if count < 0 && errno == EINTR { continue }
      guard count >= 0 else { throw HostsStoreError.readFailed }
      if count == 0 { break }
      guard result.count + count <= maxBytes else {
        throw HostsStoreError.unsafeStorage
      }
      result.append(contentsOf: buffer[..<count])
    }

    var finalStatus = stat()
    guard fstat(fd, &finalStatus) == 0,
      Self.isPrivateFile(finalStatus, allowedMode: allowedMode, maxBytes: maxBytes),
      Self.sameFile(heldStatus, finalStatus),
      result.count == finalStatus.st_size
    else {
      throw HostsStoreError.readFailed
    }

    return result
  }

  private func atomicWritePrivateFile(dirFD: Int32, name: String, data: Data) throws {
    guard Self.isSafeLeafName(name), data.count <= Self.maxWorkspaceBytes else {
      throw HostsStoreError.writeFailed
    }
    let temporary = ".hosts-write-" + UUID().uuidString
    let fd = openat(
      dirFD,
      temporary,
      O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
      0o600
    )
    guard fd >= 0 else {
      throw HostsStoreError.writeFailed
    }
    defer {
      _ = close(fd)
      _ = unlinkat(dirFD, temporary, 0)
    }

    var status = stat()
    guard fstat(fd, &status) == 0,
      Self.isPrivateFile(status, allowedMode: 0o600, maxBytes: Self.maxWorkspaceBytes)
    else {
      throw HostsStoreError.unsafeStorage
    }

    try writeAll(data, to: fd, error: .writeFailed)
    guard fsync(fd) == 0 else { throw HostsStoreError.writeFailed }
    guard renameat(dirFD, temporary, dirFD, name) == 0 else {
      throw HostsStoreError.writeFailed
    }
    guard fsync(dirFD) == 0 else { throw HostsStoreError.writeFailed }
  }

  private func writeOnceReadOnlyBackup(
    backupsFD: Int32,
    name: String,
    data: Data
  ) throws -> Bool {
    guard Self.isSafeLeafName(name), data.count <= HostsSizeCaps.maxAggregatedBytes else {
      throw HostsStoreError.backupFailed
    }

    var existing = stat()
    if fstatat(backupsFD, name, &existing, AT_SYMLINK_NOFOLLOW) == 0 {
      guard Self.isPrivateFile(
        existing,
        allowedMode: 0o400,
        maxBytes: HostsSizeCaps.maxAggregatedBytes
      ) else {
        throw HostsStoreError.unsafeStorage
      }
      return false
    } else if errno != ENOENT {
      throw HostsStoreError.backupFailed
    }

    let fd = openat(
      backupsFD,
      name,
      O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
      0o400
    )
    if fd < 0 {
      if errno == EEXIST {
        var raceStatus = stat()
        guard fstatat(backupsFD, name, &raceStatus, AT_SYMLINK_NOFOLLOW) == 0,
          Self.isPrivateFile(
            raceStatus,
            allowedMode: 0o400,
            maxBytes: HostsSizeCaps.maxAggregatedBytes
          )
        else {
          throw HostsStoreError.unsafeStorage
        }
        return false
      }
      throw HostsStoreError.backupFailed
    }

    do {
      var status = stat()
      guard fstat(fd, &status) == 0,
        Self.isPrivateFile(
          status,
          allowedMode: 0o400,
          maxBytes: HostsSizeCaps.maxAggregatedBytes
        )
      else {
        throw HostsStoreError.unsafeStorage
      }
      try writeAll(data, to: fd, error: .backupFailed)
      guard fsync(fd) == 0 else { throw HostsStoreError.backupFailed }
      _ = close(fd)
      guard fsync(backupsFD) == 0 else { throw HostsStoreError.backupFailed }
      return true
    } catch {
      _ = close(fd)
      _ = unlinkat(backupsFD, name, 0)
      throw error
    }
  }

  private func writeAll(_ data: Data, to fd: Int32, error: HostsStoreError) throws {
    try data.withUnsafeBytes { bytes in
      guard let base = bytes.baseAddress else { return }
      var offset = 0
      while offset < bytes.count {
        let written = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
        if written < 0 && errno == EINTR { continue }
        guard written > 0 else { throw error }
        offset += written
      }
    }
  }

  private static func isSafeLeafName(_ name: String) -> Bool {
    !name.isEmpty && !name.contains("/") && !name.utf8.contains(0) && name != "." && name != ".."
  }

  private static func sanitizeBackupLabel(_ label: String) -> String {
    let bytes = Array(label.utf8)
    guard !bytes.isEmpty, bytes.count <= 64 else { return "" }
    // Reject any disallowed character outright instead of stripping (prevents path/label collisions).
    guard bytes.allSatisfy({ byte in
      (byte >= 0x30 && byte <= 0x39)
        || (byte >= 0x41 && byte <= 0x5A)
        || (byte >= 0x61 && byte <= 0x7A)
        || byte == 0x2D
        || byte == 0x5F
        || byte == 0x2E
    }) else {
      return ""
    }
    guard bytes[0] != 0x2E, bytes[bytes.count - 1] != 0x2E, !label.contains("..") else {
      return ""
    }
    return label
  }

  private static func isPrivateDirectory(_ status: stat) -> Bool {
    (status.st_mode & S_IFMT) == S_IFDIR
      && status.st_uid == getuid()
      && (status.st_mode & 0o7777) == 0o700
  }

  private static func isPrivateFile(
    _ status: stat,
    allowedMode: mode_t,
    maxBytes: Int
  ) -> Bool {
    (status.st_mode & S_IFMT) == S_IFREG
      && status.st_uid == getuid()
      && status.st_nlink == 1
      && (status.st_mode & 0o7777) == allowedMode
      && status.st_size >= 0
      && status.st_size <= off_t(maxBytes)
  }

  private static func sameFile(_ lhs: stat, _ rhs: stat) -> Bool {
    lhs.st_dev == rhs.st_dev
      && lhs.st_ino == rhs.st_ino
      && lhs.st_size == rhs.st_size
      && lhs.st_mtimespec.tv_sec == rhs.st_mtimespec.tv_sec
      && lhs.st_mtimespec.tv_nsec == rhs.st_mtimespec.tv_nsec
      && lhs.st_ctimespec.tv_sec == rhs.st_ctimespec.tv_sec
      && lhs.st_ctimespec.tv_nsec == rhs.st_ctimespec.tv_nsec
  }
}
