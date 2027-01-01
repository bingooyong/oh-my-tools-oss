import Foundation

public enum HostsSizeCaps {
  public static let maxEntryBytes = 1_048_576
  public static let maxAggregatedBytes = 5_242_880
  public static let maxRealtimeHighlightBytes = 131_072
  public static let maxProfileCount = 200
  public static let maxTitleLength = 64
}

/// Virtual unpersisted root identifier representing the read-only system `/etc/hosts` view.
public let hostsSystemNodeID = "0"

public enum HostsProfileKind: String, Codable, CaseIterable, Sendable {
  case local
  case folder
  case group
  case remote
}

public enum HostsFolderMode: String, Codable, CaseIterable, Sendable {
  case multiple
  case single
}

public enum HostsWriteMode: String, Codable, CaseIterable, Sendable {
  case append
  case overwrite
}

public struct HostsRemoteConfig: Codable, Equatable, Sendable {
  public var urlString: String
  public var refreshIntervalMinutes: Int
  public var allowPrivateNetwork: Bool
  public var allowInsecureHTTP: Bool
  public var etag: String?
  public var lastModified: String?
  public var contentSHA256: String?

  public init(
    urlString: String,
    refreshIntervalMinutes: Int,
    allowPrivateNetwork: Bool = false,
    allowInsecureHTTP: Bool = false,
    etag: String? = nil,
    lastModified: String? = nil,
    contentSHA256: String? = nil
  ) {
    self.urlString = urlString
    self.refreshIntervalMinutes = refreshIntervalMinutes
    self.allowPrivateNetwork = allowPrivateNetwork
    self.allowInsecureHTTP = allowInsecureHTTP
    self.etag = etag
    self.lastModified = lastModified
    self.contentSHA256 = contentSHA256
  }
}

public struct HostsProfileNode: Identifiable, Codable, Equatable, Sendable {
  public let id: UUID
  public var title: String
  public var kind: HostsProfileKind
  public var isEnabled: Bool
  public var folderMode: HostsFolderMode
  public var parentID: UUID?
  public var sortOrder: Int
  public var content: String
  public var groupMemberIDs: [UUID]
  public var remote: HostsRemoteConfig?
  public var updatedAt: Date

  public init(
    id: UUID = UUID(),
    title: String,
    kind: HostsProfileKind = .local,
    isEnabled: Bool = false,
    folderMode: HostsFolderMode = .multiple,
    parentID: UUID? = nil,
    sortOrder: Int = 0,
    content: String = "",
    groupMemberIDs: [UUID] = [],
    remote: HostsRemoteConfig? = nil,
    updatedAt: Date = Date()
  ) {
    self.id = id
    self.title = title
    self.kind = kind
    self.isEnabled = isEnabled
    self.folderMode = folderMode
    self.parentID = parentID
    self.sortOrder = sortOrder
    self.content = content
    self.groupMemberIDs = groupMemberIDs
    self.remote = remote
    self.updatedAt = updatedAt
  }
}

public struct HostsWorkspaceDocument: Codable, Equatable, Sendable {
  public static let currentVersion = 1

  public var version: Int
  public var writeMode: HostsWriteMode
  public var flushDNSOnApply: Bool
  public var profiles: [HostsProfileNode]

  public init(
    version: Int = HostsWorkspaceDocument.currentVersion,
    writeMode: HostsWriteMode = .append,
    flushDNSOnApply: Bool = true,
    profiles: [HostsProfileNode] = []
  ) {
    self.version = version
    self.writeMode = writeMode
    self.flushDNSOnApply = flushDNSOnApply
    self.profiles = profiles
  }
}

public struct HostsLineDiagnostic: Identifiable, Equatable, Sendable {
  public enum Kind: String, Sendable {
    case invalidSyntax
    case duplicateIPv4
    case duplicateIPv6
  }

  public let id: String
  public let lineNumber: Int
  public let kind: Kind
  public let message: String

  public init(id: String, lineNumber: Int, kind: Kind, message: String) {
    self.id = id
    self.lineNumber = lineNumber
    self.kind = kind
    self.message = message
  }
}

public struct HostsDiffLine: Identifiable, Equatable, Sendable {
  public enum Kind: String, Sendable {
    case context
    case added
    case removed
  }

  public let id: String
  public let kind: Kind
  public let oldLineNumber: Int?
  public let newLineNumber: Int?
  public let text: String

  public init(
    id: String,
    kind: Kind,
    oldLineNumber: Int? = nil,
    newLineNumber: Int? = nil,
    text: String
  ) {
    self.id = id
    self.kind = kind
    self.oldLineNumber = oldLineNumber
    self.newLineNumber = newLineNumber
    self.text = text
  }
}

public struct HostsUnifiedDiff: Equatable, Sendable {
  public let lines: [HostsDiffLine]
  public let addedCount: Int
  public let removedCount: Int
  public let wasSummarized: Bool

  public var isEmpty: Bool {
    addedCount == 0 && removedCount == 0
  }

  public init(
    lines: [HostsDiffLine],
    addedCount: Int,
    removedCount: Int,
    wasSummarized: Bool = false
  ) {
    self.lines = lines
    self.addedCount = addedCount
    self.removedCount = removedCount
    self.wasSummarized = wasSummarized
  }
}

public enum HostsSyntaxTokenKind: Equatable, Sendable {
  case plain
  case comment
  case ipAddress
  case hostname
  case marker
  case invalid
}
