import Darwin
import Foundation
import UniformTypeIdentifiers

public enum FileIdentityError: Error, Equatable, Sendable {
  case invalidRoot
  case invalidPath
  case pathEscapesRoot
  case permissionDenied
  case unavailable
  case remoteVolume
  case crossVolume
  case hardExcluded
  case unsafeLink
  case unsupportedType
  case rootIdentityChanged
  case targetIdentityChanged
}

/// The stored URL and identity must be reauthorized together when restoring a saved root.
public struct FileSearchRoot: Equatable, Sendable {
  public let id: UUID
  public let url: URL
  public let snapshot: FileIdentitySnapshot
  public let excludedRelativePaths: Set<String>
  private let ancestors: [FileIdentitySnapshot]

  public static func authorize(
    directory: URL, excludedRelativePaths: Set<String> = []
  ) throws -> FileSearchRoot {
    try FileSearchRoot(url: directory, excludedRelativePaths: excludedRelativePaths)
  }

  public init(
    id: UUID = UUID(), url: URL, excludedRelativePaths: Set<String> = [],
    expectedSnapshot: FileIdentitySnapshot? = nil
  ) throws {
    let normalized = try FileSearchPath.normalizedDirectoryURL(url)
    let exclusions = try excludedRelativePaths.map { path in
      let value = try FileSearchPath.normalizeRelativePath(path)
      guard !value.isEmpty else { throw FileIdentityError.invalidPath }
      return FileSearchPath.fold(value)
    }
    let directory = try FileSearchDescriptor.root(at: normalized)
    if let expectedSnapshot, !directory.snapshot.sameDirectory(as: expectedSnapshot) {
      throw FileIdentityError.rootIdentityChanged
    }
    self.id = id
    self.url = normalized
    self.snapshot = directory.snapshot
    self.excludedRelativePaths = Set(exclusions)
    self.ancestors = directory.directoryChain
  }

  func open() throws -> FileSearchDescriptor {
    let directory = try FileSearchDescriptor.root(at: url, expected: ancestors)
    guard directory.snapshot.sameDirectory(as: snapshot) else {
      throw FileIdentityError.rootIdentityChanged
    }
    return directory
  }

  func permits(_ path: String, foldedName: String) -> Bool {
    guard !FileSearchSensitivePath.excludesComponent(foldedName) else { return false }
    guard !excludedRelativePaths.isEmpty else { return true }
    let folded = FileSearchPath.fold(path)
    return !excludedRelativePaths.contains { pattern in
      fnmatch(pattern, folded, FNM_PATHNAME) == 0
        || (!pattern.contains("/") && fnmatch(pattern, foldedName, FNM_PATHNAME) == 0)
    }
  }
}

enum FileSearchPath {
  static let maximumBytes = 8192
  private static let locale = Locale(identifier: "en_US_POSIX")

  static func fold(_ text: String) -> String {
    text.folding(options: [.caseInsensitive, .widthInsensitive], locale: locale)
      .precomposedStringWithCanonicalMapping
  }

  static func normalizedDirectoryURL(_ url: URL) throws -> URL {
    guard url.isFileURL, (url.host ?? "").isEmpty, url.query == nil, url.fragment == nil,
      !url.path(percentEncoded: true).lowercased().contains("%2f")
    else { throw FileIdentityError.invalidRoot }
    let path = url.path(percentEncoded: false)
    guard path.hasPrefix("/"), path.utf8.count <= maximumBytes else {
      throw FileIdentityError.invalidRoot
    }
    let normalized = try normalizeRelativePath(String(path.dropFirst()))
    // Lexical, prefix-only rewrite for macOS root-level symlinks (/var -> /private/var,
    // /tmp -> /private/tmp). Never resolve user-controlled symlinks via realpath().
    let canonicalized: String
    if normalized == "var" || normalized.hasPrefix("var/") {
      canonicalized = "private/" + normalized
    } else if normalized == "tmp" || normalized.hasPrefix("tmp/") {
      canonicalized = "private/" + normalized
    } else {
      canonicalized = normalized
    }
    let folded = "/" + fold(canonicalized)
    let home = fold(FileManager.default.homeDirectoryForCurrentUser.path)
    let dataPrefix = "/system/volumes/data"
    let logical =
      folded.hasPrefix(dataPrefix + "/") ? String(folded.dropFirst(dataPrefix.count)) : folded
    guard !canonicalized.isEmpty, folded != dataPrefix, logical != home,
      !home.hasPrefix(logical + "/"), !FileSearchSensitivePath.isHardExcluded(canonicalized)
    else { throw FileIdentityError.invalidRoot }
    // standardizedFileURL can turn /private/var into /var, a symlink on macOS.
    return URL(fileURLWithPath: "/" + canonicalized, isDirectory: true)
  }

