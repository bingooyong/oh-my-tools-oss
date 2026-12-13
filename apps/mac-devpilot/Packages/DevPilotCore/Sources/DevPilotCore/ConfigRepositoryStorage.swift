import Darwin
import Foundation

/// All operations stay relative to the held private directory descriptor. Path rechecks detect
/// replacement; POSIX checks do not claim atomicity against arbitrary same-UID concurrent edits.
final class CatalogPrivateDirectory: Sendable {
  private let directory: URL
  private let descriptor: Int32
  private let device: dev_t
  private let inode: ino_t
  private static let maximumBytes = 1_048_576

  init(directory: URL) throws {
    guard PathResolver.isAbsoluteFileURL(directory) else {
      throw ConfigRepositoryError.unsafeStorage
    }
    let resolvedDirectory = directory.standardizedFileURL
    var pathStatus = stat()
    if lstat(resolvedDirectory.path, &pathStatus) != 0 {
      guard errno == ENOENT else { throw ConfigRepositoryError.unsafeStorage }
      guard mkdir(resolvedDirectory.path, 0o700) == 0 || errno == EEXIST else {
        throw ConfigRepositoryError.ioFailed
      }
    }
    let fd = open(resolvedDirectory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
    guard fd >= 0 else { throw ConfigRepositoryError.unsafeStorage }
    var status = stat()
    guard fstat(fd, &status) == 0, Self.isPrivateDirectory(status) else {
      _ = close(fd)
      throw ConfigRepositoryError.unsafeStorage
    }
    guard lstat(resolvedDirectory.path, &pathStatus) == 0, Self.isPrivateDirectory(pathStatus),
      pathStatus.st_dev == status.st_dev, pathStatus.st_ino == status.st_ino
    else {
      _ = close(fd)
      throw ConfigRepositoryError.unsafeStorage
    }
    self.directory = resolvedDirectory
    descriptor = fd
    device = status.st_dev
    inode = status.st_ino
  }

  deinit { _ = close(descriptor) }

  func validateIdentity() throws {
    var path = stat()
    var held = stat()
    guard lstat(directory.path, &path) == 0, fstat(descriptor, &held) == 0,
      Self.isPrivateDirectory(path), Self.isPrivateDirectory(held),
      path.st_dev == device, path.st_ino == inode,
      held.st_dev == device, held.st_ino == inode
    else { throw ConfigRepositoryError.unsafeStorage }
  }

  struct FileStatSignature: Equatable, Sendable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let mtimeSec: Int
    let mtimeNsec: Int
    let ctimeSec: Int
    let ctimeNsec: Int
    let mode: mode_t
    let uid: uid_t
    let nlink: nlink_t
  }

  /// Fast descriptor-relative `fstatat` metadata signature (zero file opens, zero reads).
  /// Throws `.unsafeStorage` if the directory or target entry violates private file invariants.
  func statSignature(_ name: String) throws -> FileStatSignature? {
    guard let status = try fileRecord(name) else { return nil }
    return FileStatSignature(
      device: status.st_dev,
      inode: status.st_ino,
      size: status.st_size,
      mtimeSec: status.st_mtimespec.tv_sec,
      mtimeNsec: status.st_mtimespec.tv_nsec,
      ctimeSec: status.st_ctimespec.tv_sec,
      ctimeNsec: status.st_ctimespec.tv_nsec,
      mode: status.st_mode,
      uid: status.st_uid,
      nlink: status.st_nlink
    )
  }

  func read(_ name: String) throws -> Data? {
    try validateIdentity()
    guard let pathRecord = try fileRecord(name) else { return nil }
    let fd = openat(descriptor, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { throw ConfigRepositoryError.unsafeStorage }
    defer { _ = close(fd) }
    var held = stat()
    guard fstat(fd, &held) == 0, Self.isPrivateFile(held), Self.sameFile(pathRecord, held) else {
      throw ConfigRepositoryError.unsafeStorage
    }
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: 16_384)
    while true {
      let count = Darwin.read(fd, &buffer, buffer.count)
      if count < 0 && errno == EINTR { continue }
      guard count >= 0 else { throw ConfigRepositoryError.ioFailed }
      if count == 0 { break }
      guard result.count + count <= Self.maximumBytes else {
        throw ConfigRepositoryError.unsafeStorage
      }
      result.append(contentsOf: buffer.prefix(count))
    }
    var final = stat()
    guard fstat(fd, &final) == 0, Self.isPrivateFile(final), Self.sameFile(held, final),
      result.count == final.st_size, let pathFinal = try fileRecord(name),
      Self.sameFile(final, pathFinal)
    else { throw ConfigRepositoryError.conflict }
    try validateIdentity()
    return result
  }

