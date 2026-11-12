import Darwin
import Foundation

/// A scoped descriptor. Calls on one connection are sequential; detached operations
/// keep this object alive until their bounded polling ends, including cancellation.
final class ManagedSocket: @unchecked Sendable {
  let descriptor: Int32
  let deadline: ContinuousClock.Instant
  static let maximumFrameBytes = 1_048_576

  init(descriptor: Int32, deadline: ContinuousClock.Instant) throws {
    self.descriptor = descriptor
    self.deadline = deadline
    var enabled: Int32 = 1
    guard fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0,
      fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
      setsockopt(
        descriptor, SOL_SOCKET, SO_NOSIGPIPE, &enabled,
        socklen_t(MemoryLayout<Int32>.size)) == 0
    else {
      _ = Darwin.close(descriptor)
      throw ManagedServiceError.transportFailed
    }
  }
  deinit { _ = Darwin.close(descriptor) }

  static func address(_ path: String) throws -> sockaddr_un {
    var address = sockaddr_un()
    guard path.hasPrefix("/"), !path.utf8.contains(0),
      path.utf8.count < MemoryLayout.size(ofValue: address.sun_path)
    else { throw ManagedServiceError.invalidRequest }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { bytes in
      bytes.copyBytes(from: Array(path.utf8) + [0])
    }
    return address
  }

  static func connect(path: String) throws -> ManagedSocket {
    var address = try address(path)
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw ManagedServiceError.transportFailed }
    let connection = try ManagedSocket(descriptor: fd, deadline: .now.advanced(by: .seconds(20)))
    let result = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if result != 0 {
      guard errno == EINPROGRESS || errno == EAGAIN else {
        throw ManagedServiceError.transportFailed
      }
      try connection.wait(Int16(POLLOUT))
      var code: Int32 = 0
      var length = socklen_t(MemoryLayout<Int32>.size)
      guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &code, &length) == 0, code == 0 else {
        throw ManagedServiceError.transportFailed
      }
    }
    return connection
  }

  func peer() throws -> ManagedProcessStamp {
    var uid: uid_t = 0
    var gid: gid_t = 0
    var pid: pid_t = 0
    var size = socklen_t(MemoryLayout<pid_t>.size)
    guard getpeereid(descriptor, &uid, &gid) == 0, uid == getuid(),
      getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0,
      size == MemoryLayout<pid_t>.size, pid > 1
    else { throw ManagedServiceError.unauthorizedPeer }
    return try ManagedProcessStamp.read(pid)
  }

  func send<Value: Encodable>(_ value: Value) throws {
    let data = try JSONEncoder().encode(value)
    guard !data.isEmpty, data.count <= Self.maximumFrameBytes else {
      throw ManagedServiceError.invalidRequest
    }
    var length = UInt32(data.count).bigEndian
    var frame = withUnsafeBytes(of: &length) { Data($0) }
    frame.append(data)
    try frame.withUnsafeBytes { bytes in
      var offset = 0
      while offset < bytes.count {
        try wait(Int16(POLLOUT))
        let count = Darwin.write(
          descriptor, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
        if count < 0 && [EINTR, EAGAIN, EWOULDBLOCK].contains(errno) { continue }
        guard count > 0 else { throw ManagedServiceError.transportFailed }
        offset += count
      }
    }
  }

  /// The final commit fits in one nonblocking write. No suspension or polling
  /// separates the controller's current-configuration check from this submission.
  func sendImmediate<Value: Encodable>(_ value: Value) throws {
    try Task.checkCancellation()
    guard ContinuousClock.now < deadline else { throw ManagedServiceError.expired }
    let data = try JSONEncoder().encode(value)
    guard !data.isEmpty, data.count <= 4_096 else { throw ManagedServiceError.invalidRequest }
    var length = UInt32(data.count).bigEndian
    var frame = withUnsafeBytes(of: &length) { Data($0) }
    frame.append(data)
    let written = frame.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
    guard written == frame.count else { throw ManagedServiceError.transportFailed }
  }

  func receive<Value: Decodable>(_ type: Value.Type) throws -> Value {
    let header = try read(4)
    let count = header.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    guard count > 0, count <= Self.maximumFrameBytes else {
      throw ManagedServiceError.invalidRequest
    }
    return try JSONDecoder().decode(type, from: read(Int(count)))
  }

  private func read(_ count: Int) throws -> Data {
    var data = Data(count: count)
    try data.withUnsafeMutableBytes { bytes in
      var offset = 0
      while offset < count {
        try wait(Int16(POLLIN))
        let received = Darwin.read(
          descriptor, bytes.baseAddress!.advanced(by: offset), count - offset)
        if received < 0 && [EINTR, EAGAIN, EWOULDBLOCK].contains(errno) { continue }
        guard received > 0 else { throw ManagedServiceError.transportFailed }
        offset += received
      }
    }
    return data
  }

  func wait(_ events: Int16) throws {
    while true {
      try Task.checkCancellation()
      guard ContinuousClock.now < deadline else { throw ManagedServiceError.expired }
      var item = pollfd(fd: descriptor, events: events, revents: 0)
      let result = Darwin.poll(&item, 1, 100)
      if result < 0 && errno == EINTR { continue }
      guard result >= 0 else { throw ManagedServiceError.transportFailed }
      if result > 0 {
        if item.revents & events != 0 { return }
        throw ManagedServiceError.transportFailed
      }
    }
  }
}

