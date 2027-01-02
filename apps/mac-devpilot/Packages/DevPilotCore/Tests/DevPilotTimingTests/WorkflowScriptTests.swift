import Darwin
import Foundation
import Testing

@testable import DevPilotCore

@Suite(.serialized)
struct WorkflowScriptTests {
  @Test(arguments: [WorkflowScript.Language.bash, .zsh])
  func shellPassesExactlyOneLiteralArgument(language: WorkflowScript.Language) async throws {
    let script = WorkflowScript(
      language: language, source: #"printf '%s\n%s' "$#" "$1""#)
    let input = "-n ' \" 中文\n$(printf injected); * \r\n"
    #expect(try await script.run(input: input) == "1\n" + input)
    #expect(try await script.run(input: "") == "1\n")
  }

  @Test func pythonUsesFixedEnvironmentAndKeepsArgumentSeparate() async throws {
    let script = WorkflowScript(
      source: """
        import os, sys
        assert len(sys.argv) == 2
        assert os.getcwd() == "/"
        assert os.environ["HOME"] == "/var/empty"
        assert os.environ["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin"
        assert "BASH_ENV" not in os.environ and "PYTHONPATH" not in os.environ
        assert sys.stdin.buffer.read() == b""
        sys.stdout.write(sys.argv[1])
        """)
    let input = "--help\nü🧪\n"
    #expect(try await script.run(input: input) == input)
  }

  @Test func homebrewPythonRunsFromItsFixedLocationOrReportsMissingExecutable() async throws {
    let path = WorkflowScript.Language.homebrewPython3.executableForTest
    let script = WorkflowScript(
      language: .homebrewPython3, source: "import sys; sys.stdout.write(sys.executable)")
    if FileManager.default.isExecutableFile(atPath: path) {
      let actual = try await script.run(input: "")
      #expect(
        URL(fileURLWithPath: actual).resolvingSymlinksInPath()
          == URL(fileURLWithPath: path).resolvingSymlinksInPath())
    } else {
      await #expect(throws: WorkflowScript.Failure.launch(path: path, code: ENOENT)) {
        try await script.run(input: "")
      }
    }
  }

  @Test func drainsBothStreamsWhileWritingStdinLargerThanPipeCapacity() async throws {
    let text = String(repeating: "数据\n\0", count: 16_384)
    let script = WorkflowScript(
      input: .stdin,
      source: """
        import os, sys
        assert len(sys.argv) == 1
        os.write(2, b"e" * 73728)
        os.write(1, b"x" * 32768)
        sys.stdout.buffer.write(sys.stdin.buffer.read())
        """)
    #expect(try await script.run(input: text) == String(repeating: "x", count: 32_768) + text)
  }

  @Test func earlyStdinCloseDoesNotKillTheCaller() async throws {
    let script = WorkflowScript(
      language: .bash, input: .stdin, source: "exec 0<&-\nprintf done")
    let text = String(repeating: "x", count: WorkflowLimits.maxNodeOutputBytes)
    #expect(try await script.run(input: text) == "done")
  }

  @Test func rejectsNULInArgvAndSource() async {
    await #expect(throws: WorkflowScript.Failure.invalidInput) {
      try await WorkflowScript(source: "print('unexpected')").run(input: "a\0b")
    }
    await #expect(throws: WorkflowScript.Failure.invalidSource) {
      try await WorkflowScript(source: "print('unexpected')\0").run(input: "")
    }
  }

  @Test func enforcesCombinedOutputLimitAndAcceptsItsExactBoundary() async throws {
    let half = WorkflowLimits.maxNodeOutputBytes / 2
    let source = """
      import sys
      sys.stdout.buffer.write(b"x" * \(half))
      sys.stderr.buffer.write(b"y" * (\(half) + int(sys.argv[1])))
      """
    let script = WorkflowScript(source: source)
    #expect(try await script.run(input: "0") == String(repeating: "x", count: half))
    await #expect(throws: WorkflowScript.Failure.outputLimit) {
      try await script.run(input: "1")
    }
  }

  @Test func decodesSuccessfulOutputAsStrictUTF8WithoutDroppingLeadingBOM() async throws {
    let exact = WorkflowScript(source: #"import os; os.write(1, b"\xef\xbb\xbftext\r\n")"#)
    #expect(try await exact.run(input: "").unicodeScalars.first?.value == 0xfeff)
    for fd in [STDOUT_FILENO, STDERR_FILENO] {
      let invalid = WorkflowScript(source: #"import os; os.write(\#(fd), b"\xff")"#)
      await #expect(throws: WorkflowScript.Failure.invalidUTF8) {
        try await invalid.run(input: "")
      }
    }
  }

  @Test func reportsExitStatusAndBoundedValidUTF8Stderr() async throws {
    let script = WorkflowScript(
      source: """
        import sys
        sys.stdout.write("stdout belongs to the result")
        sys.stderr.write("!" + "界" * 5000 + "tail")
        sys.exit(37)
        """)
    do {
      _ = try await script.run(input: "")
      Issue.record("Expected a script failure")
    } catch let error as WorkflowScript.Failure {
      guard case .exited(let code, let stderr) = error else {
        Issue.record("Unexpected error \(error)")
        return
      }
      #expect(code == 37)
      #expect(stderr == "!" + String(repeating: "界", count: 1365) + "…")
      #expect(error.localizedDescription.contains("37"))
      #expect(!error.localizedDescription.contains("stdout"))
    }
  }

  @Test func deadlineStopsAndReapsTheInterpreter() async throws {
    let fixture = try ProcessFixture()
    defer { fixture.cleanUp() }
    let started = ContinuousClock.now
    await #expect(throws: WorkflowScript.Failure.timedOut(cleanupPending: false)) {
      try await fixture.script.run(input: fixture.marker.path, timeout: .seconds(1))
    }
    let pid = try fixture.childPID()
    #expect(!fixture.isAlive(pid))
    #expect(started.duration(to: .now) < .seconds(3))
  }

  @Test func cancellationOfRunningScriptReapsItWithoutWrappingTheError() async throws {
    let fixture = try ProcessFixture()
    defer { fixture.cleanUp() }
    let run = Task { try await fixture.script.run(input: fixture.marker.path) }
    defer { run.cancel() }
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while !FileManager.default.fileExists(atPath: fixture.marker.path),
      ContinuousClock.now < deadline
    {
      try await Task.sleep(for: .milliseconds(10))
    }
    // Cancel only after observing the process publish its complete PID.
    let pid = try fixture.childPID()
    run.cancel()
    await #expect(throws: CancellationError.self) { try await run.value }
    #expect(!fixture.isAlive(pid))
  }

  @Test func cancelledTaskNeverExecutesSource() async throws {
    let fixture = try ProcessFixture()
    defer { fixture.cleanUp() }
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await fixture.script.run(input: fixture.marker.path)
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(!FileManager.default.fileExists(atPath: fixture.marker.path))
  }

  @Test func timeoutReturnsDuringBoundedGraceWhenInterpreterIgnoresTERM() async throws {
    let fixture = try ProcessFixture(
      setup: "import signal; signal.signal(signal.SIGTERM, signal.SIG_IGN)", sleepSeconds: 2)
    defer { fixture.cleanUp() }
    let started = ContinuousClock.now
    await #expect(throws: WorkflowScript.Failure.timedOut(cleanupPending: true)) {
      try await fixture.script.run(input: fixture.marker.path, timeout: .milliseconds(500))
    }
    let pid = try fixture.childPID()
    #expect(fixture.isAlive(pid))
    #expect(started.duration(to: .now) < .seconds(2))
    let deadline = ContinuousClock.now.advanced(by: .seconds(4))
    while fixture.isAlive(pid), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(25))
    }
    #expect(!fixture.isAlive(pid))
  }

  @Test func inheritedPipesDoNotBlockTheCallerAfterInterpreterExits() async throws {
    let script = WorkflowScript(
      source: """
        import subprocess, sys
        subprocess.Popen([sys.executable, "-I", "-c", "import time; time.sleep(2)"])
        """)
    let started = ContinuousClock.now
    await #expect(throws: WorkflowScript.Failure.incompleteOutput) {
      try await script.run(input: "")
    }
    #expect(started.duration(to: .now) < .seconds(2))
  }

  private struct ProcessFixture {
    let directory: URL
    var marker: URL { directory.appendingPathComponent("script.pid") }
    let script: WorkflowScript

    init(setup: String = "", sleepSeconds: Int = 8) throws {
      directory = FileManager.default.temporaryDirectory.appendingPathComponent(
        "WorkflowScriptTests-\(UUID().uuidString)", isDirectory: true)
      try FileManager.default.createDirectory(
        at: directory, withIntermediateDirectories: false,
        attributes: [.posixPermissions: 0o700])
      script = WorkflowScript(
        source: """
          import os, sys, time
          \(setup)
          path = sys.argv[1]
          with open(path + ".tmp", "w") as marker:
              marker.write(str(os.getpid()))
          os.replace(path + ".tmp", path)
          time.sleep(\(sleepSeconds))
          """)
    }

    func childPID() throws -> pid_t {
      try #require(pid_t(String(contentsOf: marker, encoding: .utf8)))
    }

    func isAlive(_ pid: pid_t) -> Bool {
      Darwin.kill(pid, 0) == 0
    }

    func cleanUp() { try? FileManager.default.removeItem(at: directory) }
  }
}

extension WorkflowScript.Language {
  fileprivate var executableForTest: String {
    #if arch(arm64)
      "/opt/homebrew/bin/python3"
    #else
      "/usr/local/bin/python3"
    #endif
  }
}
