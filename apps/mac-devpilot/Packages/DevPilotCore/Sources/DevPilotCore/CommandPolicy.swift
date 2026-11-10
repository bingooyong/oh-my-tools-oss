import Darwin
import Foundation

public struct CommandPolicy: Sendable {
  private let allowedExecutables: [URL: ExecutableIdentity]
  private static let forbiddenExecutables: Set<String> = [
    "sh", "bash", "zsh", "dash", "fish", "csh", "tcsh", "ksh", "sudo", "doas", "env", "osascript",
    "pwsh",
  ]

  /// Only trusted application code grants executable capabilities. Config loading never calls this initializer.
  public init(allowedExecutableURLs: [URL]) throws {
    guard !allowedExecutableURLs.isEmpty, allowedExecutableURLs.count <= 64 else {
      throw ProcessExecutionError.invalidCommand
    }
    var approved: [URL: ExecutableIdentity] = [:]
    for url in allowedExecutableURLs {
      let resolved = try ToolLocator.executable(at: url)
      try Self.rejectInterpreter(url, resolved: resolved)
      approved[resolved] = try ExecutableIdentity.read(at: resolved)
    }
    allowedExecutables = approved
  }

  public func validate(_ command: CommandSpec) throws -> CommandSpec {
    let executable = try ToolLocator.executable(at: command.executableURL)
    try Self.rejectInterpreter(command.executableURL, resolved: executable)
    guard let approved = allowedExecutables[executable],
      try ExecutableIdentity.read(at: executable) == approved
    else {
      throw ProcessExecutionError.executableNotAllowed
    }
    guard PathResolver.isAbsoluteFileURL(command.workingDirectoryURL) else {
      throw ProcessExecutionError.invalidWorkingDirectory
    }
    let directory = command.workingDirectoryURL.resolvingSymlinksInPath().standardizedFileURL
    guard let values = try? directory.resourceValues(forKeys: [.isDirectoryKey]),
      values.isDirectory == true,
      FileManager.default.isReadableFile(atPath: directory.path),
      FileManager.default.isExecutableFile(atPath: directory.path)
    else { throw ProcessExecutionError.invalidWorkingDirectory }
    guard command.timeout > .zero, command.timeout <= .seconds(600),
      (1...16_777_216).contains(command.outputLimit),
      command.arguments.count <= 128,
      command.arguments.allSatisfy({
        $0.utf8.count <= 4_096 && !$0.utf8.contains(0) && !$0.contains("${")
      }),
      command.arguments.reduce(0, { $0 + $1.utf8.count + 1 }) <= 65_536,
      command.environment.set.count <= 64, command.environment.unset.count <= 64,
      Set(command.environment.set.keys).isDisjoint(with: command.environment.unset)
    else { throw ProcessExecutionError.invalidCommand }
    try Self.validateEnvironment(command.environment.set)
    for key in command.environment.unset {
      guard Self.validEnvironmentName(key) else { throw ProcessExecutionError.invalidCommand }
    }
    return CommandSpec(
      executableURL: executable, arguments: command.arguments, workingDirectoryURL: directory,
      environment: command.environment, timeout: command.timeout, outputLimit: command.outputLimit)
  }

  static func validateEnvironment(_ environment: [String: String]) throws {
    guard environment.count <= 128,
      environment.reduce(0, { $0 + $1.key.utf8.count + $1.value.utf8.count + 2 }) <= 65_536
    else { throw ProcessExecutionError.invalidCommand }
    for (name, value) in environment {
      guard validEnvironmentName(name), !value.utf8.contains(0), value.utf8.count <= 8_192,
        !name.hasPrefix("DYLD_"), !name.hasPrefix("LD_"),
        !["BASH_ENV", "ENV", "ZDOTDIR", "SHELLOPTS", "BASHOPTS", "NODE_OPTIONS"].contains(name)
      else { throw ProcessExecutionError.invalidCommand }
      if name == "PATH" {
        let paths = value.split(separator: ":", omittingEmptySubsequences: false)
        guard !paths.isEmpty, paths.allSatisfy({ $0.hasPrefix("/") && !$0.contains("${") }) else {
          throw ProcessExecutionError.invalidCommand
        }
      }
    }
  }

