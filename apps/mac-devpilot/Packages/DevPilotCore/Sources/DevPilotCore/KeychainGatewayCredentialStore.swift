import Foundation
import Security

/// The production credential store. The endpoint digest is part of the account name so a
/// credential cannot be reused after a profile's normalized base URL changes.
public final class KeychainGatewayCredentialStore: GatewayCredentialStoring {
  public static let defaultService = "com.bingooyong.MacDevPilot.gateway-credential"

  private let service: String
  private let accessGroup: String?

  public init(
    service: String = KeychainGatewayCredentialStore.defaultService, accessGroup: String? = nil
  ) {
    self.service = service
    self.accessGroup = accessGroup
  }

  /// Read metadata only. The secret is requested later, when the user actually sends.
  public func contains(_ key: GatewayCredentialKey) -> Bool {
    guard var query = try? query(for: key) else { return false }
    query[kSecMatchLimit] = kSecMatchLimitOne
    query[kSecReturnAttributes] = true
    var item: CFTypeRef?
    return SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess
  }

  public func credential(for key: GatewayCredentialKey) async throws -> String {
    var query = try query(for: key)
    query[kSecReturnData] = true
    query[kSecMatchLimit] = kSecMatchLimitOne
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    guard status != errSecItemNotFound else { throw GatewayCredentialError.missing }
    guard status == errSecSuccess, let data = item as? Data,
      let value = String(data: data, encoding: .utf8), !value.isEmpty
    else { throw GatewayCredentialError.storageFailure(status) }
    return value
  }

  public func set(_ value: String, for key: GatewayCredentialKey) throws {
    guard !value.isEmpty, value.utf8.count <= 16 * 1_024,
      value.utf8.allSatisfy({ (33...126).contains($0) })
    else {
      throw GatewayCredentialError.invalidReference
    }
    let query = try query(for: key)
    var attributes = [CFString: Any](minimumCapacity: 1)
    attributes[kSecValueData] = Data(value.utf8)
    let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    if updateStatus == errSecSuccess { return }
    guard updateStatus == errSecItemNotFound else {
      throw GatewayCredentialError.storageFailure(updateStatus)
    }
    var addQuery = query
    addQuery[kSecValueData] = Data(value.utf8)
    addQuery[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
    guard addStatus == errSecSuccess else { throw GatewayCredentialError.storageFailure(addStatus) }
  }

  public func removeValue(for key: GatewayCredentialKey) throws {
    let status = SecItemDelete(try query(for: key) as CFDictionary)
    guard status == errSecSuccess || status == errSecItemNotFound else {
      throw GatewayCredentialError.storageFailure(status)
    }
  }

  private func query(for key: GatewayCredentialKey) throws -> [CFString: Any] {
    guard !key.reference.isEmpty, key.reference.utf8.count <= 256,
      key.endpointDigest.count == 64,
      key.endpointDigest.allSatisfy({ $0.isHexDigit })
    else {
      throw GatewayCredentialError.invalidReference
    }
    var query: [CFString: Any] = [
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: service,
      kSecAttrAccount: account(for: key),
      kSecAttrSynchronizable: false,
    ]
    if let accessGroup { query[kSecAttrAccessGroup] = accessGroup }
    return query
  }

  private func account(for key: GatewayCredentialKey) -> String {
    "\(key.profileID.uuidString.lowercased()).\(key.endpointDigest.lowercased()).\(key.reference)"
  }
}
