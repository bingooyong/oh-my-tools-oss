import Darwin
import Foundation

public struct SSHHostEntry: Identifiable, Equatable, Sendable {
  public let id: String
  public let alias: String
  public let hostName: String?
  public let user: String?
  public let port: Int?
  public let proxyJump: String?
  public let sourceFileName: String

  public init(
    alias: String,
    hostName: String? = nil,
    user: String? = nil,
    port: Int? = nil,
    proxyJump: String? = nil,
    sourceFileName: String
  ) {
    self.id = alias
    self.alias = alias
    self.hostName = hostName
    self.user = user
    self.port = port
    self.proxyJump = proxyJump
    self.sourceFileName = sourceFileName
  }
}

public struct SSHConfigLoadResult: Equatable, Sendable {
  public let hosts: [SSHHostEntry]
  public let skippedUnsafeIncludes: Int
  public let skippedInvalidAliases: Int
  public let wasTruncated: Bool

  public init(
    hosts: [SSHHostEntry],
    skippedUnsafeIncludes: Int = 0,
    skippedInvalidAliases: Int = 0,
    wasTruncated: Bool = false
  ) {
    self.hosts = hosts
    self.skippedUnsafeIncludes = skippedUnsafeIncludes
    self.skippedInvalidAliases = skippedInvalidAliases
    self.wasTruncated = wasTruncated
  }
}

/// Safe, read-only `~/.ssh/config` parser.
///
/// Security invariants:
/// - Never reads, stores, or exposes `IdentityFile`.
/// - Opens only regular files owned by the current UID via `O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC`.
/// - Canonicalizes `sshDirectory` and every `Include` target via `realpath` and enforces strict
///   containment inside `canonicalSSHDir + "/"` (rejecting `../` traversal and escaping symlinks).
/// - Bounds total parsed bytes (`256 KiB`) and `Include` recursion depth (`4`).
/// - Dedup rule: OpenSSH first-match wins per exact alias (keeps first `Host` entry encountered).
public enum SSHConfigParser {
  public static let maximumTotalBytes = 256 * 1024
  public static let maximumIncludeDepth = 4

  private struct PendingHostBlock {
    var aliases: [String]
    var hostName: String?
    var user: String?
    var port: Int?
    var proxyJump: String?
  }

  private struct LoadState {
    let canonicalSSHDir: String
    let canonicalCurrentHome: String?
    let currentUID: uid_t
    var remainingBytes: Int
    var visitedCanonicalPaths: Set<String> = []
    var seenAliases: Set<String> = []
    var hosts: [SSHHostEntry] = []
    var skippedUnsafeIncludes: Int = 0
    var skippedInvalidAliases: Int = 0
    var wasTruncated: Bool = false
  }

