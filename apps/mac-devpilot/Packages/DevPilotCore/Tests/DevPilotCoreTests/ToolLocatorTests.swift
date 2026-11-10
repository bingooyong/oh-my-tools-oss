import Foundation
import Testing

@testable import DevPilotCore

private struct ToolWorkspace {
  let root: URL
  init() throws {
    root = FileManager.default.temporaryDirectory.appendingPathComponent("devpilot-tools-\(UUID())")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  }
  func tool(_ name: String, contents: String = "fixture", executable: Bool = true) throws -> URL {
    let url = root.appendingPathComponent(name)
    try Data(contents.utf8).write(to: url)
    try FileManager.default.setAttributes(
      [.posixPermissions: executable ? 0o700 : 0o600], ofItemAtPath: url.path)
    return url
  }
  func remove() { try? FileManager.default.removeItem(at: root) }
}

@Suite("ToolLocator and command policy")
struct ToolLocatorTests {
  @Test func controlledDiscoveryAndInvalidOverrideFailClosed() throws {
    let workspace = try ToolWorkspace()
    defer { workspace.remove() }
    let discovered = try workspace.tool("pnpm")
    let override = try workspace.tool("custom pnpm")
    let locator = try ToolLocator(searchDirectories: [workspace.root])
    #expect(try locator.locate("pnpm").executableURL == discovered.resolvingSymlinksInPath())
    #expect(try locator.locate("pnpm", override: override).source == .override)
    #expect(throws: ToolLocatorError.invalidOverride) {
      try locator.locate("pnpm", override: workspace.root.appendingPathComponent("missing"))
    }
    #expect(throws: ToolLocatorError.notFound) { try locator.locate("colima") }
    #expect(throws: ToolLocatorError.invalidName) { try locator.locate("../pnpm") }
    #expect(throws: ToolLocatorError.invalidOverride) {
      try locator.locate("pnpm", override: workspace.root)
    }
    let notExecutable = try workspace.tool("text", executable: false)
    #expect(throws: ToolLocatorError.invalidOverride) {
      try locator.locate("pnpm", override: notExecutable)
    }
  }

  @Test func resolvesSymlinksAndNodeWithoutInvokingShell() throws {
    let workspace = try ToolWorkspace()
    defer { workspace.remove() }
    let executable = try workspace.tool(
      "pnpm-real", contents: "#!/usr/bin/env node\nthrow new Error('must not execute');\n")
    let alias = workspace.root.appendingPathComponent("pnpm")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: executable)
    let node = try workspace.tool("node")
    let locator = try ToolLocator(searchDirectories: [workspace.root])
    let found = try locator.locate("pnpm")
    #expect(found.executableURL == executable.resolvingSymlinksInPath())
    #expect(
      try locator.locateNodeRuntime(for: found)?.executableURL == node.resolvingSymlinksInPath())
    let shellShim = try workspace.tool("shim", contents: "#!/bin/sh\nexit 0\n")
    #expect(throws: ToolLocatorError.unsupportedInterpreter) {
      try locator.locateNodeRuntime(for: locator.locate("pnpm", override: shellShim))
    }
    try FileManager.default.removeItem(at: node)
    #expect(throws: ToolLocatorError.missingNodeRuntime) {
      try locator.locateNodeRuntime(for: found)
    }
  }

  @Test func expandsOnlyApprovedWholePathPrefixes() throws {
    let home = URL(fileURLWithPath: "/tmp/用户 home", isDirectory: true)
    let cwd = URL(fileURLWithPath: "/tmp/work space", isDirectory: true)
    let resolver = try PathResolver(homeDirectory: home)
    #expect(try resolver.resolvePath("${HOME}/project").path == "/tmp/用户 home/project")
    #expect(
      try resolver.resolvePath("${workingDirectory}/tmp/a'b;é", workingDirectory: cwd).path
        == "/tmp/work space/tmp/a'b;é")
    let literals = ["--", "$(touch sentinel)", "a; b", "'quoted'", "🧪"]
    #expect(try resolver.resolveArguments(literals, workingDirectory: cwd) == literals)
    #expect(
      try resolver.resolveArguments(["${workingDirectory}/patch.yml"], workingDirectory: cwd) == [
        "/tmp/work space/patch.yml"
      ])
    for invalid in [
      "${UNKNOWN}/x", "${HOME}/${UNKNOWN}", "relative", "${workingDirectory}/x", "/tmp/a\0b",
    ] {
      #expect(throws: ProcessExecutionError.self) { try resolver.resolvePath(invalid) }
    }
    #expect(throws: ProcessExecutionError.invalidCommand) {
      try resolver.resolveArguments(["--patch=${workingDirectory}/x"], workingDirectory: cwd)
    }
  }

  @Test func validatesWhitelistAndNeverRewritesLiteralArguments() throws {
    let workspace = try ToolWorkspace()
    defer { workspace.remove() }
    let tool = try workspace.tool("safe helper")
    let other = try workspace.tool("not-approved")
    let policy = try CommandPolicy(allowedExecutableURLs: [tool])
    let arguments = ["space here", "'quote'", "$(touch /tmp/nope)", "x;y", "文字"]
    let validated = try policy.validate(
      CommandSpec(executableURL: tool, arguments: arguments, workingDirectoryURL: workspace.root))
    #expect(validated.arguments == arguments)
    #expect(throws: ProcessExecutionError.executableNotAllowed) {
      try policy.validate(
        CommandSpec(executableURL: other, arguments: [], workingDirectoryURL: workspace.root))
    }
    for command in [
      CommandSpec(
        executableURL: tool, arguments: ["bad\0arg"], workingDirectoryURL: workspace.root),
      CommandSpec(
        executableURL: tool, arguments: [], workingDirectoryURL: workspace.root, timeout: .zero),
      CommandSpec(
        executableURL: tool, arguments: [], workingDirectoryURL: workspace.root,
        timeout: .seconds(601)),
      CommandSpec(
        executableURL: tool, arguments: [], workingDirectoryURL: workspace.root, outputLimit: 0),
      CommandSpec(
        executableURL: tool, arguments: [], workingDirectoryURL: workspace.root,
        environment: .init(set: ["API_KEY": "a\0b"])),
      CommandSpec(
        executableURL: tool, arguments: [], workingDirectoryURL: workspace.root,
        environment: .init(set: ["DYLD_INSERT_LIBRARIES": "/tmp/a"])),
    ] {
      #expect(throws: ProcessExecutionError.invalidCommand) { try policy.validate(command) }
    }
    #expect(throws: ProcessExecutionError.invalidExecutable) {
      try CommandPolicy(allowedExecutableURLs: [URL(fileURLWithPath: "/bin/sh")])
    }
    let alias = workspace.root.appendingPathComponent("innocent")
    try FileManager.default.createSymbolicLink(
      at: alias, withDestinationURL: URL(fileURLWithPath: "/bin/sh"))
    #expect(throws: ProcessExecutionError.invalidExecutable) {
      try CommandPolicy(allowedExecutableURLs: [alias])
    }
    try FileManager.default.removeItem(at: tool)
    #expect(throws: ProcessExecutionError.invalidExecutable) {
      try policy.validate(
        CommandSpec(executableURL: tool, arguments: [], workingDirectoryURL: workspace.root))
    }
  }

  @Test func fileURLValidationRejectsEncodedNULWithoutRejectingLiteralPercentNames() throws {
    for path in ["file:///tmp/a%00b", "file:///tmp/%00", "file:///tmp/a%00%00b"] {
      let url = try #require(URL(string: path))
      #expect(!PathResolver.isAbsoluteFileURL(url))
      #expect(throws: ProcessExecutionError.invalidCommand) {
        try PathResolver(homeDirectory: url)
      }
    }
    let literal = URL(fileURLWithPath: "/tmp/literal%00name")
    #expect(PathResolver.isAbsoluteFileURL(literal))
    #expect(
      try PathResolver(homeDirectory: literal).resolvePath("${HOME}/child").path
        == "/tmp/literal%00name/child")
  }

  @Test func explicitEnvironmentDoesNotInheritSecrets() throws {
    let environment = try ControlledEnvironment.make(
      homeDirectory: URL(fileURLWithPath: "/tmp/home"),
      temporaryDirectory: URL(fileURLWithPath: "/tmp/private"),
      userName: "fixture",
      searchDirectories: [URL(fileURLWithPath: "/usr/bin"), URL(fileURLWithPath: "/bin")])
    #expect(environment["PATH"] == "/usr/bin:/bin")
    #expect(Set(environment.keys) == ["HOME", "TMPDIR", "USER", "LOGNAME", "PATH", "LANG"])
  }

  @Test func executableReplacementAndModificationInvalidateApproval() throws {
    let workspace = try ToolWorkspace()
    defer { workspace.remove() }
    let tool = try workspace.tool("approved")
    let command = CommandSpec(
      executableURL: tool, arguments: [], workingDirectoryURL: workspace.root)
    let originalPolicy = try CommandPolicy(allowedExecutableURLs: [tool])
    let replacement = try workspace.tool("replacement")
    try FileManager.default.removeItem(at: tool)
    try FileManager.default.moveItem(at: replacement, to: tool)
    #expect(throws: ProcessExecutionError.executableNotAllowed) {
      try originalPolicy.validate(command)
    }
    let renewedPolicy = try CommandPolicy(allowedExecutableURLs: [tool])
    _ = try renewedPolicy.validate(command)
    let handle = try FileHandle(forWritingTo: tool)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("modified".utf8))
    try handle.close()
    #expect(throws: ProcessExecutionError.executableNotAllowed) {
      try renewedPolicy.validate(command)
    }
  }

  @Test func pnpmRuntimeMatchesLaunchEnvironment() throws {
    let workspace = try ToolWorkspace()
    defer { workspace.remove() }
    let pnpm = try workspace.tool("pnpm", contents: "#!/usr/bin/env node\n")
    let policy = try CommandPolicy(allowedExecutableURLs: [pnpm])
    let command = try policy.validate(
      CommandSpec(executableURL: pnpm, arguments: [], workingDirectoryURL: workspace.root))
    #expect(throws: ProcessExecutionError.invalidExecutable) {
      try policy.validateRuntime(for: command, environment: [:])
    }
    let node = try workspace.tool("node", contents: "#!/bin/sh\n")
    #expect(throws: ProcessExecutionError.invalidExecutable) {
      try policy.validateRuntime(for: command, environment: ["PATH": workspace.root.path])
    }
    try Data("synthetic binary header".utf8).write(to: node)
    try policy.validateRuntime(for: command, environment: ["PATH": workspace.root.path])
  }
}