  static func normalizeRelativePath(_ path: String) throws -> String {
    guard !path.hasPrefix("/"), !path.contains("\0"), path.utf8.count <= maximumBytes else {
      throw FileIdentityError.invalidPath
    }
    var components: [Substring] = []
    for component in path.split(separator: "/") where component != "." {
      guard component != ".." else { throw FileIdentityError.pathEscapesRoot }
      components.append(component)
    }
    return components.joined(separator: "/")
  }
}

public enum FileSearchSensitivePath {
  public static func isHardExcluded(_ path: String) -> Bool {
    path.split(separator: "/").contains { excludesComponent(FileSearchPath.fold(String($0))) }
  }

  public static func excludesComponent(_ folded: String) -> Bool {
    switch folded {
    case ".ssh", ".aws", "keychains", ".npmrc", ".netrc": return true
    default:
      return folded.hasPrefix(".env") || folded.hasPrefix("id_rsa")
        || folded.hasSuffix(".pem") || folded.hasSuffix(".key") || folded.hasSuffix(".p12")
    }
  }
}

extension FileIdentitySnapshot {
  fileprivate init(_ value: stat) {
    self.init(
      device: UInt64(UInt32(bitPattern: value.st_dev)), inode: value.st_ino,
      size: UInt64(clamping: value.st_size),
      modifiedAtNanoseconds: Self.nanoseconds(value.st_mtimespec),
      permissions: value.st_mode & 0o7777, owner: value.st_uid)
  }

  fileprivate static func nanoseconds(_ time: timespec) -> Int64 {
    let (seconds, overflow) = Int64(time.tv_sec).multipliedReportingOverflow(by: 1_000_000_000)
    let (value, carry) = seconds.addingReportingOverflow(Int64(time.tv_nsec))
    return overflow || carry ? (time.tv_sec < 0 ? .min : .max) : value
  }

  func sameDirectory(as other: Self) -> Bool {
    // Directory contents may change without replacing the authorized directory.
    device == other.device && inode == other.inode && owner == other.owner
      && permissions == other.permissions
  }
}

/// Each descriptor keeps its parent alive until the operation finishes. A preflight stat
/// rejects special files before open. Only fstat on the opened descriptor establishes identity.
final class FileSearchDescriptor: Sendable {
  let fd: Int32
  let snapshot: FileIdentitySnapshot
  let createdAtNanoseconds: Int64
  let kind: FileKind
  private let parent: FileSearchDescriptor?
  private let name: String

  private init(fd: Int32, status: stat, parent: FileSearchDescriptor?, name: String) {
    self.fd = fd
    self.parent = parent
    self.name = name
    snapshot = FileIdentitySnapshot(status)
    createdAtNanoseconds = FileIdentitySnapshot.nanoseconds(status.st_birthtimespec)
    kind = status.st_mode & S_IFMT == S_IFDIR ? .directory : .regularFile
  }

  deinit { Darwin.close(fd) }

  var directoryChain: [FileIdentitySnapshot] {
    guard let parent else { return [] }
    return parent.directoryChain + [snapshot]
  }

