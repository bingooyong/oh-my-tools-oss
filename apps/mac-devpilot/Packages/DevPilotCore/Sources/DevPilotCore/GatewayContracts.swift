import CryptoKit
import Darwin
import Foundation

public enum GatewayLimits {
  public static let maxRequestBytes = 16 * 1_024
  public static let maxFrameBytes = 64 * 1_024
  public static let maxResponseBytes = 16 * 1_024 * 1_024
  public static let maxEvents = 4_096
  public static let idleTimeout: TimeInterval = 30
  public static let sessionTimeout: TimeInterval = 120
  public static let maxSessionTurns = 20
  public static let maxRetryCount = 1
}

public enum GatewayTrustClass: String, Codable, CaseIterable, Hashable, Sendable {
  case unclassified
  case onDevice
  case privateGateway
  case publicCloud
}

public enum GatewayStreamMode: String, Codable, CaseIterable, Hashable, Sendable {
  case disabled
  case enabled
}

public enum GatewayURLPolicyError: Error, Equatable, Sendable {
  case invalidURL
  case unsupportedScheme
  case credentialsInURL
  case queryNotAllowed
  case fragmentNotAllowed
  case encodedHost
  case invalidHost
  case pathTraversal
  case repeatedVersionPath
  case trustClassRequired
  case onDeviceRequiresLoopback
  case privateGatewayRequiresAuthorization
  case publicCloudCannotUsePrivateAddress
  case prohibitedAddress
  case endpointNotBound
  case endpointChanged
  case proxyNotAllowed
  case endpointRevisionChanged
}

public enum EgressEndpointMode: String, Codable, Sendable {
  case openAICompatible, jevSystemOne, companionCloud

  func path(method: String, empty: Bool, baseURL: String) -> String? {
    switch (self, method, empty) {
    case (.openAICompatible, "GET", true): return "/models"
    case (.openAICompatible, "POST", false): return "/chat/completions"
    case (.companionCloud, "POST", false) where baseURL == CompanionCloudContext.baseURL:
      return "/chat/completions"
    case (.jevSystemOne, "POST", false) where JevRegion(rawValue: baseURL) != nil:
      return "/systemone"
    default: return nil
    }
  }
}

public enum JevRegion: String, CaseIterable, Codable, Sendable {
  case globalDefault = "https://api.typesafe.ai/v1"
  case usOnly = "https://api.us.typesafe.ai/v1"

  public func profile(id: UUID, revision: UInt64 = 0) throws -> GatewayProfile {
    try GatewayProfile(id: id, name: "Jev", baseURL: rawValue, modelID: "jev-1.14.0",
      credentialReference: "companion.jev", trustClass: .publicCloud, endpointRevision: revision,
      endpointMode: .jevSystemOne)
  }
}

public struct GatewayProfile: Codable, Equatable, Hashable, Sendable {
  public let id: UUID
  public let name: String
  public let baseURL: String
  public let modelID: String
  public let credentialReference: String
  public let trustClass: GatewayTrustClass
  public let streamMode: GatewayStreamMode
  public let timeoutSeconds: Double
  public let endpointRevision: UInt64
  public let authorizedHosts: Set<String>
  public let authorizedAddresses: Set<String>
  public let endpointMode: EgressEndpointMode