  func replace(_ data: Data, named name: String, expected: Data?) throws {
    guard data.count <= Self.maximumBytes else { throw ConfigRepositoryError.ioFailed }
    guard try read(name) == expected else { throw ConfigRepositoryError.conflict }
    let temporary = ".catalog-write-" + UUID().uuidString
    let fd = openat(
      descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { throw ConfigRepositoryError.ioFailed }
    defer {
      _ = close(fd)
      _ = unlinkat(descriptor, temporary, 0)
    }
    var status = stat()
    guard fstat(fd, &status) == 0, Self.isPrivateFile(status) else {
      throw ConfigRepositoryError.unsafeStorage
    }
    try data.withUnsafeBytes { bytes in
      guard let base = bytes.baseAddress else { return }
      var offset = 0
      while offset < bytes.count {
        let count = Darwin.write(fd, base.advanced(by: offset), bytes.count - offset)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { throw ConfigRepositoryError.ioFailed }
        offset += count
      }
    }
    guard fsync(fd) == 0 else { throw ConfigRepositoryError.ioFailed }
    guard try read(name) == expected else { throw ConfigRepositoryError.conflict }
    if expected == nil {
      // linkat publishes a complete file exclusively. A race creating the destination fails;
      // unlike rename, initialization never overwrites another process's first configuration.
      guard linkat(descriptor, temporary, descriptor, name, 0) == 0 else {
        throw errno == EEXIST ? ConfigRepositoryError.conflict : ConfigRepositoryError.ioFailed
      }
      guard unlinkat(descriptor, temporary, 0) == 0 else { throw ConfigRepositoryError.ioFailed }
    } else {
      guard renameat(descriptor, temporary, descriptor, name) == 0 else {
        throw ConfigRepositoryError.ioFailed
      }
    }
    guard fsync(descriptor) == 0 else { throw ConfigRepositoryError.ioFailed }
    guard try read(name) == data else { throw ConfigRepositoryError.verificationFailed }
  }

  private func fileRecord(_ name: String) throws -> stat? {
    guard !name.isEmpty, !name.contains("/"), !name.utf8.contains(0), name != ".", name != ".."
    else {
      throw ConfigRepositoryError.unsafeStorage
    }
    var status = stat()
    guard fstatat(descriptor, name, &status, AT_SYMLINK_NOFOLLOW) == 0 else {
      if errno == ENOENT { return nil }
      throw ConfigRepositoryError.ioFailed
    }
    guard Self.isPrivateFile(status) else { throw ConfigRepositoryError.unsafeStorage }
    return status
  }

  private static func isPrivateDirectory(_ status: stat) -> Bool {
    (status.st_mode & S_IFMT) == S_IFDIR && status.st_uid == getuid()
      && (status.st_mode & 0o7777) == 0o700
  }

  private static func isPrivateFile(_ status: stat) -> Bool {
    (status.st_mode & S_IFMT) == S_IFREG && status.st_uid == getuid()
      && status.st_nlink == 1 && (status.st_mode & 0o7777) == 0o600
      && status.st_size >= 0 && status.st_size <= maximumBytes
  }

  private static func sameFile(_ lhs: stat, _ rhs: stat) -> Bool {
    lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino && lhs.st_size == rhs.st_size
      && lhs.st_mtimespec.tv_sec == rhs.st_mtimespec.tv_sec
      && lhs.st_mtimespec.tv_nsec == rhs.st_mtimespec.tv_nsec
      && lhs.st_ctimespec.tv_sec == rhs.st_ctimespec.tv_sec
      && lhs.st_ctimespec.tv_nsec == rhs.st_ctimespec.tv_nsec
  }
}
