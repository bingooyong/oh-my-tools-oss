import Foundation

@MainActor
public final class WorkflowDocumentStore {
  public nonisolated static let storageKey = "devpilot.workflow.documents.v1"
  public nonisolated static let maxDocuments = 64
  public nonisolated static let maxStoredBytes = 4 * 1_024 * 1_024
  public nonisolated static let maxNativeBytes = 1_024 * 1_024

  public enum StoreError: Error, LocalizedError, Equatable, Sendable {
    case invalidCatalog
    case invalidNativeDocument
    case duplicateSourceBundleID
    case unsupportedVersion(Int)
    case tooLarge

    public var errorDescription: String? {
      switch self {
      case .invalidCatalog: "本地工作流目录数据无效。请先恢复原有数据。"
      case .invalidNativeDocument: "文件不是有效的 MacDevPilot 工作流。"
      case .duplicateSourceBundleID: "已有工作流使用同一个 Alfred 来源标识。"
      case .unsupportedVersion(let version): "不支持工作流文件版本 \(version)。"
      case .tooLarge: "工作流数据超出大小或数量限制。"
      }
    }
  }

  private struct Header: Decodable {
    let version: Int
  }

  private struct CatalogEnvelope: Codable {
    let version: Int
    let documents: [WorkflowDocument]
  }

  private struct NativeEnvelope: Codable {
    let format: String
    let version: Int
    let document: WorkflowDocument
  }

  private nonisolated static let currentVersion = 1
  private nonisolated static let nativeFormat = "devpilot.workflow.document"

  private static let approvalKey = "devpilot.workflow.localApprovals.v1"
  private let defaults: UserDefaults

  // Local review decisions must never travel with exported or imported documents.
  public var rememberedApprovalDigests: Set<String> {
    get {
      guard let values = defaults.object(forKey: Self.approvalKey) as? [String],
        values.count <= Self.maxDocuments * WorkflowDocument.maxDocumentNodes + 64,
        values.allSatisfy({ $0.utf8.count == 64 && $0.allSatisfy(\.isHexDigit) })
      else { return [] }
      return Set(values)
    }
    set {
      if newValue.isEmpty {
        defaults.removeObject(forKey: Self.approvalKey)
      } else {
        defaults.set(newValue.sorted(), forKey: Self.approvalKey)
      }
    }
  }

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  public func load() throws -> [WorkflowDocument] {
    guard let stored = defaults.object(forKey: Self.storageKey) else { return [] }
    guard let data = stored as? Data else { throw StoreError.invalidCatalog }
    let documents = try Self.decode(
      CatalogEnvelope.self, from: data, maxBytes: Self.maxStoredBytes, invalid: .invalidCatalog
    ).documents
    try Self.validateCatalog(documents)
    return documents.map { $0.resolvingLegacyBase64Actions() }
  }

  public func save(_ documents: [WorkflowDocument]) throws {
    // A caller opening a damaged catalog must not overwrite those bytes with an empty list.
    _ = try load()
    try Self.validateCatalog(documents)
    let data = try Self.encode(CatalogEnvelope(version: Self.currentVersion, documents: documents))
    guard data.count <= Self.maxStoredBytes else { throw StoreError.tooLarge }
    defaults.set(data, forKey: Self.storageKey)
  }

  /// Native import creates a disabled draft with its own local identity.
  public nonisolated static func importNative(_ data: Data) throws -> WorkflowDocument {
    let envelope = try decode(
      NativeEnvelope.self, from: data, maxBytes: maxNativeBytes, invalid: .invalidNativeDocument)
    guard envelope.format == nativeFormat else { throw StoreError.invalidNativeDocument }
    try envelope.document.validateStructure()
    return envelope.document.resolvingLegacyBase64Actions().duplicated()
  }

  public nonisolated static func exportNative(_ document: WorkflowDocument) throws -> Data {
    try document.validateStructure()
    let data = try encode(
      NativeEnvelope(format: nativeFormat, version: currentVersion, document: document))
    guard data.count <= maxNativeBytes else { throw StoreError.tooLarge }
    return data
  }

  private static func validateCatalog(_ documents: [WorkflowDocument]) throws {
    guard documents.count <= maxDocuments else { throw StoreError.tooLarge }
    guard Set(documents.map(\.id)).count == documents.count else { throw StoreError.invalidCatalog }
    var sourceBundleIDs = Set<String>()
    for document in documents {
      if let sourceID = document.sourceBundleID?.trimmingCharacters(in: .whitespacesAndNewlines),
        !sourceID.isEmpty, !sourceBundleIDs.insert(sourceID).inserted
      {
        throw StoreError.duplicateSourceBundleID
      }
      if document.isEnabled {
        try document.validateForPublish(against: documents)
      } else {
        try document.validateStructure()
      }
    }
  }

  private nonisolated static func encode<Value: Encodable>(_ value: Value) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try encoder.encode(value)
  }

  private nonisolated static func decode<Value: Decodable>(
    _ type: Value.Type, from data: Data, maxBytes: Int, invalid: StoreError
  ) throws -> Value {
    guard data.count <= maxBytes else { throw StoreError.tooLarge }
    let decoder = JSONDecoder()
    guard let header = try? decoder.decode(Header.self, from: data) else { throw invalid }
    guard header.version == currentVersion else {
      throw StoreError.unsupportedVersion(header.version)
    }
    guard let decoded = try? decoder.decode(type, from: data) else { throw invalid }
    return decoded
  }
}
