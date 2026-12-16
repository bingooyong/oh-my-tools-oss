import Darwin
import Foundation

struct FileSearchRecord: Sendable {
  let id = UUID()
  let path: String
  let foldedPath: String
  let foldedName: String
  var parentIndex: Int?
  let kind: FileKind
  var snapshot: FileIdentitySnapshot
  let createdAtNanoseconds: Int64

  var name: String { String(path.split(separator: "/").last ?? "") }

  // Include spare array capacity, string allocations and the directory worklist/set.
  var cost: Int {
    2 * MemoryLayout<Self>.stride + 144 + path.utf8.count + foldedPath.utf8.count
      + foldedName.utf8.count + (kind == .directory ? 128 : 0)
  }
}

struct FileSearchDirectoryID: Hashable, Sendable {
  let device: UInt64
  let inode: UInt64

  init(_ snapshot: FileIdentitySnapshot) {
    self.device = snapshot.device
    self.inode = snapshot.inode
  }
}

struct FileSearchCatalog: Sendable {
  private(set) var entries: [FileSearchRecord] = []
  private(set) var skipped = 0
  private(set) var truncated = false
  private(set) var bytes = 0

  /// Reopen from the authorized descriptor, verifying every recorded directory on the way.
  func open(
    _ index: Int, in directory: FileSearchDescriptor, root: FileSearchRoot,
    traversingDirectory: Bool = false
  ) throws -> FileSearchDescriptor {
    let entry = entries[index]
    let parent: FileSearchDescriptor
    if let parentIndex = entry.parentIndex {
      parent = try open(parentIndex, in: directory, root: root, traversingDirectory: true)
    } else {
      parent = directory
    }
    guard root.permits(entry.path, foldedName: entry.foldedName) else {
      throw FileIdentityError.hardExcluded
    }
    let child = try parent.openChild(entry.name, directoryOnly: entry.kind == .directory)
    // A sibling can change a directory's size and mtime without replacing it.
    // The selected target (including a selected directory) still requires an exact match.
    guard child.kind == entry.kind,
      traversingDirectory
        ? child.kind == .directory && child.snapshot.sameDirectory(as: entry.snapshot)
        : child.snapshot == entry.snapshot
    else {
      throw FileIdentityError.targetIdentityChanged
    }
    return child
  }

  /// A nil result preserves the existing snapshot and action tickets for excluded events.
  func refresh(
    root: FileSearchRoot, changedPaths: Set<String>, maximumEntries: Int,
    maximumDepth: Int, maximumBytes: Int
  ) async throws -> Self? {
    if !changedPaths.isEmpty, changedPaths.count <= 128 {
      switch try updatingFiles(
        root: root, changedPaths: changedPaths, maximumEntries: maximumEntries,
        maximumDepth: maximumDepth, maximumBytes: maximumBytes)
      {
      case .unchanged: return nil
      case .updated(let catalog): return catalog
      case .rescan: break
      }
    }
    return try await Self.build(
      root: root, maximumEntries: maximumEntries, maximumDepth: maximumDepth,
      maximumBytes: maximumBytes)
  }

  private enum FileUpdate {
    case unchanged
    case updated(FileSearchCatalog)
    case rescan
  }