  static func root(at url: URL, expected: [FileIdentitySnapshot]? = nil) throws
    -> FileSearchDescriptor
  {
    let descriptor = Darwin.open("/", O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
    guard descriptor >= 0 else { throw FileIdentityError.unavailable }
    var status = stat()
    guard fstat(descriptor, &status) == 0 else {
      Darwin.close(descriptor)
      throw FileIdentityError.unavailable
    }
    var current = FileSearchDescriptor(fd: descriptor, status: status, parent: nil, name: "")
    let components = url.pathComponents.dropFirst()
    guard !components.isEmpty, expected == nil || expected?.count == components.count else {
      throw FileIdentityError.invalidRoot
    }
    for (offset, component) in components.enumerated() {
      let child = try current.openChild(component, directoryOnly: true)
      if let expected, !child.snapshot.sameDirectory(as: expected[offset]) {
        throw FileIdentityError.rootIdentityChanged
      }
      current = child
    }
    guard current.snapshot.owner == geteuid(), current.snapshot.permissions & 0o500 == 0o500
    else { throw FileIdentityError.permissionDenied }
    try current.checkBinding()
    return current
  }

  private static func checkType(_ status: stat) throws {
    switch status.st_mode & S_IFMT {
    case S_IFLNK: throw FileIdentityError.unsafeLink
    case S_IFREG:
      guard status.st_nlink == 1 else { throw FileIdentityError.unsafeLink }
    case S_IFDIR: break
    default: throw FileIdentityError.unsupportedType
    }
  }

  private func lookup(_ component: String) throws -> stat {
    var value = stat()
    guard fstatat(fd, component, &value, AT_SYMLINK_NOFOLLOW) == 0 else {
      throw Self.descriptorError()
    }
    try Self.checkType(value)
    return value
  }

  private static func descriptorError() -> FileIdentityError {
    switch errno {
    case EPERM, EACCES: return .permissionDenied
    case ELOOP: return .unsafeLink
    default: return .unavailable
    }
  }

  static func checkLocal(_ flags: UInt32) throws {
    guard flags & UInt32(MNT_LOCAL) != 0 else { throw FileIdentityError.remoteVolume }
  }

  func openChild(_ component: String, directoryOnly: Bool = false) throws -> FileSearchDescriptor {
    guard !component.isEmpty, !component.contains("/"), !component.contains("\0"),
      component != ".", component != ".."
    else { throw FileIdentityError.invalidPath }
    let before = try lookup(component)
    let directory = before.st_mode & S_IFMT == S_IFDIR
    guard !directoryOnly || directory else { throw FileIdentityError.invalidRoot }
    try requireSameDevice(FileIdentitySnapshot(before).device)
    let flags = O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW | (directory ? O_DIRECTORY : 0)
    let descriptor = openat(fd, component, flags)
    guard descriptor >= 0 else { throw Self.descriptorError() }
    var opened = stat()
    guard fstat(descriptor, &opened) == 0 else {
      Darwin.close(descriptor)
      throw FileIdentityError.unavailable
    }
    let child = FileSearchDescriptor(fd: descriptor, status: opened, parent: self, name: component)
    try Self.checkType(opened)
    // Another writer may change a directory's size and mtime between lookup
    // and openat without replacing it. Files still require an exact snapshot.
    let prior = FileIdentitySnapshot(before)
    guard opened.st_mode & S_IFMT == before.st_mode & S_IFMT,
      directory ? child.snapshot.sameDirectory(as: prior) : child.snapshot == prior
    else { throw FileIdentityError.targetIdentityChanged }
    if directory {
      var filesystem = statfs()
      guard fstatfs(descriptor, &filesystem) == 0 else { throw FileIdentityError.unavailable }
      try Self.checkLocal(filesystem.f_flags)
      let ext = (component as NSString).pathExtension
      if !ext.isEmpty, let type = UTType(filenameExtension: ext, conformingTo: .directory),
        type.conforms(to: .package) || type.conforms(to: .bundle)
      {
        throw FileIdentityError.unsupportedType
      }
    }
    try child.rejectFinderAliasOrBundle()
    return child
  }

  func requireSameDevice(_ device: UInt64) throws {
    guard snapshot.device == device else { throw FileIdentityError.crossVolume }
  }

  private func rejectFinderAliasOrBundle() throws {
    var info = [UInt8](repeating: 0, count: 32)
    let length = fgetxattr(fd, "com.apple.FinderInfo", &info, info.count, 0, 0)
    if length == -1, errno == ENOATTR { return }
    guard length == info.count else { throw FileIdentityError.unavailable }
    // Finder flags are big endian. kIsAlias and directory kHasBundle are unsafe to traverse.
    let flags = info[8]
    guard flags & 0x80 == 0, kind != .directory || flags & 0x20 == 0 else {
      throw FileIdentityError.unsafeLink
    }
  }

  func checkBinding(requireExactSnapshot: Bool = false) throws {
    guard let parent else { return }
    try parent.checkBinding()
    let bound = try parent.lookup(name)
    var held = stat()
    guard fstat(fd, &held) == 0 else { throw FileIdentityError.unavailable }
    try Self.checkType(held)
    let actual = FileIdentitySnapshot(held)
    let binding = FileIdentitySnapshot(bound)
    let traversingDirectory = kind == .directory && !requireExactSnapshot
    guard held.st_mode & S_IFMT == bound.st_mode & S_IFMT,
      traversingDirectory
        ? actual.sameDirectory(as: binding) && actual.sameDirectory(as: snapshot)
        : actual == binding && actual == snapshot
    else { throw FileIdentityError.targetIdentityChanged }
    try rejectFinderAliasOrBundle()
  }
}
