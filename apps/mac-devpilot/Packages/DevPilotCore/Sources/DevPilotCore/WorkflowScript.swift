import Darwin
import Dispatch
import Foundation
import os

public struct WorkflowScript: Codable, Hashable, Sendable {
  public enum Language: String, Codable, Hashable, CaseIterable, Sendable {
    case python3, homebrewPython3, bash, zsh

    fileprivate var executable: String {
      switch self {
      case .python3: "/usr/bin/python3"
      case .homebrewPython3:
        #if arch(arm64)
          "/opt/homebrew/bin/python3"
        #else
          "/usr/local/bin/python3"
        #endif
      case .bash: "/bin/bash"
      case .zsh: "/bin/zsh"
      }
    }

    fileprivate func arguments(for source: String) -> [String] {
      switch self {
      case .python3, .homebrewPython3: ["-I", "-X", "utf8", "-c", source]
      case .bash: ["--noprofile", "--norc", "-c", source, "workflow-script"]
      case .zsh: ["-f", "-c", source, "workflow-script"]
      }
    }
  }

  public enum Input: String, Codable, Hashable, CaseIterable, Sendable {
    case argv, stdin
  }

  public var language: Language
  public var input: Input
  public var source: String

  public init(language: Language = .python3, input: Input = .argv, source: String = "") {
    self.language = language
    self.input = input
    self.source = source
  }

  public func run(input: String) async throws -> String {
    try await run(input: input, timeout: .seconds(15))
  }

  // The shorter deadline used by process tests goes through the same launch and cleanup path.
  func run(input text: String, timeout: Duration) async throws -> String {
    try Task.checkCancellation()
    guard source.utf8.count <= WorkflowLimits.maxScriptBytes, !source.utf8.contains(0) else {
      throw Failure.invalidSource
    }
    guard text.utf8.count <= WorkflowLimits.maxNodeOutputBytes,
      input == .stdin || !text.utf8.contains(0)
    else { throw Failure.invalidInput }
    let cancellation = OSAllocatedUnfairLock(initialState: false)
    do {
      let output = try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
          DispatchQueue.global(qos: .userInitiated).async {
            do {
              let execution = try Execution(
                script: self, text: text,
                isCancelled: { cancellation.withLock { $0 } })
              execution.collect(timeout: timeout) { continuation.resume(with: $0) }
            } catch {
              continuation.resume(throwing: error)
            }
          }
        }
      } onCancel: {
        cancellation.withLock { $0 = true }
      }
      try Task.checkCancellation()
      return output
    } catch {
      try Task.checkCancellation()
      throw error
    }
  }

  enum Failure: LocalizedError, Equatable, Sendable {
    case invalidSource
    case invalidInput
    case launch(path: String, code: Int32)
    case io
    case outputLimit
    case incompleteOutput
    case invalidUTF8
    case timedOut(cleanupPending: Bool)
    case exited(code: Int32, stderr: String)
    case signaled(signal: Int32, stderr: String)

    var errorDescription: String? {
      switch self {
      case .invalidSource: "脚本源码超过大小限制或包含 NUL 字符。"
      case .invalidInput: "脚本输入超过大小限制，或参数中包含 NUL 字符。"
      case .launch(let path, let code):
        "无法启动脚本解释器 \(path)（系统错误 \(code)）。"
      case .io: "无法读取脚本输出或传入脚本输入。"
      case .outputLimit: "脚本输出超过大小限制。"
      case .incompleteOutput: "脚本退出后，输出管道未及时关闭。"
      case .invalidUTF8: "脚本输出包含无效的 UTF-8 字节。"
      case .timedOut(let cleanupPending):
        cleanupPending ? "脚本执行超时，解释器仍在等待退出。" : "脚本执行超时。"
      case .exited(let code, let stderr):
        "脚本退出（退出码 \(code)）。" + (stderr.isEmpty ? "" : "\n" + stderr)
      case .signaled(let signal, let stderr):
        "脚本被信号 \(signal) 终止。" + (stderr.isEmpty ? "" : "\n" + stderr)
      }
    }
  }
}

