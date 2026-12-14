import CoreServices
import Foundation
import os

/// One stream per approved root. Its task starts listening before the first scan, then
/// drains batches serially, including any events received while a scan was in progress.
final class FileSearchMonitor {
  private let stream: FSEventStreamRef
  private let buffer: EventBuffer
  let changes: AsyncStream<Void>

  init?(rootPath: String) {
    let (changes, signal) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let buffer = EventBuffer(prefix: rootPath + "/", signal: signal)
    var context = FSEventStreamContext(
      version: 0, info: Unmanaged.passUnretained(buffer).toOpaque(),
      retain: { info in
        guard let info else { return nil }
        return UnsafeRawPointer(Unmanaged<EventBuffer>.fromOpaque(info).retain().toOpaque())
      },
      release: { info in
        if let info { Unmanaged<EventBuffer>.fromOpaque(info).release() }
      }, copyDescription: nil)
    let options = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
    guard
      let stream = FSEventStreamCreate(
        nil, Self.receive, &context, [rootPath] as CFArray,
        FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
        0.12, FSEventStreamCreateFlags(options))
    else { return nil }
    FSEventStreamSetDispatchQueue(
      stream, DispatchQueue(label: "devpilot.file-search", qos: .utility))
    guard FSEventStreamStart(stream) else {
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
      return nil
    }
    self.stream = stream
    self.buffer = buffer
    self.changes = changes
  }

  deinit {
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
    buffer.signal.finish()
  }

  /// A pending wakeup may have been covered by the preceding batch.
  func takeChanges() -> Set<String>? {
    buffer.pending.withLock { batch in
      defer { batch = [] }
      if let batch, batch.isEmpty { return nil }
      return batch ?? []
    }
  }

  private final class EventBuffer: Sendable {
    let prefix: String
    let signal: AsyncStream<Void>.Continuation
    // nil means a complete recheck is needed. Bound the backlog even while indexing.
    let pending = OSAllocatedUnfairLock<Set<String>?>(initialState: [])

    init(prefix: String, signal: AsyncStream<Void>.Continuation) {
      self.prefix = prefix
      self.signal = signal
    }
  }

  private static let receive: FSEventStreamCallback = { _, info, count, rawPaths, flags, _ in
    guard let info else { return }
    let buffer = Unmanaged<EventBuffer>.fromOpaque(info).takeUnretainedValue()
    let paths = rawPaths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
    let rescan = FSEventStreamEventFlags(
      kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
        | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped
        | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount
        | kFSEventStreamEventFlagUnmount | kFSEventStreamEventFlagItemIsHardlink
        | kFSEventStreamEventFlagItemIsLastHardlink)
    var relativePaths = Set<String>()
    for offset in 0..<count {
      guard flags[offset] & rescan == 0, let path = String(validatingCString: paths[offset]),
        path.hasPrefix(buffer.prefix), path != buffer.prefix, relativePaths.count < 128
      else {
        relativePaths.removeAll()
        break
      }
      relativePaths.insert(String(path.dropFirst(buffer.prefix.count)))
    }
    buffer.pending.withLock { [relativePaths] batch in
      guard let pending = batch, !relativePaths.isEmpty, pending.count + relativePaths.count <= 128
      else {
        batch = nil
        return
      }
      batch?.formUnion(relativePaths)
    }
    buffer.signal.yield()
  }
}