  /// Directory changes, ambiguous names or capacity pressure need a fresh bounded walk.
  private func updatingFiles(
    root: FileSearchRoot, changedPaths: Set<String>, maximumEntries: Int,
    maximumDepth: Int, maximumBytes: Int
  ) throws -> FileUpdate {
    try Task.checkCancellation()
    let directory = try root.open()
    let pathBudget = FileSearchPath.maximumBytes - root.url.path.utf8.count - 1
    var parentPaths = Set<String>()
    var permittedPaths: [String: String] = [:]
    for path in changedPaths {
      try Task.checkCancellation()
      let components = path.split(separator: "/")
      guard !components.isEmpty, path.utf8.count <= pathBudget,
        (try? FileSearchPath.normalizeRelativePath(path)) == path,
        components.count <= maximumDepth + 1
      else { return .rescan }
      guard
        components.allSatisfy({ component in
          root.permits(
            String(path[..<component.endIndex]), foldedName: FileSearchPath.fold(String(component)))
        })
      else { continue }
      // On case-insensitive volumes both names of a case-only rename open the same file.
      let foldedPath = FileSearchPath.fold(path)
      guard permittedPaths[foldedPath] == nil else { return .rescan }
      permittedPaths[foldedPath] = path
      if let slash = path.lastIndex(of: "/") { parentPaths.insert(String(path[..<slash])) }
    }
    guard !permittedPaths.isEmpty else {
      try directory.checkBinding()
      return .unchanged
    }
    guard !truncated else { return .rescan }

    // Keep only offsets for this batch, without retaining a second full path index.
    var parents: [String: Int] = [:]
    var removed = IndexSet()
    var updated = self
    for (offset, record) in entries.enumerated() {
      if offset.isMultiple(of: 128) { try Task.checkCancellation() }
      if record.kind == .directory, parentPaths.contains(record.path) {
        parents[record.path] = offset
      }
      guard let path = permittedPaths[record.foldedPath] else { continue }
      guard record.kind == .regularFile, path == record.path else { return .rescan }
      removed.insert(offset)
      updated.bytes -= record.cost
    }
    guard parents.count == parentPaths.count else { return .rescan }
    var additions: [FileSearchRecord] = []
    for (foldedPath, path) in permittedPaths {
      try Task.checkCancellation()
      let name = String(path.split(separator: "/").last ?? "")
      let folded = FileSearchPath.fold(name)
      let parent = path.lastIndex(of: "/").flatMap { parents[String(path[..<$0])] }
      do {
        var container = directory
        if let parent {
          // Revalidate the whole indexed chain. A replaced parent invalidates its siblings too.
          container = try open(parent, in: directory, root: root, traversingDirectory: true)
          updated.entries[parent].snapshot = container.snapshot
        }
        // Only a missing name is a deletion. Every other failure needs a full recheck.
        var metadata = stat()
        if fstatat(container.fd, name, &metadata, AT_SYMLINK_NOFOLLOW) != 0 {
          guard errno == ENOENT else { return .rescan }
          try container.checkBinding()
          continue
        }
        let child = try container.openChild(name)
        guard child.kind == .regularFile else { return .rescan }
        try child.checkBinding()
        let record = FileSearchRecord(
          path: path, foldedPath: foldedPath, foldedName: folded,
          parentIndex: parent, kind: child.kind, snapshot: child.snapshot,
          createdAtNanoseconds: child.createdAtNanoseconds)
        guard record.cost <= maximumBytes - updated.bytes else { return .rescan }
        updated.bytes += record.cost
        additions.append(record)
      } catch is FileIdentityError {
        return .rescan
      }
    }
    let newCount = entries.count - removed.count + additions.count
    guard newCount <= maximumEntries else { return .rescan }
    // Match the bounded walk's status and force reconciliation on the next change.
    updated.truncated = newCount == maximumEntries
    updated.entries.append(contentsOf: additions)
    if !removed.isEmpty {
      // Directory slots can shift after deleting leaves. Rebase all parent references
      // against their old offsets before exposing the new snapshot to file actions.
      var index = 0
      updated.entries.removeAll { _ in
        defer { index += 1 }
        return removed.contains(index)
      }
      for offset in updated.entries.indices {
        if offset.isMultiple(of: 128) { try Task.checkCancellation() }
        if let parent = updated.entries[offset].parentIndex {
          updated.entries[offset].parentIndex = parent - removed.count(in: 0..<parent)
        }
      }
    }
    try directory.checkBinding()
    _ = try root.open()
    return .updated(updated)
  }

  static func build(
    root: FileSearchRoot, maximumEntries: Int, maximumDepth: Int, maximumBytes: Int
  ) async throws -> Self {
    try Task.checkCancellation()
    let directory = try root.open()
    var catalog = Self()
    var visited = Set([FileSearchDirectoryID(directory.snapshot)])
    var directories: [Int] = []
    var cursors = [try FileSearchDirectory(root: root, directory: directory, path: "", parent: nil)]
    var scanned = 0
    // Only the two live cursors hold directory streams. Queued work holds array offsets.
    while !cursors.isEmpty || !directories.isEmpty {
      try Task.checkCancellation()
      while cursors.count < 2, let index = directories.popLast() {
        do {
          let child = try catalog.open(index, in: directory, root: root, traversingDirectory: true)
          let path = catalog.entries[index].path
          cursors.append(
            try FileSearchDirectory(root: root, directory: child, path: path, parent: index))
        } catch {
          catalog.skipped += 1
        }
      }
      let batches = try await withThrowingTaskGroup(of: FileSearchBatch.self) { group in
        for cursor in cursors {
          group.addTask { try await cursor.next() }
        }
        var result: [FileSearchBatch] = []
        for try await batch in group { result.append(batch) }
        return result
      }
      for batch in batches {
        if batch.finished { cursors.removeAll { $0.parent == batch.parent } }
        scanned += batch.records.count + batch.skipped
        catalog.skipped += batch.skipped
        for record in batch.records {
          if record.kind == .directory {
            guard visited.insert(FileSearchDirectoryID(record.snapshot)).inserted else {
              catalog.skipped += 1
              continue
            }
          }
          guard catalog.entries.count < maximumEntries, record.cost <= maximumBytes - catalog.bytes
          else {
            catalog.truncated = true
            catalog.skipped += 1
            break
          }
          if record.kind == .directory {
            if record.path.split(separator: "/").count <= maximumDepth {
              directories.append(catalog.entries.count)
            } else {
              catalog.skipped += 1
            }
          }
          catalog.bytes += record.cost
          catalog.entries.append(record)
        }
        if catalog.truncated { break }
      }
      // Bound work even if a directory contains only excluded or unreadable entries.
      if scanned >= 200_000 || catalog.entries.count == maximumEntries {
        catalog.truncated = true
      }
      if catalog.truncated { break }
    }
    try Task.checkCancellation()
    try directory.checkBinding()
    _ = try root.open()
    return catalog
  }
}

