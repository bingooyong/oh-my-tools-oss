import CryptoKit
import Darwin
import Foundation

/// Private ownership is separate from portable YAML. A missing or unsafe record
/// never upgrades an externally discovered process into an owned service.
final class ManagedOwnershipStore: @unchecked Sendable {
  private let directory: URL
  private let descriptor: Int32
  private let device: Int32
  private let inode: UInt64

  init(directory: URL) throws {
    guard PathResolver.isAbsoluteFileURL(directory) else { throw ManagedServiceError.unsafeStorage }
    self.directory = directory.standardizedFileURL
    if mkdir(directory.path, 0o700) != 0 && errno != EEXIST {
      throw ManagedServiceError.unsafeStorage
    }
    let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw ManagedServiceError.unsafeStorage }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
      info.st_uid == getuid(), info.st_mode & 0o777 == 0o700
    else {
      _ = close(fd)
      throw ManagedServiceError.unsafeStorage
    }
    descriptor = fd
    device = info.st_dev
    inode = info.st_ino
  }
  deinit { _ = close(descriptor) }

  func load(serviceID: String) throws -> ManagedOwnershipRecord? {
    try validateDirectory()
    return try readFile(filename(serviceID), expectedServiceID: serviceID)
  }

  private func readFile(_ filename: String, expectedServiceID: String? = nil) throws
    -> ManagedOwnershipRecord?
  {
    let fd = openat(descriptor, filename, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    if fd < 0 && errno == ENOENT { return nil }
    guard fd >= 0 else { throw ManagedServiceError.unsafeStorage }
    defer { _ = close(fd) }
    let size = try validateFile(fd)
    var bytes = [UInt8](repeating: 0, count: size + 1)
    let count = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
    guard count == size else { throw ManagedServiceError.unsafeStorage }
    let value = try JSONDecoder().decode(
      ManagedOwnershipRecord.self, from: Data(bytes.prefix(size)))
    guard expectedServiceID.map({ value.serviceID == $0 }) ?? true,
      self.filename(value.serviceID) == filename
    else { throw ManagedServiceError.unsafeStorage }
    return value
  }

  func allRecords() throws -> [ManagedOwnershipRecord] {
    try validateDirectory()
    let copied = openat(descriptor, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard copied >= 0 else { throw ManagedServiceError.unsafeStorage }
    guard let directoryStream = fdopendir(copied) else {
      _ = close(copied)
      throw ManagedServiceError.unsafeStorage
    }
    defer { closedir(directoryStream) }
    var result: [ManagedOwnershipRecord] = []
    var visited = 0
    while true {
      errno = 0
      guard let entry = readdir(directoryStream) else {
        guard errno == 0 else { throw ManagedServiceError.unsafeStorage }
        break
      }
      visited += 1
      guard visited <= 2_048 else { throw ManagedServiceError.unsafeStorage }
      let name = withUnsafePointer(to: &entry.pointee.d_name) {
        $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
      }
      guard name.count == 69, name.hasSuffix(".json"),
        name.dropLast(5).utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
      else { continue }
      guard let record = try readFile(name), result.count < 1_024 else {
        throw ManagedServiceError.unsafeStorage
      }
      result.append(record)
    }
    try validateDirectory()
    return result
  }

  func save(_ record: ManagedOwnershipRecord) throws {
    try validateDirectory()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(record)
    guard data.count <= 65_536 else { throw ManagedServiceError.unsafeStorage }
    // Validate the destination too; never replace unsafe external material.
    _ = try load(serviceID: record.serviceID)
    let temporary = "pending-\(UUID().uuidString).json"
    let fd = openat(
      descriptor, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw ManagedServiceError.unsafeStorage }
    defer {
      _ = close(fd)
      _ = unlinkat(descriptor, temporary, 0)
    }
    try data.withUnsafeBytes { bytes in
      var offset = 0
      while offset < bytes.count {
        let count = Darwin.write(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
        if count < 0 && errno == EINTR { continue }
        guard count > 0 else { throw ManagedServiceError.unsafeStorage }
        offset += count
      }
    }
    guard fsync(fd) == 0 else { throw ManagedServiceError.unsafeStorage }
    try validateDirectory()
    guard renameat(descriptor, temporary, descriptor, filename(record.serviceID)) == 0,
      fsync(descriptor) == 0
    else { throw ManagedServiceError.unsafeStorage }
  }

  private func filename(_ serviceID: String) -> String {
    SHA256.hash(data: Data(serviceID.utf8)).map { String(format: "%02x", $0) }.joined() + ".json"
  }
  private func validateDirectory() throws {
    var info = stat()
    var pathInfo = stat()
    guard fstat(descriptor, &info) == 0, lstat(directory.path, &pathInfo) == 0,
      info.st_dev == device, info.st_ino == inode, pathInfo.st_dev == device,
      pathInfo.st_ino == inode,
      info.st_mode & S_IFMT == S_IFDIR, pathInfo.st_mode & S_IFMT == S_IFDIR,
      info.st_uid == getuid(), info.st_mode & 0o777 == 0o700,
      pathInfo.st_uid == getuid(), pathInfo.st_mode & 0o777 == 0o700
    else { throw ManagedServiceError.unsafeStorage }
  }
  private func validateFile(_ fd: Int32) throws -> Int {
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_uid == getuid(), info.st_nlink == 1, info.st_mode & 0o777 == 0o600,
      info.st_size > 0, info.st_size <= 65_536
    else { throw ManagedServiceError.unsafeStorage }
    return Int(info.st_size)
  }
}
