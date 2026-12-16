import Foundation

public enum FileSearchQueryMode: String, Codable, Sendable {
  case name, navigate, open, reveal
}

public enum FileSearchSort: Sendable {
  case relevance, nameAscending, nameDescending
  case createdAscending, createdDescending, modifiedAscending, modifiedDescending
}

public enum FileSearchQueryError: Error, Equatable, Sendable {
  case invalidLimit, invalidText, pathEscapesRoot
}

public struct FileSearchQuery: Equatable, Sendable {
  public let origin = ActionOrigin.fileSearch
  public let text: String
  public let relativePath: String
  public let mode: FileSearchQueryMode
  public let sort: FileSearchSort
  public let foldersFirst: Bool
  public let limit: Int
  public let kind: FileKind?
  public let fileExtensions: Set<String>

  public init(
    text: String, relativePath: String = "", mode: FileSearchQueryMode = .name,
    sort: FileSearchSort = .relevance, foldersFirst: Bool = true, limit: Int = 50,
    kind: FileKind? = nil, fileExtensions: Set<String> = []
  ) throws {
    guard (1...100).contains(limit) else { throw FileSearchQueryError.invalidLimit }
    guard !text.contains("\0"), text.utf8.count <= FileSearchPath.maximumBytes else {
      throw FileSearchQueryError.invalidText
    }
    do {
      self.relativePath = try FileSearchPath.normalizeRelativePath(relativePath)
      if text.split(separator: "/").contains("..") { throw FileIdentityError.pathEscapesRoot }
    } catch FileIdentityError.pathEscapesRoot {
      throw FileSearchQueryError.pathEscapesRoot
    } catch {
      throw FileSearchQueryError.invalidText
    }
    self.text = text
    self.mode = mode
    self.sort = sort
    self.foldersFirst = foldersFirst
    self.limit = limit
    self.kind = kind
    self.fileExtensions = try FileSearchTypePreferences.normalized(fileExtensions)
  }

  public static func parse(
    _ input: String, relativePath: String = "", limit: Int = 50,
    sort: FileSearchSort = .relevance, foldersFirst: Bool = true,
    kind: FileKind? = nil, fileExtensions: Set<String> = []
  ) throws -> Self {
    let mode: FileSearchQueryMode
    var scope = relativePath
    var text = input
    if input.hasPrefix("find ") {
      mode = .reveal
      text.removeFirst(5)
    } else if input.hasPrefix("open ") || input.hasPrefix(" ") {
      mode = .open
      text.removeFirst(input.hasPrefix(" ") ? 1 : 5)
    } else if input == "~" || input.hasPrefix("/") || input.hasPrefix("~/") {
      mode = .navigate
      scope = String(input.dropFirst(input.hasPrefix("~/") ? 2 : 1))
      text = ""
    } else {
      mode = .name
    }
    return try Self(
      text: text, relativePath: scope, mode: mode, sort: sort, foldersFirst: foldersFirst,
      limit: limit, kind: kind, fileExtensions: fileExtensions)
  }

  public var wildcardPrefix: Bool { text.hasPrefix("*") }

  public func makeDTO(
    rootID: UUID, generation: UInt64, rootSnapshot: FileIdentitySnapshot
  ) throws -> FileSearchQueryDTO {
    try FileSearchQueryDTO(
      rootID: rootID, generation: generation, relativePath: relativePath,
      query: text, limit: limit, rootSnapshot: rootSnapshot, mode: mode, kind: kind,
      fileExtensions: fileExtensions)
  }
}

public struct FileSearchResult: Equatable, Sendable {
  public let dto: FileSearchResultDTO
  public let score: Int
  public let createdAtNanoseconds: Int64

  public func precedesByRelevance(_ other: Self, foldersFirst: Bool) -> Bool {
    if foldersFirst && dto.kind != other.dto.kind { return dto.kind == .directory }
    if score != other.score { return score > other.score }
    let left = FileSearchPath.fold(dto.relativePath)
    let right = FileSearchPath.fold(other.dto.relativePath)
    if left != right { return left < right }
    if !dto.relativePath.utf8.elementsEqual(other.dto.relativePath.utf8) {
      return dto.relativePath.utf8.lexicographicallyPrecedes(other.dto.relativePath.utf8)
    }
    return dto.rootID.uuidString < other.dto.rootID.uuidString
  }
}