struct FileSearchBatch: Sendable {
  let parent: Int?
  var records: [FileSearchRecord] = []
  var skipped = 0
  var finished = false
}

private final class FileSearchDirectoryStream {
  let handle: UnsafeMutablePointer<DIR>

  init(directory: FileSearchDescriptor) throws {
    let duplicate = openat(directory.fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard duplicate >= 0 else { throw FileIdentityError.unavailable }
    guard let handle = fdopendir(duplicate) else {
      Darwin.close(duplicate)
      throw FileIdentityError.unavailable
    }
    self.handle = handle
  }

  deinit { closedir(handle) }
}

actor FileSearchDirectory {
  let parent: Int?
  private let root: FileSearchRoot
  private let directory: FileSearchDescriptor
  private let stream: FileSearchDirectoryStream
  private let prefix: String
  private let foldedPrefix: String
  private let availablePathBytes: Int

  init(root: FileSearchRoot, directory: FileSearchDescriptor, path: String, parent: Int?) throws {
    try directory.checkBinding()
    self.root = root
    self.parent = parent
    self.directory = directory
    self.stream = try FileSearchDirectoryStream(directory: directory)
    self.prefix = path.isEmpty ? "" : path + "/"
    self.foldedPrefix = FileSearchPath.fold(prefix)
    self.availablePathBytes = FileSearchPath.maximumBytes - root.url.path.utf8.count - 1
  }

  func next() throws -> FileSearchBatch {
    do {
      return try readBatch()
    } catch is FileIdentityError where parent != nil {
      // Discard any partial batch from a moved descendant. Root loss must still stop the scan.
      try Task.checkCancellation()
      _ = try root.open()
      return FileSearchBatch(parent: parent, skipped: 1, finished: true)
    }
  }

  private func readBatch() throws -> FileSearchBatch {
    var batch = FileSearchBatch(parent: parent)
    try directory.checkBinding()
    for _ in 0..<128 {
      try Task.checkCancellation()
      errno = 0
      guard let dirent = readdir(stream.handle) else {
        guard errno == 0 else { throw FileIdentityError.unavailable }
        batch.finished = true
        break
      }
      let length = Int(dirent.pointee.d_namlen)
      let decoded = withUnsafeBytes(of: &dirent.pointee.d_name) { bytes in
        String(bytes: bytes.prefix(length), encoding: .utf8)
      }
      guard let name = decoded else {
        batch.skipped += 1
        continue
      }
      if name == "." || name == ".." { continue }
      let path = prefix + name
      let folded = FileSearchPath.fold(name)
      guard path.utf8.count <= availablePathBytes, root.permits(path, foldedName: folded) else {
        batch.skipped += 1
        continue
      }
      do {
        let child = try directory.openChild(name)
        batch.records.append(
          FileSearchRecord(
            path: path, foldedPath: foldedPrefix + folded, foldedName: folded, parentIndex: parent,
            kind: child.kind, snapshot: child.snapshot,
            createdAtNanoseconds: child.createdAtNanoseconds))
      } catch {
        batch.skipped += 1
      }
    }
    try directory.checkBinding()
    return batch
  }
}

struct FileSearchHit: Sendable {
  let index: Int
  let result: FileSearchResult
}

private struct FileSearchCandidate {
  let index: Int
  let score: Int
}

extension FileSearchCatalog {
  func match(
    _ query: FileSearchQuery, generation: UInt64, root: FileSearchRoot
  ) throws -> [FileSearchHit] {
    try Task.checkCancellation()
    let directory = try root.open()
    let wildcard = query.wildcardPrefix
    let needle = FileSearchPath.fold(wildcard ? String(query.text.dropFirst()) : query.text)
    let spansComponents = needle.utf8.contains(0x2F)
    let asciiNeedle = needle.utf8.allSatisfy { $0 < 128 } ? Array(needle.utf8) : []
    var lastParent: Int?
    var parentMatches = false
    let scope = FileSearchPath.fold(query.relativePath)
    let prefix = scope.isEmpty ? "" : scope + "/"
    var best: [FileSearchCandidate] = []
    best.reserveCapacity(query.limit + 1)

    for (index, entry) in entries.enumerated() {
      if index.isMultiple(of: 128) { try Task.checkCancellation() }
      if let kind = query.kind, kind != entry.kind { continue }
      if query.mode == .navigate {
        let parentPath = entry.parentIndex.map { entries[$0].foldedPath } ?? ""
        guard parentPath == scope else { continue }
      } else if !prefix.isEmpty && !entry.foldedPath.hasPrefix(prefix) {
        continue
      }
      let score: Int
      if needle.isEmpty {
        score = 0
      } else if entry.foldedName == needle {
        score = 1000
      } else if entry.foldedName.hasPrefix(needle) {
        score = 700
      } else if contains(needle, ascii: asciiNeedle, in: entry.foldedName) {
        score = 400
      } else {
        guard !wildcard else { continue }
        if spansComponents {
          guard contains(needle, ascii: asciiNeedle, in: entry.foldedPath) else { continue }
        } else {
          // A slash-free query that missed the name can only match its parent path.
          // Directory batches group siblings, so one cached answer suffices.
          guard let parent = entry.parentIndex else { continue }
          if parent != lastParent {
            lastParent = parent
            parentMatches = contains(needle, ascii: asciiNeedle, in: entries[parent].foldedPath)
          }
          guard parentMatches else { continue }
        }
        score = 100
      }

      // Retain at most one screen of offsets. Broad queries must not allocate every DTO.
      // Keep navigation paths traversable, and filter before truncating to the best matches.
      let navigationFolder = query.mode == .navigate && entry.kind == .directory
      if !query.fileExtensions.isEmpty && !navigationFolder {
        guard entry.kind == .regularFile,
          query.fileExtensions.contains((entry.foldedName as NSString).pathExtension)
        else { continue }
      }
      let candidate = FileSearchCandidate(index: index, score: score)
      if best.count == query.limit, let last = best.last, !precedes(candidate, last, query) {
        continue
      }
      guard root.permits(entry.path, foldedName: entry.foldedName) else { continue }
      var lower = 0
      var upper = best.count
      while lower < upper {
        let middle = (lower + upper) / 2
        if precedes(candidate, best[middle], query) {
          upper = middle
        } else {
          lower = middle + 1
        }
      }
      best.insert(candidate, at: lower)
      if best.count > query.limit { best.removeLast() }
    }

    try Task.checkCancellation()
    try directory.checkBinding()
    return try best.map { candidate in
      let entry = entries[candidate.index]
      let dto = try FileSearchResultDTO(
        id: entry.id, rootID: root.id, generation: generation, relativePath: entry.path,
        displayName: entry.name, kind: entry.kind, snapshot: entry.snapshot)
      return FileSearchHit(
        index: candidate.index,
        result: FileSearchResult(
          dto: dto, score: candidate.score, createdAtNanoseconds: entry.createdAtNanoseconds))
    }
  }