  public init(
    id: UUID = UUID(), name: String, baseURL: String, modelID: String,
    credentialReference: String, trustClass: GatewayTrustClass = .unclassified,
    streamMode: GatewayStreamMode = .disabled,
    timeoutSeconds: Double = GatewayLimits.sessionTimeout,
    endpointRevision: UInt64 = 0, authorizedHosts: Set<String> = [],
    authorizedAddresses: Set<String> = [], endpointMode: EgressEndpointMode = .openAICompatible
  ) throws {
    guard !name.isEmpty, name.utf8.count <= 256, !name.contains("\0") else {
      throw GatewayURLPolicyError.invalidURL
    }
    guard !modelID.isEmpty, modelID.utf8.count <= 256,
      !modelID.unicodeScalars.contains(where: {
        $0.properties.isWhitespace || $0.properties.generalCategory == .control
      }),
      ClipboardSecretScanner.shared.firstMatch(in: modelID) == nil
    else {
      throw GatewayURLPolicyError.invalidURL
    }
    guard !credentialReference.isEmpty, credentialReference.utf8.count <= 256,
      !credentialReference.contains("\0")
    else { throw GatewayURLPolicyError.invalidURL }
    guard timeoutSeconds.isFinite, (0.1...GatewayLimits.sessionTimeout).contains(timeoutSeconds)
    else { throw GatewayURLPolicyError.invalidURL }
    let normalized = try GatewayURLPolicy.normalizedBaseURL(baseURL, trustClass: trustClass)
    guard ClipboardSecretScanner.shared.firstMatch(in: normalized.absoluteString) == nil,
      ClipboardSecretScanner.shared.firstMatch(in: credentialReference) == nil
    else { throw GatewayURLPolicyError.invalidURL }
    if endpointMode == .jevSystemOne {
      guard trustClass == .publicCloud, JevRegion(rawValue: baseURL) != nil,
        streamMode == .disabled, modelID == "jev-1.14.0", credentialReference == "companion.jev"
      else { throw GatewayURLPolicyError.invalidURL }
    }
    if endpointMode == .companionCloud {
      guard trustClass == .publicCloud, baseURL == CompanionCloudContext.baseURL else {
        throw GatewayURLPolicyError.invalidURL
      }
    }
    self.endpointMode = endpointMode
    self.id = id
    self.name = name
    self.baseURL = normalized.absoluteString
    self.modelID = modelID
    self.credentialReference = credentialReference
    self.trustClass = trustClass
    self.streamMode = streamMode
    self.timeoutSeconds = timeoutSeconds
    self.endpointRevision = endpointRevision
    self.authorizedHosts = Set(authorizedHosts.map { $0.lowercased() })
    self.authorizedAddresses = Set(authorizedAddresses.map { $0.lowercased() })
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case id, name, baseURL, modelID, credentialReference, trustClass, streamMode, timeoutSeconds,
      endpointRevision, authorizedHosts, authorizedAddresses, endpointMode
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: StrictCodingKey.self)
    let allowed = Set(CodingKeys.allCases.map(\.rawValue))
    guard container.allKeys.allSatisfy({ allowed.contains($0.stringValue) }) else {
      throw GatewayURLPolicyError.invalidURL
    }
    try self.init(
      id: container.decode(UUID.self, forKey: StrictCodingKey("id")),
      name: container.decode(String.self, forKey: StrictCodingKey("name")),
      baseURL: container.decode(String.self, forKey: StrictCodingKey("baseURL")),
      modelID: container.decode(String.self, forKey: StrictCodingKey("modelID")),
      credentialReference: container.decode(
        String.self, forKey: StrictCodingKey("credentialReference")),
      trustClass: container.decode(GatewayTrustClass.self, forKey: StrictCodingKey("trustClass")),
      streamMode: container.decode(GatewayStreamMode.self, forKey: StrictCodingKey("streamMode")),
      timeoutSeconds: container.decode(Double.self, forKey: StrictCodingKey("timeoutSeconds")),
      endpointRevision: container.decode(UInt64.self, forKey: StrictCodingKey("endpointRevision")),
      authorizedHosts: container.decodeIfPresent(
        Set<String>.self, forKey: StrictCodingKey("authorizedHosts")) ?? [],
      authorizedAddresses: container.decodeIfPresent(
        Set<String>.self, forKey: StrictCodingKey("authorizedAddresses")) ?? [],
      endpointMode: container.decodeIfPresent(EgressEndpointMode.self, forKey: StrictCodingKey("endpointMode")) ?? .openAICompatible
    )
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: StrictCodingKey.self)
    if endpointMode != .openAICompatible {
      try container.encode(endpointMode, forKey: StrictCodingKey("endpointMode"))
    }
    try container.encode(id, forKey: StrictCodingKey("id"))
    try container.encode(name, forKey: StrictCodingKey("name"))
    try container.encode(baseURL, forKey: StrictCodingKey("baseURL"))
    try container.encode(modelID, forKey: StrictCodingKey("modelID"))
    try container.encode(credentialReference, forKey: StrictCodingKey("credentialReference"))
    try container.encode(trustClass, forKey: StrictCodingKey("trustClass"))
    try container.encode(streamMode, forKey: StrictCodingKey("streamMode"))
    try container.encode(timeoutSeconds, forKey: StrictCodingKey("timeoutSeconds"))
    try container.encode(endpointRevision, forKey: StrictCodingKey("endpointRevision"))
    try container.encode(authorizedHosts.sorted(), forKey: StrictCodingKey("authorizedHosts"))
    try container.encode(
      authorizedAddresses.sorted(), forKey: StrictCodingKey("authorizedAddresses"))
  }
}