public enum FileSearchIndexStatus: Sendable {
  case idle, indexing, ready, incomplete, permissionDenied, failed
}

public struct FileSearchIndexSnapshot: Equatable, Sendable {
  public let generation: UInt64
  public let status: FileSearchIndexStatus
  public let entryCount: Int
  public let skippedCount: Int
  public let truncated: Bool
  public let estimatedBytes: Int
}

public enum FileSearchError: Error, Equatable, Sendable {
  case rootUnavailable, rootIdentityChanged, staleGeneration, cancelled
}

public protocol FileSearchProvider: FileSearchReading {
  func rebuild(generation: UInt64?) async throws -> FileSearchIndexSnapshot
  func search(_ query: FileSearchQuery, generation: UInt64?) async throws -> [FileSearchResult]
  func cancel(generation: UInt64) async
  func close() async
}

public actor FileSearchIndex: FileSearchProvider {
  public let root: FileSearchRoot
  public private(set) var status: FileSearchIndexStatus = .idle
  public private(set) var generation: UInt64 = 0

  private let maximumEntries: Int
  private let maximumDepth: Int
  private let maximumBytes: Int
  private var catalog = FileSearchCatalog()
  private var buildTask: Task<FileSearchCatalog?, Error>?
  private var queryTask: Task<[FileSearchHit], Error>?
  private var latestQueryGeneration: UInt64?
  private var ticket: FileActionTicket?
  private var hits: [FileSearchHit] = []

  public init(
    root: FileSearchRoot, maximumEntries: Int = 100_000, maximumDepth: Int = 64,
    maximumBytes: Int = 64 * 1024 * 1024
  ) {
    self.root = root
    self.maximumEntries = min(100_000, max(1, maximumEntries))
    self.maximumDepth = min(64, max(1, maximumDepth))
    self.maximumBytes = min(64 * 1024 * 1024, max(1, maximumBytes))
  }

  public func rebuild(generation requested: UInt64? = nil) async throws -> FileSearchIndexSnapshot {
    let version = requested ?? generation &+ 1
    guard version > generation else { throw FileSearchError.staleGeneration }
    close()
    generation = version
    status = .indexing
    return try await updateCatalog(changedPaths: [], preserveExisting: false)
  }

  /// Input paths are relative to the authorized root. An empty set requests a full rescan.
  /// While this runs, searches can still use the previous verified snapshot.
  public func refresh(changedPaths: Set<String>) async throws -> FileSearchIndexSnapshot {
    guard status == .ready || status == .incomplete || status == .indexing else {
      throw FileSearchError.rootUnavailable
    }
    // Superseding a pending refresh must also cover the previous batch's events.
    let hasSnapshot = status == .ready || status == .incomplete
    let paths = hasSnapshot && buildTask == nil ? changedPaths : []
    buildTask?.cancel()
    return try await updateCatalog(changedPaths: paths, preserveExisting: hasSnapshot)
  }

  private func updateCatalog(
    changedPaths: Set<String>, preserveExisting: Bool
  ) async throws -> FileSearchIndexSnapshot {
    let task = Task.detached(priority: .utility) {
      [root, catalog, maximumEntries, maximumDepth, maximumBytes] in
      try await catalog.refresh(
        root: root, changedPaths: changedPaths, maximumEntries: maximumEntries,
        maximumDepth: maximumDepth, maximumBytes: maximumBytes)
    }
    buildTask = task
    do {
      let built = try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
      guard buildTask == task, !Task.isCancelled else { throw CancellationError() }
      buildTask = nil
      if let built {
        if preserveExisting {
          invalidateQuery()
          generation &+= 1
        }
        catalog = built
        status = built.skipped == 0 && !built.truncated ? .ready : .incomplete
      }
      return FileSearchIndexSnapshot(
        generation: generation, status: status, entryCount: catalog.entries.count,
        skippedCount: catalog.skipped, truncated: catalog.truncated, estimatedBytes: catalog.bytes)
    } catch {
      guard buildTask == task else { throw FileSearchError.cancelled }
      if preserveExisting, error is CancellationError {
        buildTask = nil
        throw FileSearchError.cancelled
      }
      if preserveExisting, error is FileIdentityError {
        close()
        status = .permissionDenied
        throw FileSearchError.rootIdentityChanged
      }
      if preserveExisting {
        buildTask = nil
        throw error
      }
      close()
      if error is CancellationError { throw FileSearchError.cancelled }
      status = error is FileIdentityError ? .permissionDenied : .failed
      throw error
    }
  }

  private func invalidateQuery() {
    queryTask?.cancel()
    queryTask = nil
    ticket?.invalidate()
    ticket = nil
    hits.removeAll()
  }

  public func cancel(generation requested: UInt64) {
    guard requested >= (latestQueryGeneration ?? 0) else { return }
    latestQueryGeneration = requested
    invalidateQuery()
  }

  public func close() {
    buildTask?.cancel()
    buildTask = nil
    invalidateQuery()
    catalog = FileSearchCatalog()
    status = .idle
  }

  public func search(_ query: FileSearchQueryDTO) async throws -> [FileSearchResultDTO] {
    guard query.rootID == root.id, query.rootSnapshot == root.snapshot else {
      throw FileSearchError.rootIdentityChanged
    }
    let local = try FileSearchQuery(
      text: query.query, relativePath: query.relativePath, mode: query.mode, limit: query.limit,
      kind: query.kind, fileExtensions: query.fileExtensions)
    return try await search(local, generation: query.generation).map(\.dto)
  }

  public func search(_ query: FileSearchQuery, generation requested: UInt64? = nil) async throws
    -> [FileSearchResult]
  {
    guard status == .ready || status == .incomplete else { throw FileSearchError.rootUnavailable }
    let version = requested ?? (latestQueryGeneration ?? 0) &+ 1
    if let latestQueryGeneration, version <= latestQueryGeneration {
      throw FileSearchError.staleGeneration
    }
    invalidateQuery()
    latestQueryGeneration = version
    let task = Task.detached(priority: .userInitiated) { [root, catalog] in
      try catalog.match(query, generation: version, root: root)
    }
    queryTask = task
    do {
      let found = try await withTaskCancellationHandler {
        try await task.value
      } onCancel: {
        task.cancel()
      }
      guard queryTask == task, !Task.isCancelled else { throw CancellationError() }
      queryTask = nil
      hits = found
      ticket = FileActionTicket()
      return found.map(\.result)
    } catch {
      guard queryTask == task else { throw FileSearchError.cancelled }
      invalidateQuery()
      if error is CancellationError { throw FileSearchError.cancelled }
      if error is FileIdentityError {
        close()
        status = .permissionDenied
        throw FileSearchError.rootIdentityChanged
      }
      throw error
    }
  }

  public func execute(
    _ action: FileAction, result: FileSearchResultDTO, using executor: FileActionExecutor
  ) async throws -> FileActionOutcome {
    guard let ticket, result.generation == latestQueryGeneration,
      let hit = hits.first(where: { $0.result.dto == result })
    else { throw FileActionError.invalidResult }
    try Task.checkCancellation()
    let directory: FileSearchDescriptor
    do {
      directory = try root.open()
    } catch {
      close()
      status = .permissionDenied
      throw FileActionError.rootUnavailable
    }
    let target: FileSearchDescriptor
    do {
      target = try catalog.open(hit.index, in: directory, root: root)
    } catch {
      hits.removeAll { $0.index == hit.index }
      if error as? FileIdentityError == .unsafeLink { throw FileActionError.unsafeLink }
      throw FileActionError.targetChanged
    }
    let bound = hit.result.dto
    if action == .open { try FileActionExecutor.validateOpen(bound) }
    let url = root.url.appendingPathComponent(
      bound.relativePath, isDirectory: bound.kind == .directory)
    return try await executor.perform(action, url: url, target: target, ticket: ticket)
  }
}