final class ManagedSocketListener: @unchecked Sendable {
  let path: String
  private let directory: URL
  private let inode: UInt64
  private let socket: ManagedSocket

  init(requestID: UUID) throws {
    directory = URL(
      fileURLWithPath: "/private/tmp/dp-\(getuid())-\(requestID.uuidString.lowercased())")
    path = directory.appendingPathComponent("s").path
    guard mkdir(directory.path, 0o700) == 0 else { throw ManagedServiceError.unsafeStorage }
    var info = stat()
    guard lstat(directory.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
      info.st_uid == getuid(), info.st_mode & 0o777 == 0o700
    else { throw ManagedServiceError.unsafeStorage }
    inode = info.st_ino
    do {
      let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
      guard fd >= 0 else { throw ManagedServiceError.transportFailed }
      socket = try ManagedSocket(descriptor: fd, deadline: .now.advanced(by: .seconds(20)))
      var address = try ManagedSocket.address(path)
      let result = withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
          Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
        }
      }
      guard result == 0, chmod(path, 0o600) == 0, Darwin.listen(fd, 1) == 0 else {
        throw ManagedServiceError.transportFailed
      }
    } catch {
      _ = unlink(path)
      _ = rmdir(directory.path)
      throw error
    }
  }

  deinit {
    var info = stat()
    if lstat(directory.path, &info) == 0, info.st_ino == inode, info.st_uid == getuid(),
      info.st_mode & S_IFMT == S_IFDIR, info.st_mode & 0o777 == 0o700
    {
      _ = unlink(path)
      _ = rmdir(directory.path)
    }
  }

  func accept() throws -> ManagedSocket {
    while true {
      try socket.wait(Int16(POLLIN))
      let fd = Darwin.accept(socket.descriptor, nil, nil)
      if fd < 0 && [EINTR, EAGAIN, EWOULDBLOCK].contains(errno) { continue }
      guard fd >= 0 else { throw ManagedServiceError.transportFailed }
      return try ManagedSocket(descriptor: fd, deadline: socket.deadline)
    }
  }
}

/// Socket polling never occupies the MainActor or a controller executor. Cancellation
/// propagates to the detached poller and is checked at most every 100 ms.
func managedIO<Value: Sendable>(_ operation: @escaping @Sendable () throws -> Value) async throws
  -> Value
{
  let task = Task.detached(operation: operation)
  return try await withTaskCancellationHandler {
    try await task.value
  } onCancel: {
    task.cancel()
  }
}