func gatewayDigest(_ bytes: Data) -> String {
  SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
}

public struct GatewayCredentialKey: Hashable, Sendable {
  public let profileID: UUID
  public let endpointDigest: String
  public let reference: String

  public init(profile: GatewayProfile) {
    profileID = profile.id
    endpointDigest = gatewayDigest(Data(profile.baseURL.utf8))
    reference = profile.credentialReference
  }

  public init(profileID: UUID, endpointDigest: String, reference: String) {
    self.profileID = profileID
    self.endpointDigest = endpointDigest
    self.reference = reference
  }

}

public enum GatewayCredentialError: Error, Equatable, Sendable {
  case missing
  case invalidReference
  case endpointMismatch
  case storageFailure(Int32)
}

public protocol GatewayCredentialStoring: Sendable {
  func credential(for key: GatewayCredentialKey) async throws -> String
}

public actor InMemoryGatewayCredentialStore: GatewayCredentialStoring {
  private var values: [GatewayCredentialKey: String]

  public init(values: [GatewayCredentialKey: String] = [:]) {
    self.values = values
  }

  public func set(_ value: String, for key: GatewayCredentialKey) {
    values[key] = value
  }

  public func removeValue(for key: GatewayCredentialKey) {
    values.removeValue(forKey: key)
  }

  public func credential(for key: GatewayCredentialKey) throws -> String {
    guard !key.reference.isEmpty else { throw GatewayCredentialError.invalidReference }
    guard let value = values[key], !value.isEmpty else { throw GatewayCredentialError.missing }
    return value
  }
}

public typealias FakeGatewayCredentialStore = InMemoryGatewayCredentialStore

public struct GatewayEndpointEvidence: Equatable, Sendable {
  public let baseURL: URL
  public let resolvedAddresses: [String]
  public let connectedAddress: String?
  public let tlsServerName: String?
  public let usedProxy: Bool
  public let endpointRevision: UInt64
  public let addressBindingVerified: Bool
  public let verifiedLocalModelID: String?
  public let forwardingDisabled: Bool

  public init(
    baseURL: URL, resolvedAddresses: [String] = [], connectedAddress: String? = nil,
    tlsServerName: String? = nil, usedProxy: Bool = false, endpointRevision: UInt64,
    addressBindingVerified: Bool = false, verifiedLocalModelID: String? = nil,
    forwardingDisabled: Bool = false
  ) {
    self.baseURL = baseURL
    self.resolvedAddresses = resolvedAddresses
    self.connectedAddress = connectedAddress
    self.tlsServerName = tlsServerName
    self.usedProxy = usedProxy
    self.endpointRevision = endpointRevision
    self.addressBindingVerified = addressBindingVerified
    self.verifiedLocalModelID = verifiedLocalModelID
    self.forwardingDisabled = forwardingDisabled
  }
}

/// inet_pton only accepts literal addresses. In particular, abbreviated IPv4, zone IDs,
/// hostnames, legacy octal and integer representations are never connection evidence.
private enum GatewayAddress: Equatable {
  case loopback, privateNetwork, global, prohibited

  init?(_ text: String) {
    guard !text.contains("\0") else { return nil }
    var v4 = in_addr()
    if inet_pton(AF_INET, text, &v4) == 1 {
      let bytes = withUnsafeBytes(of: v4) { Array($0) }
      let first = bytes[0]
      let second = bytes[1]
      if first == 127 {
        self = .loopback
      } else if first == 0 || first >= 224 || (first == 169 && second == 254)
        || (first == 100 && (64...127).contains(second))
        || (first == 198 && (18...19).contains(second))
        || (first == 192 && second == 0 && bytes[2] == 0)
        || text == "168.63.129.16"
      {
        self = .prohibited
      } else if first == 10 || (first == 192 && second == 168)
        || (first == 172 && (16...31).contains(second))
      {
        self = .privateNetwork
      } else {
        self = .global
      }
      return
    }
    var v6 = in6_addr()
    guard inet_pton(AF_INET6, text, &v6) == 1 else { return nil }
    let bytes = withUnsafeBytes(of: v6) { Array($0) }
    if bytes.dropLast().allSatisfy({ $0 == 0 }), bytes.last == 1 {
      self = .loopback
    } else if bytes.starts(with: [0xfd, 0x00, 0x0e, 0xc2]), bytes[4..<14].allSatisfy({ $0 == 0 }),
      bytes[14] == 0x02, bytes[15] == 0x54
    {
      self = .prohibited
    } else if bytes[0] & 0xfe == 0xfc {
      self = .privateNetwork
    } else if bytes[0] & 0xe0 == 0x20, !bytes.starts(with: [0x20, 0x02]),
      !bytes.starts(with: [0x20, 0x01, 0, 0])
    {
      self = .global
    } else {
      // Includes link-local, IPv4 mapped/compatible, NAT64, unspecified and multicast.
      self = .prohibited
    }
  }
}

