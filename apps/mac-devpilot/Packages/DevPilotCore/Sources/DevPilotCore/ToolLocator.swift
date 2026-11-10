import Foundation

public enum ToolLocatorError: Error, Equatable, Sendable {
  case invalidName, invalidOverride, invalidSearchPath, notFound, missingNodeRuntime,
    unsupportedInterpreter
}

public struct LocatedTool: Equatable, Sendable {
  public enum Source: Equatable, Sendable { case override, controlledSearch }
  public let requestedURL: URL
  public let executableURL: URL
  public let source: Source
}

public struct ToolLocator: Sendable {
  private let searchDirectories: [URL]

  public init(
    searchDirectories: [URL] = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"].map {
      URL(fileURLWithPath: $0, isDirectory: true)
    }
  ) throws {
    guard searchDirectories.count <= 32,
      searchDirectories.allSatisfy({ PathResolver.isAbsoluteFileURL($0) && !$0.path.contains(":") })
    else { throw ToolLocatorError.invalidSearchPath }
    self.searchDirectories = searchDirectories.map(\.standardizedFileURL)
  }

  public func locate(_ name: String, override: URL? = nil) throws -> LocatedTool {
    guard !name.isEmpty, name.utf8.count <= 128, name != ".", name != "..",
      name.utf8.allSatisfy({
        $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0) || (65...90).contains($0)
          || (97...122).contains($0)
      })
    else { throw ToolLocatorError.invalidName }
    if let override {
      guard let resolved = try? Self.executable(at: override) else {
        throw ToolLocatorError.invalidOverride
      }
      return LocatedTool(
        requestedURL: override.standardizedFileURL, executableURL: resolved, source: .override)
    }
    for directory in searchDirectories {
      let candidate = directory.appendingPathComponent(name)
      if let resolved = try? Self.executable(at: candidate) {
        return LocatedTool(
          requestedURL: candidate, executableURL: resolved, source: .controlledSearch)
      }
    }
    throw ToolLocatorError.notFound
  }

  /// Inspects only a bounded header; discovery never executes the candidate or a shell.
  public func locateNodeRuntime(for tool: LocatedTool) throws -> LocatedTool? {
    guard let handle = try? FileHandle(forReadingFrom: tool.executableURL) else {
      throw ToolLocatorError.unsupportedInterpreter
    }
    defer { try? handle.close() }
    guard let bytes = try? handle.read(upToCount: 256) else {
      throw ToolLocatorError.unsupportedInterpreter
    }
    guard bytes.starts(with: [35, 33]) else { return nil }
    guard let lineEnd = bytes.firstIndex(of: 10),
      let header = String(data: bytes.prefix(upTo: lineEnd), encoding: .utf8)
    else { throw ToolLocatorError.unsupportedInterpreter }
    let parts = header.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
      .map(String.init)
    if parts == ["/usr/bin/env", "node"] {
      let directories =
        [
          tool.requestedURL.deletingLastPathComponent(),
          tool.executableURL.deletingLastPathComponent(),
        ] + searchDirectories
      guard
        let runtime = try? ToolLocator(searchDirectories: Array(directories.prefix(32))).locate(
          "node")
      else {
        throw ToolLocatorError.missingNodeRuntime
      }
      return runtime
    }
    if parts.count == 1, let path = parts.first, path.hasPrefix("/"),
      URL(fileURLWithPath: path).lastPathComponent == "node"
    {
      guard let runtime = try? locate("node", override: URL(fileURLWithPath: path)) else {
        throw ToolLocatorError.missingNodeRuntime
      }
      return runtime
    }
    throw ToolLocatorError.unsupportedInterpreter
  }

  static func executable(at url: URL) throws -> URL {
    guard PathResolver.isAbsoluteFileURL(url) else { throw ProcessExecutionError.invalidExecutable }
    let resolved = url.resolvingSymlinksInPath().standardizedFileURL
    guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey]),
      values.isRegularFile == true,
      FileManager.default.isExecutableFile(atPath: resolved.path)
    else { throw ProcessExecutionError.invalidExecutable }
    return resolved
  }
}