/// Fixed Runner entry point. The OS-authenticated host, not command line data,
/// supplies the complete approved launch plan and one-use authorization.
public enum ManagedRunner {
  public static func run(requestID: UUID, socketPath: String) throws -> Never {
    let ownExecutable = try NativeProcessReader.executableURL(getpid())
    guard ownExecutable.lastPathComponent == "DevPilotRunner",
      ownExecutable.deletingLastPathComponent().lastPathComponent == "Helpers",
      ownExecutable.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
        == "Contents"
    else { throw ManagedServiceError.unauthorizedPeer }
    let hostURL = ownExecutable.deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("MacOS/MacDevPilot").resolvingSymlinksInPath()
    let connection = try ManagedSocket.connect(path: socketPath)
    let host = try connection.peer()
    guard host.executable == hostURL else { throw ManagedServiceError.unauthorizedPeer }
    let envelope = try connection.receive(ManagedLaunchEnvelope.self)
    let snapshot = try ConfigSnapshot(configuration: envelope.configuration)
    let auth = envelope.authorization
    guard envelope.requestID == requestID, auth.operationID == requestID,
      auth.serviceID == envelope.serviceID, auth.configDigest == snapshot.digest,
      auth.issuedAt <= Date(), auth.expiresAt > Date(),
      let service = snapshot.configuration.services.first(where: { $0.id == envelope.serviceID }),
      service.enabled,
      try ManagedProcessStamp.read(host.pid) == host
    else { throw ManagedServiceError.invalidRequest }
    try envelope.plan.validate()
    // Recompute from the same controlled base supplied by the host. The complete
    // plan is authenticated, but malformed/inconsistent plans still fail closed.
    guard case .tmuxProcess = service.config,
      try ManagedLaunchPlan.make(
        service: service, environment: envelope.baseEnvironment,
        toolPaths: snapshot.configuration.toolPaths)
        == envelope.plan
    else { throw ManagedServiceError.invalidRequest }
    try connection.send(ManagedHandshake(requestID: requestID, phase: "ready"))
    let commit = try connection.receive(ManagedHandshake.self)
    guard commit.requestID == requestID, commit.phase == "execute", auth.expiresAt > Date(),
      try ManagedProcessStamp.read(host.pid) == host
    else { throw ManagedServiceError.expired }
    try envelope.plan.validate()
    try execute(envelope.plan)
  }

  private static func execute(_ plan: ManagedLaunchPlan) throws -> Never {
    guard chdir(plan.directory.path) == 0 else { throw ManagedServiceError.invalidConfiguration }
    // Business output remains in the explicitly configured user log, never IPC,
    // diagnostics, previews or audit. The service owner controls log rotation.
    let fd = open(
      plan.logFile.path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
    guard fd >= 0 else { throw ManagedServiceError.unsafeStorage }
    defer { _ = Darwin.close(fd) }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
      info.st_uid == getuid(), info.st_nlink == 1, info.st_mode & 0o777 == 0o600,
      dup2(fd, STDOUT_FILENO) >= 0, dup2(fd, STDERR_FILENO) >= 0
    else { throw ManagedServiceError.unsafeStorage }
    let argv = ([plan.runtime.url.path] + plan.arguments).map { strdup($0) } + [nil]
    let env =
      plan.environment.sorted(by: { $0.key < $1.key }).map { strdup("\($0.key)=\($0.value)") } + [
        nil
      ]
    defer {
      for value in argv { free(value) }
      for value in env { free(value) }
    }
    try plan.validate()
    argv.withUnsafeBufferPointer { arguments in
      env.withUnsafeBufferPointer { environment in
        _ = execve(plan.runtime.url.path, arguments.baseAddress!, environment.baseAddress!)
      }
    }
    throw ManagedServiceError.executableChanged
  }
}