public enum GatewayURLPolicy {
  static func isAllowedPrivatePeer(_ address: String) -> Bool {
    let kind = GatewayAddress(address)
    return kind == .privateNetwork || kind == .global
  }

  static func isLoopbackAddress(_ address: String) -> Bool {
    GatewayAddress(address) == .loopback
  }

  public static func validate(_ raw: String) throws -> URL {
    try validate(raw, allowLoopbackHTTP: false)
  }

  public static func validate(_ raw: String, allowLoopbackHTTP: Bool) throws -> URL {
    guard raw.utf8.count <= 2_048, !raw.contains("\0"),
      var parts = URLComponents(string: raw, encodingInvalidCharacters: false)
    else { throw GatewayURLPolicyError.invalidURL }
    let scheme = parts.scheme?.lowercased()
    guard scheme == "https" || (allowLoopbackHTTP && scheme == "http") else {
      throw GatewayURLPolicyError.unsupportedScheme
    }
    let schemePrefixLength = scheme == "http" ? 7 : 8
    guard parts.user == nil, parts.password == nil else {
      throw GatewayURLPolicyError.credentialsInURL
    }
    guard parts.query == nil else { throw GatewayURLPolicyError.queryNotAllowed }
    guard parts.fragment == nil else { throw GatewayURLPolicyError.fragmentNotAllowed }
    guard let encodedHost = parts.percentEncodedHost, !encodedHost.contains("%") else {
      throw GatewayURLPolicyError.encodedHost
    }
    guard let host = parts.url?.host?.lowercased(), !host.isEmpty,
      !raw.dropFirst(schemePrefixLength).prefix(while: { $0 != "/" }).hasSuffix(":"),
      parts.port.map({ (1...65_535).contains($0) }) ?? true
    else { throw GatewayURLPolicyError.invalidHost }
    if let address = GatewayAddress(host) {
      guard address != .prohibited else { throw GatewayURLPolicyError.prohibitedAddress }
      if scheme == "http", address != .loopback {
        throw GatewayURLPolicyError.unsupportedScheme
      }
    } else {
      guard scheme == "https" else { throw GatewayURLPolicyError.unsupportedScheme }
      let labels = host.split(separator: ".", omittingEmptySubsequences: false)
      guard host.utf8.count <= 253, host != "localhost", !host.hasSuffix(".localhost"),
        host != "metadata.google.internal", host != "metadata", host != "instance-data",
        labels.last?.contains(where: { $0.isLetter }) == true,
        labels.allSatisfy({ label in
          (1...63).contains(label.utf8.count) && label.first != "-" && label.last != "-"
            && !label.hasPrefix("0x")
            && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        })
      else { throw GatewayURLPolicyError.invalidHost }
    }
    let encoded = parts.percentEncodedPath.lowercased()
    guard !["%2f", "%5c", "%25"].contains(where: encoded.contains), !parts.path.contains("\\"),
      !parts.path.unicodeScalars.contains(where: { $0.properties.generalCategory == .control })
    else { throw GatewayURLPolicyError.pathTraversal }
    let segments = parts.path.split(separator: "/")
    guard !segments.contains(".."), !segments.contains(".") else {
      throw GatewayURLPolicyError.pathTraversal
    }
    if let version = segments.firstIndex(where: { $0.lowercased() == "v1" }),
      version != segments.count - 1 || segments[version] != "v1"
    {
      throw GatewayURLPolicyError.repeatedVersionPath
    }
    parts.scheme = scheme
    parts.percentEncodedHost = encodedHost.lowercased()
    if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) {
      parts.port = nil
    }
    parts.path = segments.isEmpty ? "" : "/" + segments.joined(separator: "/")
    guard let url = parts.url, url.host?.lowercased() == host else {
      throw GatewayURLPolicyError.invalidURL
    }
    return url
  }

  public static func normalizedBaseURL(_ raw: String, trustClass: GatewayTrustClass) throws -> URL {
    let url = try validate(raw, allowLoopbackHTTP: trustClass == .onDevice)
    guard let host = url.host else { throw GatewayURLPolicyError.invalidHost }
    let address = GatewayAddress(host)
    switch trustClass {
    case .unclassified: throw GatewayURLPolicyError.trustClassRequired
    case .onDevice:
      guard address == .loopback else {
        throw GatewayURLPolicyError.onDeviceRequiresLoopback
      }
    case .privateGateway:
      guard url.scheme?.lowercased() == "https" else {
        throw GatewayURLPolicyError.unsupportedScheme
      }
      guard address != .loopback else {
        throw GatewayURLPolicyError.privateGatewayRequiresAuthorization
      }
    case .publicCloud:
      guard url.scheme?.lowercased() == "https" else {
        throw GatewayURLPolicyError.unsupportedScheme
      }
      guard address == nil || address == .global else {
        throw GatewayURLPolicyError.publicCloudCannotUsePrivateAddress
      }
    }
    let normalized = url.lastPathComponent == "v1" ? url : url.appendingPathComponent("v1")
    guard normalized.absoluteString.utf8.count <= 2_048 else {
      throw GatewayURLPolicyError.invalidURL
    }
    return normalized
  }
}

