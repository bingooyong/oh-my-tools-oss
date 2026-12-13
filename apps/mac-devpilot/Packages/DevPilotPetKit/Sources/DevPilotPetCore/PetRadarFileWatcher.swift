import Darwin
import Dispatch
import Foundation

/// Event-driven read-only directory watcher for `radar.v1.json`.
/// Uses `DispatchSourceFileSystemObject` (`O_EVTONLY`) with ZERO polling timers and ZERO subprocesses.
public final class PetRadarFileWatcher: @unchecked Sendable {
  public static let fileName = "radar.v1.json"

  public static func defaultDirectory() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Application Support/MacDevPilot/AgentStatus", isDirectory: true)
  }

  private let directory: URL
  private let onChange: @Sendable (PetRadarSnapshot?) -> Void
  private let queue = DispatchQueue(label: "com.macdevpilot.pet.radar-watcher", qos: .utility)
  private let lock = NSLock()
  private var source: DispatchSourceFileSystemObject?
  private var fileDescriptor: Int32 = -1
  private var pendingRead: DispatchWorkItem?
  private var lastSnapshot: PetRadarSnapshot?
  private var hasPublishedInitial = false
  private var running = false

  public var isRunning: Bool {
    lock.withLock { running }
  }

  public init(
    directory: URL = PetRadarFileWatcher.defaultDirectory(),
    onChange: @escaping @Sendable (PetRadarSnapshot?) -> Void
  ) {
    self.directory = directory
    self.onChange = onChange
  }

  deinit {
    stop()
  }

  public func start() {
    let shouldStart: Bool = lock.withLock {
      guard !running else { return false }
      running = true
      return true
    }
    guard shouldStart else { return }

    let fm = FileManager.default
    if !fm.fileExists(atPath: directory.path) {
      try? fm.createDirectory(
        at: directory,
        withIntermediateDirectories: true,
        attributes: [.posixPermissions: 0o700]
      )
    }

    var dirStat = stat()
    guard lstat(directory.path, &dirStat) == 0,
      (dirStat.st_mode & S_IFMT) == S_IFDIR,
      dirStat.st_uid == getuid()
    else {
      lock.withLock { running = false }
      return
    }

    let fd = open(directory.path, O_EVTONLY)
    guard fd >= 0 else {
      lock.withLock { running = false }
      return
    }

    let fsSource = DispatchSource.makeFileSystemObjectSource(
      fileDescriptor: fd,
      eventMask: [.write, .rename, .delete, .extend, .attrib],
      queue: queue
    )
    fsSource.setEventHandler { [weak self] in
      self?.scheduleRead()
    }
    fsSource.setCancelHandler {
      close(fd)
    }

    lock.withLock {
      self.fileDescriptor = fd
      self.source = fsSource
    }
    fsSource.resume()
    scheduleRead(immediate: true)
  }

  public func stop() {
    let (existingSource, existingWork): (DispatchSourceFileSystemObject?, DispatchWorkItem?) =
      lock.withLock {
        running = false
        let src = source
        source = nil
        fileDescriptor = -1
        let work = pendingRead
        pendingRead = nil
        hasPublishedInitial = false
        lastSnapshot = nil
        return (src, work)
      }
    existingWork?.cancel()
    existingSource?.cancel()
  }

  private func scheduleRead(immediate: Bool = false) {
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      let stillRunning = self.lock.withLock { self.running }
      guard stillRunning else { return }
      let targetURL = self.directory.appendingPathComponent(Self.fileName)
      let snapshot = PetRadarSnapshot.loadValidated(from: targetURL, now: Date())
      let shouldEmit: Bool = self.lock.withLock {
        guard self.running else { return false }
        if !self.hasPublishedInitial || self.lastSnapshot != snapshot {
          self.hasPublishedInitial = true
          self.lastSnapshot = snapshot
          return true
        }
        return false
      }
      if shouldEmit {
        self.onChange(snapshot)
      }
    }

    let previousWork: DispatchWorkItem? = lock.withLock {
      guard running else { return nil }
      let prev = pendingRead
      pendingRead = work
      return prev
    }
    previousWork?.cancel()
    if immediate {
      queue.async(execute: work)
    } else {
      queue.asyncAfter(deadline: .now() + .milliseconds(80), execute: work)
    }
  }
}