extension WorkflowScript {
  // All descriptor I/O and waitpid calls for this child belong to one dispatch worker.
  fileprivate struct Execution {
    private enum StopReason {
      case cancelled, timedOut, io

      func error(cleanupPending: Bool = false) -> Error {
        switch self {
        case .cancelled: CancellationError()
        case .timedOut: Failure.timedOut(cleanupPending: cleanupPending)
        case .io: Failure.io
        }
      }
    }

    private static let environment = [
      "PATH=/usr/bin:/bin:/usr/sbin:/sbin",
      "HOME=/var/empty",
      "ZDOTDIR=/var/empty",
      "TMPDIR=/tmp",
      "LANG=en_US.UTF-8",
      "LC_ALL=en_US.UTF-8",
    ]
    private static let pollMillis: Int32 = 25
    private static let drainGrace: Duration = .milliseconds(500)
    private static let termGrace: Duration = .milliseconds(500)

    private let stdin = Pipe()
    private let stdout = Pipe()
    private let stderr = Pipe()
    private let inputBytes: Data
    private let pid: pid_t
    private let identity: ProcessIdentityStamp?
    private let isCancelled: @Sendable () -> Bool

    init(script: WorkflowScript, text: String, isCancelled: @escaping @Sendable () -> Bool) throws {
      self.isCancelled = isCancelled
      inputBytes = script.input == .stdin ? Data(text.utf8) : Data()
      let executable = script.language.executable
      let arguments =
        [executable] + script.language.arguments(for: script.source)
        + (script.input == .argv ? [text] : [])
      let childInput = stdin.fileHandleForReading
      let childOutput = stdout.fileHandleForWriting
      let childError = stderr.fileHandleForWriting

      for handle in [
        stdin.fileHandleForWriting, stdout.fileHandleForReading, stderr.fileHandleForReading,
      ] {
        let fd = handle.fileDescriptor
        guard fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else { throw Failure.io }
      }
      // A script may exit or close stdin while input is in flight.
      guard fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else {
        throw Failure.io
      }

      pid = try Self.spawn(
        executable: executable, arguments: arguments,
        descriptors: [
          childInput.fileDescriptor, childOutput.fileDescriptor, childError.fileDescriptor,
        ],
        isCancelled: isCancelled)
      identity = ProcessIdentityStamp.read(for: pid)
      for handle in [childInput, childOutput, childError] { try? handle.close() }
    }

    private static func spawn(
      executable: String, arguments: [String], descriptors: [Int32],
      isCancelled: () -> Bool
    ) throws -> pid_t {
      func check(_ code: Int32) throws {
        if code != 0 { throw Failure.launch(path: executable, code: code) }
      }

      var actions: posix_spawn_file_actions_t?
      try check(posix_spawn_file_actions_init(&actions))
      defer { posix_spawn_file_actions_destroy(&actions) }
      for (standardFD, pipeFD) in descriptors.enumerated() {
        try check(posix_spawn_file_actions_adddup2(&actions, pipeFD, Int32(standardFD)))
      }
      #if compiler(>=6.2)
        if #available(macOS 26, *) {
          try check(posix_spawn_file_actions_addchdir(&actions, "/"))
        } else {
          try check(posix_spawn_file_actions_addchdir_np(&actions, "/"))
        }
      #else
        try check(posix_spawn_file_actions_addchdir_np(&actions, "/"))
      #endif
      var attributes: posix_spawnattr_t?
      try check(posix_spawnattr_init(&attributes))
      defer { posix_spawnattr_destroy(&attributes) }
      var signals = sigset_t()
      sigemptyset(&signals)
      try check(posix_spawnattr_setsigmask(&attributes, &signals))
      sigaddset(&signals, SIGTERM)
      sigaddset(&signals, SIGPIPE)
      try check(posix_spawnattr_setsigdefault(&attributes, &signals))
      let flags = POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF
      try check(posix_spawnattr_setflags(&attributes, Int16(flags)))

      var child: pid_t = 0
      try withCStringArray(arguments) { argv in
        try withCStringArray(environment) { envp in
          if isCancelled() { throw CancellationError() }
          try check(posix_spawn(&child, executable, &actions, &attributes, argv, envp))
        }
      }
      return child
    }