public enum GatewayConnectionPolicy {
  /// The companion exception is bound to its dedicated mode, exact endpoint and sole origin.
  /// It grants no authority to local context, mixed provenance or other gateway calls.
  static func validateOrigins(profile: GatewayProfile, origins: Set<ActionOrigin>) throws {
    guard !origins.isEmpty else { throw EgressGateError.emptyOrigin }
    guard !origins.contains(where: \.localOnly) else {
      throw EgressGateError.fileSearchOriginBlocked
    }
    if profile.endpointMode == .companionCloud || origins.contains(.companionCloudContext) {
      guard profile.endpointMode == .companionCloud, profile.trustClass == .publicCloud,
        profile.baseURL == CompanionCloudContext.baseURL, origins == [.companionCloudContext]
      else { throw EgressGateError.strictDataRequiresOnDevice }
    } else if profile.trustClass != .onDevice && origins != [.userLiteral] {
      throw EgressGateError.strictDataRequiresOnDevice
    }
  }

  public static func validate(
    profile: GatewayProfile, evidence: GatewayEndpointEvidence, origins: Set<ActionOrigin>
  ) throws {
    try validateOrigins(profile: profile, origins: origins)
    if origins != [.companionCloudContext],
      origins.contains(where: { $0.sensitiveClass == .strict }) {
      guard profile.trustClass == .onDevice, evidence.verifiedLocalModelID == profile.modelID,
        evidence.forwardingDisabled, !profile.modelID.lowercased().contains(":cloud")
      else { throw EgressGateError.strictDataRequiresOnDevice }
    }
    guard evidence.baseURL.absoluteString == profile.baseURL,
      let host = evidence.baseURL.host?.lowercased()
    else { throw GatewayURLPolicyError.endpointChanged }
    guard evidence.endpointRevision == profile.endpointRevision else {
      throw GatewayURLPolicyError.endpointRevisionChanged
    }
    guard !evidence.usedProxy else { throw GatewayURLPolicyError.proxyNotAllowed }
    let scheme = evidence.baseURL.scheme?.lowercased()
    let isLoopbackHTTP = scheme == "http" && profile.trustClass == .onDevice
    guard scheme == "https" || isLoopbackHTTP else {
      throw GatewayURLPolicyError.unsupportedScheme
    }
    guard evidence.addressBindingVerified, let connected = evidence.connectedAddress?.lowercased(),
      !evidence.resolvedAddresses.isEmpty
    else { throw GatewayURLPolicyError.endpointNotBound }
    if isLoopbackHTTP {
      guard evidence.tlsServerName == nil else {
        throw GatewayURLPolicyError.endpointNotBound
      }
    } else {
      guard evidence.tlsServerName?.lowercased() == host else {
        throw GatewayURLPolicyError.endpointNotBound
      }
    }
    let addresses = Set(evidence.resolvedAddresses.map { $0.lowercased() })
    guard addresses.contains(connected), GatewayAddress(host) == nil || addresses == Set([host])
    else {
      throw GatewayURLPolicyError.endpointChanged
    }
    for address in addresses {
      guard let kind = GatewayAddress(address), kind != .prohibited else {
        throw GatewayURLPolicyError.prohibitedAddress
      }
      switch profile.trustClass {
      case .unclassified: throw GatewayURLPolicyError.trustClassRequired
      case .onDevice:
        guard kind == .loopback else { throw GatewayURLPolicyError.onDeviceRequiresLoopback }
      case .privateGateway:
        guard kind != .loopback, profile.authorizedHosts.contains(host),
          profile.authorizedAddresses.contains(address)
        else { throw GatewayURLPolicyError.privateGatewayRequiresAuthorization }
      case .publicCloud:
        guard kind == .global else {
          throw GatewayURLPolicyError.publicCloudCannotUsePrivateAddress
        }
      }
    }
  }
}

