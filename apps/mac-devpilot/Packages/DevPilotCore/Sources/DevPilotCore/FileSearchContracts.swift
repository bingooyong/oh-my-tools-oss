import Foundation

public enum FileKind: String, Codable, Hashable, Sendable {
  case directory
  case regularFile
}

/// Identity captured while a file or root is authorized.
public struct FileIdentitySnapshot: Codable, Equatable, Hashable, Sendable {
  public let device: UInt64
  public let inode: UInt64
  public let size: UInt64
  public let modifiedAtNanoseconds: Int64
  public let permissions: UInt16
  public let owner: UInt32

  public init(
    device: UInt64, inode: UInt64, size: UInt64, modifiedAtNanoseconds: Int64,
    permissions: UInt16, owner: UInt32
  ) {
    self.device = device
    self.inode = inode
    self.size = size
    self.modifiedAtNanoseconds = modifiedAtNanoseconds
    self.permissions = permissions
    self.owner = owner
  }
}

/// A bounded, root-relative file search request. Its provenance is fixed by the constructor.
public struct FileSearchQueryDTO: Codable, Equatable, Hashable, Sendable {
  public let rootID: UUID
  public let generation: UInt64
  public let relativePath: String
  public let query: String
  public let mode: FileSearchQueryMode
  public let kind: FileKind?
  public let fileExtensions: Set<String>
  public let limit: Int
  public let rootSnapshot: FileIdentitySnapshot
  public let origin: ActionOrigin
  public let sensitiveClass: SensitiveClass
  public let localOnly: Bool

  public init(
    rootID: UUID, generation: UInt64, relativePath: String, query: String, limit: Int,
    rootSnapshot: FileIdentitySnapshot, mode: FileSearchQueryMode = .name, kind: FileKind? = nil,
    fileExtensions: Set<String> = []
  ) throws {
    guard (1...100).contains(limit) else {
      throw FileSearchContractError.invalidLimit
    }
    guard !relativePath.contains("\0"), !query.contains("\0") else {
      throw FileSearchContractError.invalidText
    }
    self.rootID = rootID
    self.generation = generation
    self.relativePath = relativePath
    self.query = query
    self.mode = mode
    self.kind = kind
    self.fileExtensions = try FileSearchTypePreferences.normalized(fileExtensions)
    self.limit = limit
    self.rootSnapshot = rootSnapshot
    self.origin = .fileSearch
    self.sensitiveClass = .strict
    self.localOnly = true
  }

  private enum CodingKeys: String, CodingKey {
    case rootID, generation, relativePath, query, mode, kind, fileExtensions, limit, rootSnapshot,
      origin, sensitiveClass,
      localOnly
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let rootID = try container.decode(UUID.self, forKey: .rootID)
    let generation = try container.decode(UInt64.self, forKey: .generation)
    let relativePath = try container.decode(String.self, forKey: .relativePath)
    let query = try container.decode(String.self, forKey: .query)
    let limit = try container.decode(Int.self, forKey: .limit)
    let rootSnapshot = try container.decode(FileIdentitySnapshot.self, forKey: .rootSnapshot)
    guard try container.decode(ActionOrigin.self, forKey: .origin) == .fileSearch,
      try container.decode(SensitiveClass.self, forKey: .sensitiveClass) == .strict,
      try container.decode(Bool.self, forKey: .localOnly)
    else {
      throw FileSearchContractError.invalidMetadata
    }
    try self.init(
      rootID: rootID, generation: generation, relativePath: relativePath, query: query,
      limit: limit, rootSnapshot: rootSnapshot,
      mode: container.decodeIfPresent(FileSearchQueryMode.self, forKey: .mode) ?? .name,
      kind: container.decodeIfPresent(FileKind.self, forKey: .kind),
      fileExtensions: container.contains(.fileExtensions)
        ? container.decode(Set<String>.self, forKey: .fileExtensions) : [])
  }
}

/// A metadata-only file search result. File contents are intentionally absent.
public struct FileSearchResultDTO: Codable, Equatable, Hashable, Sendable {
  public let id: UUID
  public let rootID: UUID
  public let generation: UInt64
  public let relativePath: String
  public let displayName: String
  public let kind: FileKind
  public let snapshot: FileIdentitySnapshot
  public let origin: ActionOrigin
  public let sensitiveClass: SensitiveClass
  public let localOnly: Bool

  public init(
    id: UUID = UUID(), rootID: UUID, generation: UInt64, relativePath: String,
    displayName: String, kind: FileKind, snapshot: FileIdentitySnapshot
  ) throws {
    guard !relativePath.contains("\0"), !displayName.contains("\0"), !displayName.isEmpty else {
      throw FileSearchContractError.invalidText
    }
    self.id = id
    self.rootID = rootID
    self.generation = generation
    self.relativePath = relativePath
    self.displayName = displayName
    self.kind = kind
    self.snapshot = snapshot
    self.origin = .fileSearch
    self.sensitiveClass = .strict
    self.localOnly = true
  }

  private enum CodingKeys: String, CodingKey {
    case id, rootID, generation, relativePath, displayName, kind, snapshot, origin, sensitiveClass,
      localOnly
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    let id = try container.decode(UUID.self, forKey: .id)
    let rootID = try container.decode(UUID.self, forKey: .rootID)
    let generation = try container.decode(UInt64.self, forKey: .generation)
    let relativePath = try container.decode(String.self, forKey: .relativePath)
    let displayName = try container.decode(String.self, forKey: .displayName)
    let kind = try container.decode(FileKind.self, forKey: .kind)
    let snapshot = try container.decode(FileIdentitySnapshot.self, forKey: .snapshot)
    guard try container.decode(ActionOrigin.self, forKey: .origin) == .fileSearch,
      try container.decode(SensitiveClass.self, forKey: .sensitiveClass) == .strict,
      try container.decode(Bool.self, forKey: .localOnly)
    else {
      throw FileSearchContractError.invalidMetadata
    }
    try self.init(
      id: id, rootID: rootID, generation: generation, relativePath: relativePath,
      displayName: displayName, kind: kind, snapshot: snapshot)
  }
}

public enum FileSearchContractError: Error, Equatable, Sendable {
  case invalidLimit
  case invalidText
  case invalidMetadata
}

public protocol FileSearchReading: Sendable {
  func search(_ query: FileSearchQueryDTO) async throws -> [FileSearchResultDTO]
}
