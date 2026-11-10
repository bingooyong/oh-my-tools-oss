import Foundation

public struct PathResolver: Sendable {
  private let homeDirectory: URL

  public init(homeDirectory: URL) throws {
    guard Self.isAbsoluteFileURL(homeDirectory) else { throw ProcessExecutionError.invalidCommand }
    self.homeDirectory = homeDirectory.standardizedFileURL
  }

  public func resolvePath(_ value: String, workingDirectory: URL? = nil) throws -> URL {
    guard !value.utf8.contains(0), value.utf8.count <= 4_096 else {
      throw ProcessExecutionError.invalidCommand
    }
    let expanded: String
    if value.hasPrefix("${HOME}/") {
      expanded = homeDirectory.appendingPathComponent(String(value.dropFirst(8))).path
    } else if value.hasPrefix("${workingDirectory}/"), let workingDirectory,
      Self.isAbsoluteFileURL(workingDirectory)
    {
      expanded = workingDirectory.appendingPathComponent(String(value.dropFirst(20))).path
    } else {
      expanded = value
    }
    guard expanded.hasPrefix("/"), !expanded.contains("${"), expanded.utf8.count <= 4_096 else {
      throw ProcessExecutionError.invalidCommand
    }
    return URL(fileURLWithPath: expanded).standardizedFileURL
  }

  public func resolveArguments(_ values: [String], workingDirectory: URL) throws -> [String] {
    try values.map { value in
      guard !value.utf8.contains(0), value.utf8.count <= 4_096 else {
        throw ProcessExecutionError.invalidCommand
      }
      if value.contains("${") {
        return try resolvePath(value, workingDirectory: workingDirectory).path
      }
      return value
    }
  }

  static func isAbsoluteFileURL(_ url: URL) -> Bool {
    // Foundation may preserve an encoded NUL in `path` instead of decoding it.
    // Reject the encoded byte too; a literal percent-sign filename is `%2500`.
    url.isFileURL && (url.host == nil || url.host == "" || url.host == "localhost")
      && url.path.hasPrefix("/") && !url.path.utf8.contains(0) && url.query == nil
      && url.fragment == nil && !url.absoluteString.contains("%00")
  }
}

public enum ControlledEnvironment {
  /// Callers provide these values explicitly; no global process environment is read.
  public static func make(
    homeDirectory: URL, temporaryDirectory: URL, userName: String, searchDirectories: [URL]
  ) throws -> [String: String] {
    guard PathResolver.isAbsoluteFileURL(homeDirectory),
      PathResolver.isAbsoluteFileURL(temporaryDirectory),
      !userName.isEmpty, !userName.utf8.contains(0), userName.utf8.count <= 256,
      !searchDirectories.isEmpty, searchDirectories.count <= 32,
      searchDirectories.allSatisfy({ PathResolver.isAbsoluteFileURL($0) && !$0.path.contains(":") })
    else { throw ProcessExecutionError.invalidCommand }
    return [
      "HOME": homeDirectory.standardizedFileURL.path,
      "TMPDIR": temporaryDirectory.standardizedFileURL.path,
      "USER": userName, "LOGNAME": userName, "LANG": "en_US.UTF-8",
      "PATH": searchDirectories.map { $0.standardizedFileURL.path }.joined(separator: ":"),
    ]
  }
}