  /// Match a pnpm shebang to the exact controlled PATH used for this launch.
  /// Discovery elsewhere is not proof that `/usr/bin/env node` can resolve here.
  func validateRuntime(for command: CommandSpec, environment: [String: String]) throws {
    let file: FileHandle
    do { file = try FileHandle(forReadingFrom: command.executableURL) } catch {
      throw ProcessExecutionError.invalidExecutable
    }
    defer { try? file.close() }
    guard let bytes = try? file.read(upToCount: 256) else {
      throw ProcessExecutionError.invalidExecutable
    }
    guard bytes.starts(with: [35, 33]) else { return }
    guard let end = bytes.firstIndex(of: 10),
      let header = String(data: bytes.prefix(upTo: end), encoding: .utf8)
    else {
      throw ProcessExecutionError.invalidExecutable
    }
    let parts = header.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\r" })
      .map(String.init)
    let runtime: URL
    if parts == ["/usr/bin/env", "node"] {
      guard let path = environment["PATH"] else { throw ProcessExecutionError.invalidExecutable }
      let directories = path.split(separator: ":").map {
        URL(fileURLWithPath: String($0), isDirectory: true)
      }
      guard let tool = try? ToolLocator(searchDirectories: directories).locate("node") else {
        throw ProcessExecutionError.invalidExecutable
      }
      runtime = tool.executableURL
    } else if parts.count == 1 {
      runtime = try ToolLocator.executable(at: URL(fileURLWithPath: parts[0]))
    } else {
      throw ProcessExecutionError.invalidExecutable
    }
    try Self.rejectInterpreter(runtime, resolved: runtime)
    // A runtime shim could re-enter another interpreter. P0 requires the resolved Node binary.
    guard let handle = try? FileHandle(forReadingFrom: runtime) else {
      throw ProcessExecutionError.invalidExecutable
    }
    defer { try? handle.close() }
    guard let prefix = try? handle.read(upToCount: 2), !prefix.starts(with: [35, 33]) else {
      throw ProcessExecutionError.invalidExecutable
    }
  }

  private static func validEnvironmentName(_ value: String) -> Bool {
    guard (1...128).contains(value.utf8.count), let first = value.utf8.first,
      first == 95 || (65...90).contains(first) || (97...122).contains(first)
    else { return false }
    return value.utf8.allSatisfy {
      $0 == 95 || (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
    }
  }

  private static func rejectInterpreter(_ requested: URL, resolved: URL) throws {
    guard !forbiddenExecutables.contains(requested.lastPathComponent),
      !forbiddenExecutables.contains(resolved.lastPathComponent)
    else {
      throw ProcessExecutionError.invalidExecutable
    }
    // A script can invoke a shell even when no explicit shell appears in argv.
    guard let file = try? FileHandle(forReadingFrom: resolved) else {
      throw ProcessExecutionError.invalidExecutable
    }
    defer { try? file.close() }
    guard let header = try? file.read(upToCount: 256) else {
      throw ProcessExecutionError.invalidExecutable
    }
    if header.starts(with: [35, 33]) {
      guard let end = header.firstIndex(of: 10),
        let text = String(data: header.prefix(upTo: end), encoding: .utf8)
      else {
        throw ProcessExecutionError.invalidExecutable
      }
      let interpreter = text.dropFirst(2).split(whereSeparator: {
        $0 == " " || $0 == "\t" || $0 == "\r"
      }).map(String.init)
      // Permit only the supported Node shebang forms; this does not attest the runtime publisher.
      guard
        interpreter == ["/usr/bin/env", "node"]
          || (interpreter.count == 1 && interpreter[0].hasPrefix("/")
            && URL(fileURLWithPath: interpreter[0]).lastPathComponent == "node")
      else { throw ProcessExecutionError.invalidExecutable }
    }
  }
}

/// Detect replacement or modification since approval. Foundation still launches by path,
/// so the final validation and exec are not an atomic filesystem operation.
private struct ExecutableIdentity: Equatable, Sendable {
  let device: Int32
  let inode: UInt64
  let size: Int64
  let modifiedSeconds: Int
  let modifiedNanoseconds: Int
  let changedSeconds: Int
  let changedNanoseconds: Int

  static func read(at url: URL) throws -> Self {
    var metadata = stat()
    guard lstat(url.path, &metadata) == 0, (metadata.st_mode & S_IFMT) == S_IFREG else {
      throw ProcessExecutionError.invalidExecutable
    }
    return Self(
      device: metadata.st_dev, inode: metadata.st_ino, size: metadata.st_size,
      modifiedSeconds: metadata.st_mtimespec.tv_sec,
      modifiedNanoseconds: metadata.st_mtimespec.tv_nsec,
      changedSeconds: metadata.st_ctimespec.tv_sec,
      changedNanoseconds: metadata.st_ctimespec.tv_nsec)
  }
}
