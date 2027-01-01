import Darwin
import Foundation

public enum ClipboardMCPServerError: Error, Equatable, Sendable {
  case invalidSocketPath
  case unsafeStorage
  case transportFailed
  case unauthorizedPeer
  case alreadyRunning
}

public final class ClipboardMCPServer: @unchecked Sendable {
  public static let maxConcurrentClients = 8
  public static let maxLineBytes = 1_048_576
  public static let defaultSocketName = "mcp.sock"

  private static let acceptBacklog: Int32 = 8
  private static let readChunkBytes = 65_536
  private static let writeDeadlineDuration: Duration = .seconds(10)
  private static let pollTimeoutMS: Int32 = 250

  public let socketPath: String
  private let directoryURL: URL
  private let engine: ClipboardMCPEngine

  private let stateLock = NSLock()
  private var directoryInode: UInt64?
  private var directoryDevice: dev_t?
  private var socketInode: UInt64?
  private var socketDevice: dev_t?
  private var wakeupWriteFD: Int32 = -1
  private var activeClients: [UUID: ActiveClient] = [:]
  private var running = false

  private final class ResponseBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Data?

    func set(_ data: Data?) {
      lock.lock()
      value = data
      lock.unlock()
    }

    func get() -> Data? {
      lock.lock()
      defer { lock.unlock() }
      return value
    }
  }

  private final class ActiveClient: @unchecked Sendable {
    private let lock = NSLock()
    private let socketFD: Int32
    private var wakeWriteFD: Int32
    private var inFlightTask: Task<Void, Never>?
    private var cancelled = false

    init(socketFD: Int32, wakeWriteFD: Int32) {
      self.socketFD = socketFD
      self.wakeWriteFD = wakeWriteFD
    }

    var isCancelled: Bool {
      lock.lock()
      defer { lock.unlock() }
      return cancelled
    }

    func setInFlightTask(_ task: Task<Void, Never>?) {
      var shouldCancelNow = false
      lock.lock()
      inFlightTask = task
      shouldCancelNow = cancelled
      lock.unlock()
      if shouldCancelNow {
        task?.cancel()
      }
    }

    /// Signals the dedicated client thread via the wakeup pipe and `shutdown(SHUT_RDWR)`
    /// without closing `socketFD` prematurely (avoiding POSIX fd-reuse races).
    func cancelAndShutdown() {
      lock.lock()
      cancelled = true
      let task = inFlightTask
      let wakeFD = wakeWriteFD
      wakeWriteFD = -1
      lock.unlock()

      task?.cancel()
      if wakeFD >= 0 {
        var byte: UInt8 = 1
        _ = Darwin.write(wakeFD, &byte, 1)
        _ = Darwin.close(wakeFD)
      }
      _ = Darwin.shutdown(socketFD, SHUT_RDWR)
    }

    /// Closes the wakeup write end if `cancelAndShutdown()` has not already done so.
    func closeWakeWriteIfOpen() {
      lock.lock()
      let wakeFD = wakeWriteFD
      wakeWriteFD = -1
      lock.unlock()
      if wakeFD >= 0 {
        _ = Darwin.close(wakeFD)
      }
    }
  }

  public static func defaultDirectoryURL() -> URL {
    URL(fileURLWithPath: "/private/tmp/dp-mcp-\(getuid())", isDirectory: true)
  }

  public init(
    directoryURL: URL = ClipboardMCPServer.defaultDirectoryURL(),
    socketName: String = ClipboardMCPServer.defaultSocketName,
    engine: ClipboardMCPEngine
  ) throws {
    guard directoryURL.isFileURL,
      !socketName.isEmpty,
      socketName != ".",
      socketName != "..",
      !socketName.contains("/"),
      !socketName.utf8.contains(0)
    else {
      throw ClipboardMCPServerError.invalidSocketPath
    }
    let dirPath = directoryURL.path
    guard dirPath.hasPrefix("/"), !dirPath.utf8.contains(0) else {
      throw ClipboardMCPServerError.invalidSocketPath
    }
    let path = directoryURL.appendingPathComponent(socketName, isDirectory: false).path
    _ = try Self.makeSockaddr(path)

    self.directoryURL = directoryURL
    self.socketPath = path
    self.engine = engine
  }

  deinit {
    stop()
  }

  public func start() throws {
    stateLock.lock()
    if running {
      stateLock.unlock()
      throw ClipboardMCPServerError.alreadyRunning
    }
    stateLock.unlock()

    let dirInfo = try Self.preparePrivateDirectory(at: directoryURL.path)
    try Self.removeStaleSocketIfPresent(at: socketPath)

    let listenFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    guard listenFD >= 0 else {
      throw ClipboardMCPServerError.transportFailed
    }
    var ownsListenFD = true
    var boundSocketInfo: stat?
    defer {
      if ownsListenFD {
        _ = Darwin.close(listenFD)
      }
      if let info = boundSocketInfo {
        Self.unlinkSocketIfOwned(
          directoryPath: directoryURL.path,
          directoryInode: dirInfo.st_ino,
          directoryDevice: dirInfo.st_dev,
          socketPath: socketPath,
          socketInode: info.st_ino,
          socketDevice: info.st_dev)
      }
    }

    try Self.configureSocket(listenFD)
    var address = try Self.makeSockaddr(socketPath)
    let bindResult = withUnsafePointer(to: &address) { pointer in
      pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        Darwin.bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard bindResult == 0, chmod(socketPath, 0o600) == 0 else {
      throw ClipboardMCPServerError.transportFailed
    }

    var sockInfo = stat()
    guard lstat(socketPath, &sockInfo) == 0,
      (sockInfo.st_mode & S_IFMT) == S_IFSOCK,
      sockInfo.st_uid == getuid(),
      (sockInfo.st_mode & 0o777) == 0o600
    else {
      _ = Darwin.unlink(socketPath)
      throw ClipboardMCPServerError.unsafeStorage
    }
    boundSocketInfo = sockInfo

    guard Darwin.listen(listenFD, Self.acceptBacklog) == 0 else {
      throw ClipboardMCPServerError.transportFailed
    }

    var wakePipe: [Int32] = [-1, -1]
    guard Darwin.pipe(&wakePipe) == 0 else {
      throw ClipboardMCPServerError.transportFailed
    }
    do {
      try Self.configurePipe(wakePipe[0])
      try Self.configurePipe(wakePipe[1])
    } catch {
      _ = Darwin.close(wakePipe[0])
      _ = Darwin.close(wakePipe[1])
      throw error
    }

    let wakeReadFD = wakePipe[0]
    let wakeWriteFD = wakePipe[1]

    stateLock.lock()
    if running {
      stateLock.unlock()
      _ = Darwin.close(wakeReadFD)
      _ = Darwin.close(wakeWriteFD)
      throw ClipboardMCPServerError.alreadyRunning
    }
    running = true
    directoryInode = dirInfo.st_ino
    directoryDevice = dirInfo.st_dev
    socketInode = sockInfo.st_ino
    socketDevice = sockInfo.st_dev
    wakeupWriteFD = wakeWriteFD
    ownsListenFD = false
    boundSocketInfo = nil
    stateLock.unlock()

    // Blocking POSIX poll/accept runs on a dedicated OS thread so it never
    // occupies Swift's cooperative executor pool.
    let acceptThread = Thread { [weak self] in
      defer {
        _ = Darwin.close(listenFD)
        _ = Darwin.close(wakeReadFD)
      }
      Self.runAcceptLoop(listenFD: listenFD, wakeReadFD: wakeReadFD, server: self)
    }
    acceptThread.name = "devpilot.mcp.accept"
    acceptThread.qualityOfService = .userInitiated
    acceptThread.start()
  }

  public func stop() {
    stateLock.lock()
    let wasRunning = running
    running = false
    let clients = Array(activeClients.values)
    activeClients.removeAll()
    let wakeFD = wakeupWriteFD
    wakeupWriteFD = -1
    let dirInode = directoryInode
    let dirDevice = directoryDevice
    let sockInode = socketInode
    let sockDevice = socketDevice
    directoryInode = nil
    directoryDevice = nil
    socketInode = nil
    socketDevice = nil
    stateLock.unlock()

    guard wasRunning || !clients.isEmpty || wakeFD >= 0 || sockInode != nil else {
      return
    }

    if wakeFD >= 0 {
      var byte: UInt8 = 1
      _ = Darwin.write(wakeFD, &byte, 1)
      _ = Darwin.close(wakeFD)
    }
    for client in clients {
      client.cancelAndShutdown()
    }

    if let dirInode, let dirDevice, let sockInode, let sockDevice {
      Self.unlinkSocketIfOwned(
        directoryPath: directoryURL.path,
        directoryInode: dirInode,
        directoryDevice: dirDevice,
        socketPath: socketPath,
        socketInode: sockInode,
        socketDevice: sockDevice)
    }
  }

  // MARK: - Accept & Client Handling (dedicated OS threads)

  private static func runAcceptLoop(
    listenFD: Int32,
    wakeReadFD: Int32,
    server: ClipboardMCPServer?
  ) {
    while true {
      var items = [
        pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0),
        pollfd(fd: wakeReadFD, events: Int16(POLLIN), revents: 0),
      ]
      let result = Darwin.poll(&items, nfds_t(items.count), pollTimeoutMS)
      if result < 0 {
        if errno == EINTR { continue }
        break
      }
      if result == 0 {
        if server == nil { break }
        continue
      }
      if (items[1].revents & Int16(POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0 {
        break
      }
      guard (items[0].revents & Int16(POLLIN)) != 0 else {
        if (items[0].revents & Int16(POLLERR | POLLNVAL)) != 0 {
          break
        }
        continue
      }

      while true {
        let clientFD = Darwin.accept(listenFD, nil, nil)
        if clientFD < 0 {
          if errno == EINTR { continue }
          if errno == EAGAIN || errno == EWOULDBLOCK { break }
          return
        }
        guard let server else {
          _ = Darwin.close(clientFD)
          return
        }
        server.handleAcceptedConnection(clientFD)
      }
    }
  }

  private func handleAcceptedConnection(_ clientFD: Int32) {
    guard Self.authenticatePeer(clientFD) else {
      _ = Darwin.close(clientFD)
      return
    }
    do {
      try Self.configureSocket(clientFD)
    } catch {
      return
    }

    var wakePipe: [Int32] = [-1, -1]
    guard Darwin.pipe(&wakePipe) == 0 else {
      _ = Darwin.close(clientFD)
      return
    }
    do {
      try Self.configurePipe(wakePipe[0])
      try Self.configurePipe(wakePipe[1])
    } catch {
      _ = Darwin.close(wakePipe[0])
      _ = Darwin.close(wakePipe[1])
      _ = Darwin.close(clientFD)
      return
    }

    let wakeReadFD = wakePipe[0]
    let wakeWriteFD = wakePipe[1]
    let clientID = UUID()
    let client = ActiveClient(socketFD: clientFD, wakeWriteFD: wakeWriteFD)

    stateLock.lock()
    guard running, activeClients.count < Self.maxConcurrentClients else {
      stateLock.unlock()
      client.closeWakeWriteIfOpen()
      _ = Darwin.close(wakeReadFD)
      _ = Darwin.close(clientFD)
      return
    }
    activeClients[clientID] = client
    let engine = self.engine
    stateLock.unlock()

    let clientThread = Thread { [weak self] in
      defer {
        self?.removeClient(clientID)
        client.closeWakeWriteIfOpen()
        _ = Darwin.close(wakeReadFD)
        _ = Darwin.close(clientFD)
      }
      Self.serveClient(
        fd: clientFD,
        wakeReadFD: wakeReadFD,
        client: client,
        engine: engine)
    }
    clientThread.name = "devpilot.mcp.client"
    clientThread.qualityOfService = .userInitiated
    clientThread.start()
  }

  private func removeClient(_ clientID: UUID) {
    stateLock.lock()
    activeClients.removeValue(forKey: clientID)
    stateLock.unlock()
  }

  private static func serveClient(
    fd: Int32,
    wakeReadFD: Int32,
    client: ActiveClient,
    engine: ClipboardMCPEngine
  ) {
    var buffer = Data()
    buffer.reserveCapacity(4096)
    var chunk = [UInt8](repeating: 0, count: readChunkBytes)

    while !client.isCancelled {
      var items = [
        pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
        pollfd(fd: wakeReadFD, events: Int16(POLLIN), revents: 0),
      ]
      let pollResult = Darwin.poll(&items, nfds_t(items.count), pollTimeoutMS)
      if pollResult < 0 {
        if errno == EINTR { continue }
        break
      }
      if pollResult == 0 {
        continue
      }
      if (items[1].revents & Int16(POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0 {
        break
      }

      if (items[0].revents & Int16(POLLIN)) != 0 {
        let received = chunk.withUnsafeMutableBytes { pointer -> Int in
          guard let base = pointer.baseAddress else { return -1 }
          return Darwin.read(fd, base, readChunkBytes)
        }
        if received < 0 {
          if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
            continue
          }
          break
        }
        if received == 0 {
          break
        }

        // Reject oversized lines before accumulating unbounded memory.
        if let newlineOffset = chunk.prefix(received).firstIndex(of: 0x0A) {
          if buffer.count + newlineOffset > maxLineBytes {
            break
          }
        } else if buffer.count + received > maxLineBytes {
          break
        }

        buffer.append(contentsOf: chunk.prefix(received))

        var connectionFailed = false
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
          let lineLength = buffer.distance(from: buffer.startIndex, to: newlineIndex)
          if lineLength > maxLineBytes {
            connectionFailed = true
            break
          }
          var lineData = Data(buffer[buffer.startIndex..<newlineIndex])
          let afterNewline = buffer.index(after: newlineIndex)
          buffer.removeSubrange(buffer.startIndex..<afterNewline)
          if lineData.last == 0x0D {
            lineData.removeLast()
          }
          if client.isCancelled {
            connectionFailed = true
            break
          }
          if let response = invokeEngine(lineData, client: client, engine: engine) {
            if client.isCancelled {
              connectionFailed = true
              break
            }
            var framed = response
            framed.append(0x0A)
            if !writeAll(
              fd: fd,
              wakeReadFD: wakeReadFD,
              client: client,
              data: framed,
              deadline: .now.advanced(by: writeDeadlineDuration))
            {
              connectionFailed = true
              break
            }
          }
        }
        if connectionFailed || buffer.count > maxLineBytes {
          break
        }
        continue
      }

      if (items[0].revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
        break
      }
    }
  }

  private static func invokeEngine(
    _ lineData: Data,
    client: ActiveClient,
    engine: ClipboardMCPEngine
  ) -> Data? {
    let semaphore = DispatchSemaphore(value: 0)
    let box = ResponseBox()
    let task = Task {
      defer { semaphore.signal() }
      let response = await engine.handleRequest(lineData)
      box.set(response)
    }
    client.setInFlightTask(task)
    semaphore.wait()
    client.setInFlightTask(nil)
    return box.get()
  }

  private static func writeAll(
    fd: Int32,
    wakeReadFD: Int32,
    client: ActiveClient,
    data: Data,
    deadline: ContinuousClock.Instant
  ) -> Bool {
    data.withUnsafeBytes { rawBuffer in
      guard let base = rawBuffer.baseAddress else { return true }
      var offset = 0
      while offset < rawBuffer.count {
        if client.isCancelled || ContinuousClock.now >= deadline {
          return false
        }
        var items = [
          pollfd(fd: fd, events: Int16(POLLOUT), revents: 0),
          pollfd(fd: wakeReadFD, events: Int16(POLLIN), revents: 0),
        ]
        let waitResult = Darwin.poll(&items, nfds_t(items.count), pollTimeoutMS)
        if waitResult < 0 {
          if errno == EINTR { continue }
          return false
        }
        if waitResult == 0 {
          continue
        }
        if (items[1].revents & Int16(POLLIN | POLLHUP | POLLERR | POLLNVAL)) != 0 {
          return false
        }
        if (items[0].revents & Int16(POLLOUT)) == 0 {
          return false
        }
        let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
        if written < 0 {
          if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK {
            continue
          }
          return false
        }
        guard written > 0 else { return false }
        offset += written
      }
      return true
    }
  }

  // MARK: - Socket & Directory Security

  private static func makeSockaddr(_ path: String) throws -> sockaddr_un {
    var address = sockaddr_un()
    let utf8 = Array(path.utf8)
    guard path.hasPrefix("/"),
      !utf8.contains(0),
      utf8.count < MemoryLayout.size(ofValue: address.sun_path)
    else {
      throw ClipboardMCPServerError.invalidSocketPath
    }
    address.sun_family = sa_family_t(AF_UNIX)
    address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    withUnsafeMutableBytes(of: &address.sun_path) { bytes in
      bytes.copyBytes(from: utf8 + [0])
    }
    return address
  }

  private static func preparePrivateDirectory(at path: String) throws -> stat {
    if mkdir(path, 0o700) != 0 && errno != EEXIST {
      throw ClipboardMCPServerError.unsafeStorage
    }
    var info = stat()
    guard lstat(path, &info) == 0,
      (info.st_mode & S_IFMT) == S_IFDIR,
      info.st_uid == getuid(),
      (info.st_mode & 0o777) == 0o700
    else {
      throw ClipboardMCPServerError.unsafeStorage
    }
    return info
  }

  private static func removeStaleSocketIfPresent(at path: String) throws {
    var info = stat()
    if lstat(path, &info) != 0 {
      guard errno == ENOENT else {
        throw ClipboardMCPServerError.unsafeStorage
      }
      return
    }
    guard (info.st_mode & S_IFMT) == S_IFSOCK, info.st_uid == getuid() else {
      throw ClipboardMCPServerError.unsafeStorage
    }
    guard Darwin.unlink(path) == 0 else {
      throw ClipboardMCPServerError.unsafeStorage
    }
  }

  private static func unlinkSocketIfOwned(
    directoryPath: String,
    directoryInode: UInt64,
    directoryDevice: dev_t,
    socketPath: String,
    socketInode: UInt64,
    socketDevice: dev_t
  ) {
    var dirInfo = stat()
    guard lstat(directoryPath, &dirInfo) == 0,
      dirInfo.st_ino == directoryInode,
      dirInfo.st_dev == directoryDevice,
      dirInfo.st_uid == getuid(),
      (dirInfo.st_mode & S_IFMT) == S_IFDIR,
      (dirInfo.st_mode & 0o777) == 0o700
    else {
      return
    }
    var sockInfo = stat()
    guard lstat(socketPath, &sockInfo) == 0,
      sockInfo.st_ino == socketInode,
      sockInfo.st_dev == socketDevice,
      sockInfo.st_uid == getuid(),
      (sockInfo.st_mode & S_IFMT) == S_IFSOCK
    else {
      return
    }
    _ = Darwin.unlink(socketPath)
  }

  private static func configureSocket(_ fd: Int32) throws {
    var enabled: Int32 = 1
    guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
      fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
      setsockopt(
        fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled,
        socklen_t(MemoryLayout<Int32>.size)) == 0
    else {
      _ = Darwin.close(fd)
      throw ClipboardMCPServerError.transportFailed
    }
  }

  private static func configurePipe(_ fd: Int32) throws {
    guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
      fcntl(fd, F_SETFD, FD_CLOEXEC) == 0
    else {
      throw ClipboardMCPServerError.transportFailed
    }
  }

  private static func authenticatePeer(_ fd: Int32) -> Bool {
    var uid: uid_t = 0
    var gid: gid_t = 0
    var pid: pid_t = 0
    var size = socklen_t(MemoryLayout<pid_t>.size)
    return getpeereid(fd, &uid, &gid) == 0
      && uid == getuid()
      && getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0
      && size == MemoryLayout<pid_t>.size
      && pid > 1
  }
}