  private func contains(_ needle: String, ascii: [UInt8], in text: String) -> Bool {
    // Both strings are already folded. Avoid Foundation substring conversion for ASCII,
    // but keep its canonical matching behavior for non-ASCII and non-contiguous strings.
    guard !ascii.isEmpty else { return text.contains(needle) }
    return text.utf8.withContiguousStorageIfAvailable { bytes in
      guard bytes.allSatisfy({ $0 < 128 }) else { return text.contains(needle) }
      return ascii.withUnsafeBufferPointer { token in
        memmem(bytes.baseAddress, bytes.count, token.baseAddress, token.count) != nil
      }
    } ?? text.contains(needle)
  }

  private func precedes(
    _ lhs: FileSearchCandidate, _ rhs: FileSearchCandidate, _ query: FileSearchQuery
  ) -> Bool {
    let left = entries[lhs.index]
    let right = entries[rhs.index]
    if query.foldersFirst && left.kind != right.kind { return left.kind == .directory }
    switch query.sort {
    case .relevance:
      if lhs.score != rhs.score { return lhs.score > rhs.score }
    case .nameAscending, .nameDescending:
      if left.foldedName != right.foldedName {
        return query.sort == .nameAscending
          ? left.foldedName < right.foldedName : left.foldedName > right.foldedName
      }
    case .createdAscending, .createdDescending:
      let a = left.createdAtNanoseconds
      let b = right.createdAtNanoseconds
      if a != b { return query.sort == .createdAscending ? a < b : a > b }
    case .modifiedAscending, .modifiedDescending:
      let a = left.snapshot.modifiedAtNanoseconds
      let b = right.snapshot.modifiedAtNanoseconds
      if a != b { return query.sort == .modifiedAscending ? a < b : a > b }
    }
    if left.foldedPath != right.foldedPath { return left.foldedPath < right.foldedPath }
    return left.path.utf8.lexicographicallyPrecedes(right.path.utf8)
  }
}