    private static func withCStringArray<T>(
      _ strings: [String], _ use: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) throws -> T
    ) throws -> T {
      var pointers = strings.map { strdup($0) }
      defer {
        for pointer in pointers { free(pointer) }
      }
      guard pointers.allSatisfy({ $0 != nil }) else { throw Failure.io }
      pointers.append(nil)
      return try pointers.withUnsafeMutableBufferPointer { try use($0.baseAddress!) }
    }

    func collect(timeout: Duration, finish: @escaping (Result<String, Error>) -> Void) {
      let input = stdin.fileHandleForWriting
      let output = stdout.fileHandleForReading
      let error = stderr.fileHandleForReading
      var pollItems = [
        pollfd(fd: input.fileDescriptor, events: Int16(POLLOUT), revents: 0),
        pollfd(fd: output.fileDescriptor, events: Int16(POLLIN), revents: 0),
        pollfd(fd: error.fileDescriptor, events: Int16(POLLIN), revents: 0),
      ]
      func close(_ index: Int, _ handle: FileHandle) {
        guard pollItems[index].fd >= 0 else { return }
        try? handle.close()
        pollItems[index].fd = -1
      }
      if inputBytes.isEmpty { close(0, input) }

      let deadline = ContinuousClock.now.advanced(by: timeout)
      var completion: ((Result<String, Error>) -> Void)? = finish
      var stopping: (reason: StopReason, until: ContinuousClock.Instant)?
      var exit: (status: Int32, drainUntil: ContinuousClock.Instant)?
      var offset = 0
      var capture = Capture()
      var buffer = [UInt8](repeating: 0, count: 16_384)
      var failure: Failure?

      while true {
        let now = ContinuousClock.now
        if exit == nil {
          var status: Int32 = 0
          let waited = waitpid(pid, &status, WNOHANG)
          if waited == pid || (waited == -1 && errno != EINTR) {
            if waited != pid { failure = .io }
            exit = (status, now.advanced(by: Self.drainGrace))
            close(0, input)
          }
        }

        let cancelled = isCancelled()
        let timedOut = now >= deadline
        if exit == nil, stopping == nil, cancelled || timedOut || failure != nil {
          let reason: StopReason = cancelled ? .cancelled : timedOut ? .timedOut : .io
          stopping = (reason, now.advanced(by: Self.termGrace))
          close(0, input)
          // Only this worker reaps its child. The PID belongs to it until waitpid succeeds.
          if pid > 0, let identity, ProcessIdentityStamp.read(for: pid) == identity {
            _ = Darwin.kill(pid, SIGTERM)
          }
        }

        if let exit {
          let drained = pollItems[1].fd < 0 && pollItems[2].fd < 0
          if drained || now >= exit.drainUntil || cancelled || timedOut {
            close(1, output)
            close(2, error)
            let result = Result {
              if cancelled { throw CancellationError() }
              if let stopping { throw stopping.reason.error() }
              if timedOut { throw Failure.timedOut(cleanupPending: false) }
              if let failure { throw failure }
              if !drained { throw Failure.incompleteOutput }
              return try capture.result(status: exit.status)
            }
            completion?(result)
            return
          }
        } else if let stopping, now >= stopping.until, let complete = completion {
          // A TERM-resistant child stays supervised and drained until its natural exit.
          capture = Capture()
          completion = nil
          let reason = cancelled ? StopReason.cancelled : stopping.reason
          complete(.failure(reason.error(cleanupPending: true)))
        }

        let interval = completion == nil ? 250 : Self.pollMillis
        let ready = poll(&pollItems, nfds_t(pollItems.count), interval)
        if ready < 0 {
          if errno != EINTR { failure = .io }
          continue
        }
        if pollItems[0].revents != 0 {
          let count = inputBytes.withUnsafeBytes { bytes in
            Darwin.write(input.fileDescriptor, bytes.baseAddress! + offset, bytes.count - offset)
          }
          if count > 0 {
            offset += count
            if offset == inputBytes.count { close(0, input) }
          } else if count == -1, errno != EAGAIN && errno != EINTR {
            if errno != EPIPE { failure = .io }
            close(0, input)
          }
        }
        for (index, handle) in [(1, output), (2, error)] where pollItems[index].revents != 0 {
          let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
          if count > 0 {
            if completion != nil { capture.append(buffer.prefix(count), isError: index == 2) }
          } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
            if count != 0 { failure = .io }
            close(index, handle)
          }
        }
      }
    }
  }

  fileprivate struct Capture {
    private static let stderrPreviewLimit = 4_096
    private var stdout = Data()
    private var stderr = Data()
    private var stderrPreview = Data()
    private var truncated = false
    private var stderrPreviewTruncated = false

    mutating func append(_ bytes: ArraySlice<UInt8>, isError: Bool) {
      let remaining = WorkflowLimits.maxNodeOutputBytes - stdout.count - stderr.count
      let retained = bytes.prefix(remaining)
      truncated = truncated || retained.count < bytes.count
      if isError {
        stderr.append(contentsOf: retained)
        let preview = bytes.prefix(Self.stderrPreviewLimit - stderrPreview.count)
        stderrPreview.append(contentsOf: preview)
        stderrPreviewTruncated = stderrPreviewTruncated || preview.count < bytes.count
      } else {
        stdout.append(contentsOf: retained)
      }
    }

    func result(status: Int32) throws -> String {
      // waitpid encodes a signal in the low seven bits and an exit code in the next byte.
      let signal = status & 0x7f
      if signal != 0 { throw Failure.signaled(signal: signal, stderr: preview()) }
      let code = (status >> 8) & 0xff
      if code != 0 { throw Failure.exited(code: code, stderr: preview()) }
      if truncated { throw Failure.outputLimit }
      guard Self.decode(stderr) != nil, let output = Self.decode(stdout)
      else { throw Failure.invalidUTF8 }
      return output
    }

    private func preview() -> String {
      // A bounded byte prefix may end in the middle of a UTF-8 scalar.
      let maxTrim = stderrPreviewTruncated ? min(3, stderrPreview.count) : 0
      for trim in 0...maxTrim {
        if let text = Self.decode(stderrPreview.dropLast(trim)) {
          return text + (stderrPreviewTruncated ? "…" : "")
        }
      }
      return "stderr 包含无效的 UTF-8 字节。"
    }

    private static func decode(_ bytes: Data) -> String? {
      // Round-trip validation supports macOS 14 and preserves a leading U+FEFF.
      let text = String(decoding: bytes, as: UTF8.self)
      return text.utf8.elementsEqual(bytes) ? text : nil
    }
  }
}