  public static func load(
    sshDirectory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
      ".ssh", isDirectory: true
    )
  ) -> SSHConfigLoadResult {
    guard let canonicalSSHDir = canonicalPath(sshDirectory.path) else {
      return SSHConfigLoadResult(hosts: [])
    }
    let canonicalCurrentHome = canonicalPath(FileManager.default.homeDirectoryForCurrentUser.path)
    var state = LoadState(
      canonicalSSHDir: canonicalSSHDir,
      canonicalCurrentHome: canonicalCurrentHome,
      currentUID: getuid(),
      remainingBytes: maximumTotalBytes
    )

    let rootConfigPath = canonicalSSHDir + "/config"
    parseFile(at: rootConfigPath, depth: 0, isRoot: true, state: &state)

    return SSHConfigLoadResult(
      hosts: state.hosts,
      skippedUnsafeIncludes: state.skippedUnsafeIncludes,
      skippedInvalidAliases: state.skippedInvalidAliases,
      wasTruncated: state.wasTruncated
    )
  }

  /// Strict alias allowlist: `^[A-Za-z0-9._-]+$`, length `1...128`, never starting with `-`
  /// to prevent SSH option injection and shell metacharacter smuggling.
  public static func isValidAlias(_ alias: String) -> Bool {
    let utf8 = alias.utf8
    guard utf8.count >= 1, utf8.count <= 128, let first = utf8.first, first != 0x2D else {
      return false
    }
    return utf8.allSatisfy { byte in
      (byte >= 0x41 && byte <= 0x5A) // A-Z
        || (byte >= 0x61 && byte <= 0x7A) // a-z
        || (byte >= 0x30 && byte <= 0x39) // 0-9
        || byte == 0x2E // .
        || byte == 0x5F // _
        || byte == 0x2D // -
    }
  }

  public static func safeSSHCommand(for alias: String) -> String? {
    guard isValidAlias(alias) else { return nil }
    return "ssh \(alias)"
  }

  public static func filter(_ hosts: [SSHHostEntry], query: String) -> [SSHHostEntry] {
    let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !needle.isEmpty else { return hosts }
    return hosts.filter { entry in
      if entry.alias.lowercased().contains(needle) { return true }
      if let hostName = entry.hostName, hostName.lowercased().contains(needle) { return true }
      if let user = entry.user, user.lowercased().contains(needle) { return true }
      if let proxyJump = entry.proxyJump, proxyJump.lowercased().contains(needle) { return true }
      if entry.sourceFileName.lowercased().contains(needle) { return true }
      return false
    }
  }

  // MARK: - Recursive parsing

  private static func parseFile(
    at rawPath: String,
    depth: Int,
    isRoot: Bool,
    state: inout LoadState
  ) {
    guard state.remainingBytes > 0 else {
      state.wasTruncated = true
      return
    }

    let requiredPrefix = state.canonicalSSHDir + "/"
    guard isNotSymlinkOrMissing(path: rawPath) else {
      if !isRoot {
        state.skippedUnsafeIncludes += 1
      }
      return
    }

    guard let canonical = canonicalPath(rawPath) else {
      return
    }
    guard canonical.hasPrefix(requiredPrefix) else {
      if !isRoot {
        state.skippedUnsafeIncludes += 1
      }
      return
    }
    guard !state.visitedCanonicalPaths.contains(canonical) else {
      return
    }

    let readResult = readRegularFileOwnedByCurrentUser(
      path: canonical,
      expectedUID: state.currentUID,
      maxBytes: state.remainingBytes
    )
    switch readResult {
    case .missing:
      return
    case .unsafe:
      if !isRoot {
        state.skippedUnsafeIncludes += 1
      }
      return
    case .loaded(let data, let truncated):
      state.visitedCanonicalPaths.insert(canonical)
      if truncated {
        state.wasTruncated = true
        state.remainingBytes = 0
      } else {
        state.remainingBytes = max(0, state.remainingBytes - data.count)
      }

      var text = String(decoding: data, as: UTF8.self)
      if truncated, let lastNewline = text.lastIndex(of: "\n") {
        text = String(text[..<lastNewline])
      } else if truncated {
        text = ""
      }

      let sourceFileName = String(canonical.dropFirst(requiredPrefix.count))
      parseContent(text, sourceFileName: sourceFileName, depth: depth, state: &state)
    }
  }

  private static func parseContent(
    _ text: String,
    sourceFileName: String,
    depth: Int,
    state: inout LoadState
  ) {
    var pending: PendingHostBlock?

    func flushPending() {
      guard let block = pending else { return }
      pending = nil
      for alias in block.aliases where !state.seenAliases.contains(alias) {
        state.seenAliases.insert(alias)
        state.hosts.append(
          SSHHostEntry(
            alias: alias,
            hostName: block.hostName,
            user: block.user,
            port: block.port,
            proxyJump: block.proxyJump,
            sourceFileName: sourceFileName
          )
        )
      }
    }

    for rawLine in text.split(whereSeparator: { $0.isNewline }) {
      let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
      guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
      guard let (keyword, value) = splitDirective(trimmed) else { continue }

      switch keyword {
      case "host":
        flushPending()
        let patterns = splitArguments(value)
        var validAliases: [String] = []
        for pattern in patterns {
          if pattern.contains("*") || pattern.contains("?") || pattern.contains("!") {
            continue
          }
          if isValidAlias(pattern) {
            validAliases.append(pattern)
          } else {
            state.skippedInvalidAliases += 1
          }
        }
        pending = PendingHostBlock(aliases: validAliases)

      case "match":
        flushPending()

      case "include":
        flushPending()
        let patterns = splitArguments(value)
        for pattern in patterns {
          guard depth < maximumIncludeDepth else {
            state.skippedUnsafeIncludes += 1
            continue
          }
          let resolvedTargets = resolveIncludePattern(pattern, state: &state)
          for target in resolvedTargets {
            if state.remainingBytes <= 0 {
              state.wasTruncated = true
              break
            }
            parseFile(at: target, depth: depth + 1, isRoot: false, state: &state)
          }
        }

      case "hostname":
        guard var block = pending, block.hostName == nil else { continue }
        block.hostName = scrubSensitiveField(stripSurroundingQuotes(value))
        pending = block

      case "user":
        guard var block = pending, block.user == nil else { continue }
        block.user = scrubSensitiveField(stripSurroundingQuotes(value))
        pending = block

      case "port":
        guard var block = pending, block.port == nil else { continue }
        let cleaned = stripSurroundingQuotes(value)
        if let port = Int(cleaned), (1...65535).contains(port) {
          block.port = port
          pending = block
        }

      case "proxyjump":
        guard var block = pending, block.proxyJump == nil else { continue }
        block.proxyJump = scrubSensitiveField(stripSurroundingQuotes(value))
        pending = block

      case "identityfile":
        // Explicitly ignored: never read, inspect, or expose key paths or contents.
        continue

      default:
        continue
      }
    }

    flushPending()
  }

  // MARK: - Include resolution

  private static func resolveIncludePattern(_ rawPattern: String, state: inout LoadState) -> [String]
  {
    let pattern = rawPattern.trimmingCharacters(in: .whitespaces)
    guard !pattern.isEmpty else { return [] }

    // Reject path traversal segments outright.
    if pattern.split(separator: "/").contains("..") {
      state.skippedUnsafeIncludes += 1
      return []
    }

    let expanded: String
    if pattern.hasPrefix("~/") {
      let sshParent = URL(fileURLWithPath: state.canonicalSSHDir)
        .deletingLastPathComponent()
        .path
      guard let currentHome = state.canonicalCurrentHome, sshParent == currentHome else {
        state.skippedUnsafeIncludes += 1
        return []
      }
      expanded = currentHome + "/" + pattern.dropFirst(2)
    } else if pattern.hasPrefix("~") {
      // `~otheruser/...` or bare `~` are rejected.
      state.skippedUnsafeIncludes += 1
      return []
    } else if pattern.hasPrefix("/") {
      expanded = pattern
    } else {
      expanded = state.canonicalSSHDir + "/" + pattern
    }

    let requiredPrefix = state.canonicalSSHDir + "/"
    let hasGlob = expanded.contains("*") || expanded.contains("?") || expanded.contains("[")
    guard hasGlob else {
      guard isNotSymlinkOrMissing(path: expanded) else {
        state.skippedUnsafeIncludes += 1
        return []
      }
      guard let canonical = canonicalPath(expanded) else {
        // Non-existent optional include target: ignore without flagging as unsafe.
        return []
      }
      guard canonical.hasPrefix(requiredPrefix) else {
        state.skippedUnsafeIncludes += 1
        return []
      }
      return [canonical]
    }

    // Split into static base directory (before the first glob component) and wildcard suffix.
    let components = expanded.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard let firstGlobIndex = components.firstIndex(where: {
      $0.contains("*") || $0.contains("?") || $0.contains("[")
    }) else {
      return []
    }

    let basePathRaw: String
    if firstGlobIndex == 0 {
      basePathRaw = "/"
    } else {
      let prefix = components[..<firstGlobIndex].joined(separator: "/")
      basePathRaw = prefix.isEmpty ? "/" : prefix
    }

    guard let canonicalBase = canonicalPath(basePathRaw),
      canonicalBase == state.canonicalSSHDir || canonicalBase.hasPrefix(requiredPrefix)
    else {
      state.skippedUnsafeIncludes += 1
      return []
    }

    let globComponents = Array(components[firstGlobIndex...]).filter { !$0.isEmpty }
    var matched: [String] = []
    collectGlobMatches(
      directory: canonicalBase,
      remainingPatterns: globComponents,
      requiredPrefix: requiredPrefix,
      state: &state,
      results: &matched
    )
    return matched.sorted()
  }

  private static func collectGlobMatches(
    directory: String,
    remainingPatterns: [String],
    requiredPrefix: String,
    state: inout LoadState,
    results: inout [String]
  ) {
    guard let currentPattern = remainingPatterns.first else { return }
    let tail = Array(remainingPatterns.dropFirst())

    guard let entries = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
      return
    }

    for entry in entries.sorted() {
      guard entry != ".", entry != ".." else { continue }
      guard fnmatch(currentPattern, entry, FNM_PERIOD | FNM_NOESCAPE) == 0 else { continue }

      let candidate = directory + "/" + entry
      var entryStat = stat()
      guard lstat(candidate, &entryStat) == 0 else { continue }

      let fileType = entryStat.st_mode & S_IFMT
      if fileType == S_IFLNK {
        state.skippedUnsafeIncludes += 1
        continue
      }

      guard let canonical = canonicalPath(candidate), canonical.hasPrefix(requiredPrefix) else {
        state.skippedUnsafeIncludes += 1
        continue
      }

      if tail.isEmpty {
        if fileType == S_IFREG {
          results.append(canonical)
        } else {
          state.skippedUnsafeIncludes += 1
        }
      } else if fileType == S_IFDIR {
        collectGlobMatches(
          directory: canonical,
          remainingPatterns: tail,
          requiredPrefix: requiredPrefix,
          state: &state,
          results: &results
        )
      }
    }
  }

  // MARK: - File safety & parsing helpers

  private enum FileReadResult {
    case missing
    case unsafe
    case loaded(data: Data, truncated: Bool)
  }

  private static func canonicalPath(_ path: String) -> String? {
    guard let resolved = realpath(path, nil) else { return nil }
    defer { free(resolved) }
    return String(cString: resolved)
  }

  private static func isNotSymlinkOrMissing(path: String) -> Bool {
    var entryStat = stat()
    if lstat(path, &entryStat) != 0 {
      return errno == ENOENT
    }
    return (entryStat.st_mode & S_IFMT) != S_IFLNK
  }

  private static func readRegularFileOwnedByCurrentUser(
    path: String,
    expectedUID: uid_t,
    maxBytes: Int
  ) -> FileReadResult {
    let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else {
      return errno == ENOENT ? .missing : .unsafe
    }
    defer { close(fd) }

    var fileStat = stat()
    guard fstat(fd, &fileStat) == 0,
      (fileStat.st_mode & S_IFMT) == S_IFREG,
      fileStat.st_uid == expectedUID
    else {
      return .unsafe
    }

    let readLimit = maxBytes + 1
    var buffer = Data()
    buffer.reserveCapacity(min(Int(max(fileStat.st_size, 0)), readLimit))
    var chunk = [UInt8](repeating: 0, count: 16 * 1024)

    while buffer.count < readLimit {
      let remaining = readLimit - buffer.count
      let toRead = min(chunk.count, remaining)
      let bytesRead = read(fd, &chunk, toRead)
      if bytesRead > 0 {
        buffer.append(contentsOf: chunk[..<bytesRead])
      } else if bytesRead == 0 {
        break
      } else if errno == EINTR {
        continue
      } else if errno == EAGAIN || errno == EWOULDBLOCK {
        break
      } else {
        return .unsafe
      }
    }

    let truncated = buffer.count > maxBytes
    let payload = truncated ? Data(buffer.prefix(maxBytes)) : buffer
    return .loaded(data: payload, truncated: truncated)
  }

  private static func splitDirective(_ line: String) -> (keyword: String, value: String)? {
    guard let splitIndex = line.firstIndex(where: { $0.isWhitespace || $0 == "=" }) else {
      return nil
    }
    let keyword = line[..<splitIndex].lowercased()
    var rest = line[splitIndex...].trimmingCharacters(in: .whitespaces)
    if rest.hasPrefix("=") {
      rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
    }
    guard !keyword.isEmpty, !rest.isEmpty else { return nil }
    return (keyword, rest)
  }

  private static func splitArguments(_ raw: String) -> [String] {
    var results: [String] = []
    var current = ""
    var inQuotes = false
    for ch in raw {
      if ch == "\"" {
        inQuotes.toggle()
        continue
      }
      if ch.isWhitespace && !inQuotes {
        if !current.isEmpty {
          results.append(current)
          current = ""
        }
        continue
      }
      current.append(ch)
    }
    if !current.isEmpty {
      results.append(current)
    }
    return results
  }

  private static func stripSurroundingQuotes(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespaces)
    if trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") {
      return String(trimmed.dropFirst().dropLast())
    }
    return trimmed
  }

  private static func scrubSensitiveField(_ value: String) -> String? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if ClipboardSecretScanner.shared.firstMatch(in: trimmed) != nil {
      return nil
    }
    return trimmed
  }
}