public struct GatewayRequestApproval: Equatable, Sendable {
  public let profileID: UUID
  public let endpointRevision: UInt64
  public let method: String
  public let url: URL
  public let modelID: String
  public let bodyDigest: String
  public let origins: Set<ActionOrigin>
  public let nonce: UUID

  fileprivate init(
    profile: GatewayProfile, method: String, url: URL, body: Data, origins: Set<ActionOrigin>
  ) {
    profileID = profile.id
    endpointRevision = profile.endpointRevision
    self.method = method
    self.url = url
    modelID = profile.modelID
    bodyDigest = gatewayDigest(body)
    self.origins = origins
    nonce = UUID()
  }
}

public enum EgressGateError: Error, Equatable, Sendable {
  case busy, requestTooLarge, fileSearchOriginBlocked, strictDataRequiresOnDevice
  case staleApproval, invalidMethod, emptyOrigin, bodyChanged, endpointChanged, sensitivePayload
}

public struct EgressLease: Equatable, Sendable {
  public let approval: GatewayRequestApproval
  fileprivate init(approval: GatewayRequestApproval) { self.approval = approval }
}

/// The slot is held through the last response byte. Consuming approval invalidates its
/// nonce, independently of releasing the slot, so a second request cannot race the first.
public actor EgressGate {
  public static let shared = EgressGate()

  private struct Flight {
    let lease: EgressLease
    let profile: GatewayProfile
    var originalBody: Data?
  }

  private var flight: Flight?

  public init() {}

  public func acquire(
    profile: GatewayProfile, url: URL, method: String, body: Data, origins: Set<ActionOrigin>
  ) throws -> EgressLease {
    guard flight == nil else { throw EgressGateError.busy }
    try GatewayConnectionPolicy.validateOrigins(profile: profile, origins: origins)
    guard body.count <= GatewayLimits.maxRequestBytes else { throw EgressGateError.requestTooLarge }
    guard let path = profile.endpointMode.path(
      method: method, empty: body.isEmpty, baseURL: profile.baseURL)
    else { throw EgressGateError.invalidMethod }
    guard url.absoluteString == profile.baseURL + path else {
      throw EgressGateError.endpointChanged
    }
    guard let text = String(data: body, encoding: .utf8),
      ClipboardSecretScanner.shared.firstMatch(in: text) == nil
    else { throw EgressGateError.sensitivePayload }
    if profile.endpointMode == .companionCloud {
      guard CompanionCloudContext.validBody(body, model: profile.modelID) else {
        throw EgressGateError.sensitivePayload
      }
    }
    let approval = GatewayRequestApproval(
      profile: profile, method: method, url: url, body: body, origins: origins)
    let lease = EgressLease(approval: approval)
    flight = Flight(lease: lease, profile: profile, originalBody: body)
    return lease
  }

  public func consume(
    _ lease: EgressLease, profile: GatewayProfile, url: URL, method: String, body: Data,
    origins: Set<ActionOrigin>
  ) throws -> Data {
    guard let flight, flight.lease == lease, let originalBody = flight.originalBody else {
      throw EgressGateError.staleApproval
    }
    self.flight?.originalBody = nil
    let approval = flight.lease.approval
    guard flight.profile == profile, approval.method == method, approval.url == url,
      approval.origins == origins
    else { throw EgressGateError.staleApproval }
    guard originalBody == body, gatewayDigest(body) == approval.bodyDigest else {
      throw EgressGateError.bodyChanged
    }
    return originalBody
  }

  public func release(_ lease: EgressLease) {
    guard flight?.lease == lease else { return }
    flight = nil
  }

  public func isBusy() -> Bool { flight != nil }
}
