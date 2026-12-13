import CryptoKit
import Darwin
import Foundation

// MARK: - Registry Source & Policy

public enum PetRegistryKind: String, Codable, Equatable, Sendable, CaseIterable {
  case awesomeCodexPet
  case petdex
  case customJSON
}

public struct PetRegistrySource: Codable, Equatable, Identifiable, Sendable {
  public var id: String
  public var name: String
  public var subtitle: String
  public var catalogURLString: String
  public var kind: PetRegistryKind
  public var allowedAssetHosts: [String]
  public var isBuiltIn: Bool
  public var enabled: Bool

  public init(
    id: String,
    name: String,
    subtitle: String = "",
    catalogURLString: String,
    kind: PetRegistryKind,
    allowedAssetHosts: [String] = [],
    isBuiltIn: Bool = false,
    enabled: Bool = true
  ) {
    self.id = id
    self.name = name
    self.subtitle = subtitle
    self.catalogURLString = catalogURLString
    self.kind = kind
    self.allowedAssetHosts = allowedAssetHosts
    self.isBuiltIn = isBuiltIn
    self.enabled = enabled
  }

  public var catalogURL: URL? {
    URL(string: catalogURLString)
  }

  public static let awesomeCodexPet = PetRegistrySource(
    id: "awesome-codex-pet",
    name: "Awesome Codex Pet",
    subtitle: "中英双语精选 · 380+ 社区角色（codexpet.top）",
    catalogURLString: "https://raw.githubusercontent.com/legeling/awesome-codex-pet/main/pets.json",
    kind: .awesomeCodexPet,
    allowedAssetHosts: ["raw.githubusercontent.com", "codexpet.top"],
    isBuiltIn: true,
    enabled: true
  )

  public static let petdex = PetRegistrySource(
    id: "petdex",
    name: "Petdex 社区市场",
    subtitle: "全球开源宠物库 · 5,400+ 角色与生物（petdex.dev）",
    catalogURLString: "https://assets.petdex.dev/manifests/petdex-v1.json",
    kind: .petdex,
    allowedAssetHosts: ["assets.petdex.dev", "petdex.dev"],
    isBuiltIn: true,
    enabled: true
  )

  public static let builtInSources: [PetRegistrySource] = [
    .awesomeCodexPet,
    .petdex,
  ]
}

// MARK: - Fail-Closed URL & Peer IP Policy (PET-MKT-C1)

public enum PetMarketURLError: Error, Equatable, Sendable {
  case invalidURL
  case insecureScheme
  case forbiddenUserinfo
  case forbiddenHost
  case hostNotAllowed
  case nonPublicPeerAddress
  case missingPeerMetrics
  case tooManyRedirects
}

/// Pure, deterministic SSRF and host-allowlist policy for pet market catalogs and assets.
/// Never touches the network itself so `DevPilotPetCore` stays 100% zero-network.
public enum PetMarketURLPolicy {
  public static let maxRedirects = 2
  public static let maxCatalogBytes = 6 * 1024 * 1024
  public static let maxSpritesheetBytes = 12 * 1024 * 1024
  public static let maxPreviewBytes = 1 * 1024 * 1024
  public static let maxPetJSONBytes = 64 * 1024

  /// Validates an outbound market URL against HTTPS, userinfo, local/IP-literal, and host-allowlist rules.
  public static func validateURL(
    _ url: URL,
    allowedHosts: [String]
  ) throws -> URL {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      throw PetMarketURLError.invalidURL
    }
    guard components.scheme?.lowercased() == "https" else {
      throw PetMarketURLError.insecureScheme
    }
    if components.user != nil || components.password != nil {
      throw PetMarketURLError.forbiddenUserinfo
    }
    guard let rawHost = components.host?.trimmingCharacters(in: .whitespacesAndNewlines),
      !rawHost.isEmpty
    else {
      throw PetMarketURLError.forbiddenHost
    }
    let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    guard isSafePublicHostname(host) else {
      throw PetMarketURLError.forbiddenHost
    }
    let normalizedAllowlist = Set(
      allowedHosts.map {
        $0.trimmingCharacters(in: .whitespacesAndNewlines)
          .lowercased()
          .trimmingCharacters(in: CharacterSet(charactersIn: "."))
      }.filter { !$0.isEmpty }
    )
    if !normalizedAllowlist.isEmpty {
      guard normalizedAllowlist.contains(host) else {
        throw PetMarketURLError.hostNotAllowed
      }
    }
    return url
  }

  /// Validates a custom tap URL submitted by the user and returns its canonical host policy.
  public static func validateCustomTapURL(_ raw: String) throws -> (url: URL, host: String) {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let url = URL(string: trimmed) else {
      throw PetMarketURLError.invalidURL
    }
    let validated = try validateURL(url, allowedHosts: [])
    guard let host = validated.host?.lowercased() else {
      throw PetMarketURLError.forbiddenHost
    }
    return (validated, host)
  }

  /// Rejects localhost, single-label intranet names, `.local`/`.internal`/`.home.arpa`, and IP literals.
  public static func isSafePublicHostname(_ rawHost: String) -> Bool {
    let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    guard !host.isEmpty, host.count <= 253 else { return false }
    if host == "localhost"
      || host.hasSuffix(".localhost")
      || host.hasSuffix(".local")
      || host.hasSuffix(".internal")
      || host.hasSuffix(".localdomain")
      || host.hasSuffix(".home.arpa")
    {
      return false
    }
    if !host.contains(".") {
      return false
    }
    if host.contains(":") || host.hasPrefix("[") || host.hasSuffix("]") {
      return false
    }
    // Reject IPv4 literals and integer/hex/octal dotted IPv4 forms.
    if parseIPv4Bytes(host) != nil {
      return false
    }
    let labels = host.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count >= 2 else { return false }
    if labels.allSatisfy({ label in
      !label.isEmpty
        && (label.allSatisfy(\.isNumber)
          || (label.hasPrefix("0x") && label.dropFirst(2).allSatisfy(\.isHexDigit)))
    }) {
      return false
    }
    for label in labels {
      guard !label.isEmpty, label.count <= 63 else { return false }
      guard !label.hasPrefix("-"), !label.hasSuffix("-") else { return false }
      guard label.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else {
        return false
      }
    }
    return true
  }

  /// Fail-closed check for a connected peer IP address from transport transaction metrics.
  /// Rejects loopback, RFC1918 private, CGNAT, link-local, multicast, unspecified, ULA, and IPv4-mapped private IPv6.
  public static func isPublicIPAddress(_ rawAddress: String) -> Bool {
    var trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
    if let percent = trimmed.firstIndex(of: "%") {
      trimmed = String(trimmed[..<percent])
    }
    if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
      trimmed = String(trimmed.dropFirst().dropLast())
    }
    guard !trimmed.isEmpty else { return false }

    if let ipv4 = parseIPv4Bytes(trimmed) {
      return isPublicIPv4(ipv4)
    }

    var addr6 = in6_addr()
    if inet_pton(AF_INET6, trimmed, &addr6) == 1 {
      let bytes = withUnsafeBytes(of: &addr6) { Array($0) }
      guard bytes.count == 16 else { return false }
      // Unspecified ::
      if bytes.allSatisfy({ $0 == 0 }) { return false }
      // Loopback ::1
      if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return false }
      // IPv4-mapped ::ffff:a.b.c.d
      if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {
        return isPublicIPv4((bytes[12], bytes[13], bytes[14], bytes[15]))
      }
      // NAT64 well-known prefix 64:ff9b::/96
      if bytes[0] == 0x00 && bytes[1] == 0x64 && bytes[2] == 0xFF && bytes[3] == 0x9B
        && bytes[4..<12].allSatisfy({ $0 == 0 })
      {
        return isPublicIPv4((bytes[12], bytes[13], bytes[14], bytes[15]))
      }
      // Unique local fc00::/7
      if (bytes[0] & 0xFE) == 0xFC { return false }
      // Link-local fe80::/10
      if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return false }
      // Multicast ff00::/8
      if bytes[0] == 0xFF { return false }
      // Documentation 2001:db8::/32
      if bytes[0] == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0D && bytes[3] == 0xB8 {
        return false
      }
      return true
    }

    return false
  }

  private static func parseIPv4Bytes(_ text: String) -> (UInt8, UInt8, UInt8, UInt8)? {
    var addr4 = in_addr()
    guard inet_pton(AF_INET, text, &addr4) == 1 else { return nil }
    let bytes = withUnsafeBytes(of: &addr4) { Array($0) }
    guard bytes.count == 4 else { return nil }
    return (bytes[0], bytes[1], bytes[2], bytes[3])
  }

  private static func isPublicIPv4(_ b: (UInt8, UInt8, UInt8, UInt8)) -> Bool {
    switch b.0 {
    case 0: return false  // 0.0.0.0/8
    case 10: return false  // 10.0.0.0/8
    case 100 where (b.1 & 0xC0) == 64: return false  // 100.64.0.0/10 CGNAT
    case 127: return false  // 127.0.0.0/8 loopback
    case 169 where b.1 == 254: return false  // 169.254.0.0/16 link-local
    case 172 where (16...31).contains(b.1): return false  // 172.16.0.0/12
    case 192 where b.1 == 0 && b.2 == 0: return false  // 192.0.0.0/24
    case 192 where b.1 == 0 && b.2 == 2: return false  // TEST-NET-1
    case 192 where b.1 == 168: return false  // 192.168.0.0/16
    case 198 where b.1 == 18 || b.1 == 19: return false  // benchmark
    case 198 where b.1 == 51 && b.2 == 100: return false  // TEST-NET-2
    case 203 where b.1 == 0 && b.2 == 113: return false  // TEST-NET-3
    case 224...255: return false  // multicast & reserved
    default: return true
    }
  }
}

// MARK: - Catalog Models & Parser (PET-MKT-V3 / V5)

public struct PetMarketEntry: Codable, Equatable, Identifiable, Sendable {
  /// Stable canonical pack ID that will be written to `pet.json` when installed (e.g. `codex.<slug>`).
  public let id: String
  public let sourceID: String
  public let slug: String
  public let displayName: String
  public let localizedZh: String?
  public let localizedEn: String?
  public let author: String
  public let license: String
  public let category: String
  public let summary: String
  public let spriteVersion: Int
  public let spritesheetURLString: String
  public let petJsonURLString: String?
  public let previewURLString: String?

  public init(
    id: String,
    sourceID: String,
    slug: String,
    displayName: String,
    localizedZh: String? = nil,
    localizedEn: String? = nil,
    author: String,
    license: String,
    category: String,
    summary: String = "",
    spriteVersion: Int = 1,
    spritesheetURLString: String,
    petJsonURLString: String? = nil,
    previewURLString: String? = nil
  ) {
    self.id = id
    self.sourceID = sourceID
    self.slug = slug
    self.displayName = displayName
    self.localizedZh = localizedZh
    self.localizedEn = localizedEn
    self.author = author
    self.license = license
    self.category = category
    self.summary = summary
    self.spriteVersion = spriteVersion
    self.spritesheetURLString = spritesheetURLString
    self.petJsonURLString = petJsonURLString
    self.previewURLString = previewURLString
  }

  public var spritesheetURL: URL? { URL(string: spritesheetURLString) }
  public var petJsonURL: URL? { petJsonURLString.flatMap(URL.init(string:)) }
  public var previewURL: URL? { previewURLString.flatMap(URL.init(string:)) }

  public var searchableText: String {
    [displayName, localizedZh ?? "", localizedEn ?? "", slug, author, category, summary]
      .joined(separator: " ")
      .lowercased()
  }
}

public struct PetMarketPage: Equatable, Sendable {
  public let items: [PetMarketEntry]
  public let totalMatches: Int
  public let page: Int
  public let totalPages: Int
  public let categories: [String]

  public init(
    items: [PetMarketEntry],
    totalMatches: Int,
    page: Int,
    totalPages: Int,
    categories: [String]
  ) {
    self.items = items
    self.totalMatches = totalMatches
    self.page = page
    self.totalPages = totalPages
    self.categories = categories
  }
}

public enum PetMarketQuery {
  public static let defaultPageSize = 24

  public static func filterAndPaginate(
    entries: [PetMarketEntry],
    searchText: String,
    category: String?,
    page: Int,
    pageSize: Int = defaultPageSize
  ) -> PetMarketPage {
    let safePageSize = max(1, min(60, pageSize))
    var categoryCounts: [String: Int] = [:]
    for entry in entries where !entry.category.isEmpty {
      categoryCounts[entry.category, default: 0] += 1
    }
    let categories = categoryCounts.keys.sorted { lhs, rhs in
      let lc = categoryCounts[lhs, default: 0]
      let rc = categoryCounts[rhs, default: 0]
      if lc != rc { return lc > rc }
      return lhs < rhs
    }

    let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let tokens = trimmedQuery.split(whereSeparator: \.isWhitespace).map(String.init)

    let filtered = entries.filter { entry in
      if let category, !category.isEmpty, entry.category != category {
        return false
      }
      guard !tokens.isEmpty else { return true }
      let haystack = entry.searchableText
      return tokens.allSatisfy { haystack.contains($0) }
    }

    let totalMatches = filtered.count
    let totalPages = max(1, (totalMatches + safePageSize - 1) / safePageSize)
    let clampedPage = min(max(0, page), totalPages - 1)
    let start = clampedPage * safePageSize
    let end = min(totalMatches, start + safePageSize)
    let slice = start < end ? Array(filtered[start..<end]) : []
    return PetMarketPage(
      items: slice,
      totalMatches: totalMatches,
      page: clampedPage,
      totalPages: totalPages,
      categories: categories
    )
  }
}

public enum PetMarketCatalogParseError: Error, Equatable, Sendable {
  case payloadTooLarge
  case unsupportedSchema
}

/// Parses Awesome Codex Pet (`pets.json`), Petdex (`petdex-v1.json`), and custom HTTPS registries
/// into sanitized, URL-policy-validated `PetMarketEntry` items.
public enum PetMarketCatalogParser {
  public static let maxEntriesPerSource = 10_000

  public static func parse(
    data: Data,
    source: PetRegistrySource
  ) throws -> [PetMarketEntry] {
    guard data.count <= PetMarketURLPolicy.maxCatalogBytes else {
      throw PetMarketCatalogParseError.payloadTooLarge
    }

    let allowedHosts = resolvedAllowedHosts(for: source)
    let decoder = JSONDecoder()

    // 1. Awesome Codex Pet JSON array
    if let rawArray = try? decoder.decode([AwesomeCodexPetRaw].self, from: data), !rawArray.isEmpty {
      return rawArray.prefix(maxEntriesPerSource).compactMap { raw in
        makeAwesomeEntry(raw, source: source, allowedHosts: allowedHosts)
      }
    }

    // 2. Petdex `{ generatedAt, total, pets: [...] }` or custom `{ schemaVersion, pets: [...] }`
    if let envelope = try? decoder.decode(PetdexEnvelopeRaw.self, from: data) {
      return envelope.pets.prefix(maxEntriesPerSource).compactMap { raw in
        makePetdexOrCustomEntry(raw, source: source, allowedHosts: allowedHosts)
      }
    }

    throw PetMarketCatalogParseError.unsupportedSchema
  }

  /// Derives a safe, collision-resistant pack ID (`codex.<slug>`) matching `^[a-z0-9][a-z0-9._-]{2,63}$`.
  /// Never collides with `devpilot.*` built-in IDs.
  public static func canonicalPackID(sourceID: String, slug: String) -> String {
    let prefix = sourceID == PetRegistrySource.awesomeCodexPet.id
      ? "codex."
      : (sourceID == PetRegistrySource.petdex.id ? "petdex." : "mkt.")

    let lowered = slug.lowercased()
    var cleaned = ""
    cleaned.reserveCapacity(min(lowered.count, 56))
    var modified = false
    for scalar in lowered.unicodeScalars {
      if (scalar.value >= 0x61 && scalar.value <= 0x7A)
        || (scalar.value >= 0x30 && scalar.value <= 0x39)
        || scalar == "-" || scalar == "_" || scalar == "."
      {
        cleaned.unicodeScalars.append(scalar)
      } else {
        cleaned.append("-")
        modified = true
      }
    }
    cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
    if cleaned.isEmpty {
      cleaned = "pet"
      modified = true
    }

    let digest = SHA256.hash(data: Data("\(sourceID):\(slug)".utf8))
    let shortHash = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    let maxCoreLength = 63 - prefix.count
    if !modified && cleaned.count <= maxCoreLength && (prefix.count + cleaned.count) >= 3 {
      return prefix + cleaned
    }
    let truncated = String(cleaned.prefix(max(1, maxCoreLength - 9)))
    return "\(prefix)\(truncated)-\(shortHash)"
  }

  public static func resolvedAllowedHosts(for source: PetRegistrySource) -> [String] {
    if !source.allowedAssetHosts.isEmpty {
      return source.allowedAssetHosts
    }
    if let host = source.catalogURL?.host?.lowercased() {
      return [host]
    }
    return []
  }

  private static func isValidSlug(_ slug: String) -> Bool {
    guard !slug.isEmpty, slug.count <= 96 else { return false }
    guard !slug.contains(".."), !slug.contains("/"), !slug.contains("\\") else { return false }
    return slug.range(of: "^[A-Za-z0-9][A-Za-z0-9._-]{0,95}$", options: .regularExpression) != nil
  }

  private static func makeAwesomeEntry(
    _ raw: AwesomeCodexPetRaw,
    source: PetRegistrySource,
    allowedHosts: [String]
  ) -> PetMarketEntry? {
    guard isValidSlug(raw.slug) else { return nil }
    let zh = raw.localized_names?["zh"].map { PetBubbleCatalog.sanitizeDisplayLabel($0, maxLength: 32) }
      .flatMap { $0.isEmpty ? nil : $0 }
    let en = raw.localized_names?["en"].map { PetBubbleCatalog.sanitizeDisplayLabel($0, maxLength: 32) }
      .flatMap { $0.isEmpty ? nil : $0 }
    let fallbackName = PetBubbleCatalog.sanitizeDisplayLabel(raw.name, maxLength: 40)
    let displayName: String
    if let zh, let en, zh.lowercased() != en.lowercased() {
      displayName = "\(zh) · \(en)"
    } else {
      displayName = zh ?? en ?? fallbackName
    }
    guard !displayName.isEmpty else { return nil }

    let spritesheetURLString: String
    if let custom = raw.spritesheetUrl, !custom.isEmpty {
      spritesheetURLString = custom
    } else {
      let base = source.catalogURLString.hasSuffix("/pets.json")
        ? String(source.catalogURLString.dropLast("/pets.json".count))
        : "https://raw.githubusercontent.com/legeling/awesome-codex-pet/main"
      spritesheetURLString = "\(base)/pets/\(raw.slug)/spritesheet.webp"
    }
    guard let spritesheetURL = URL(string: spritesheetURLString),
      (try? PetMarketURLPolicy.validateURL(spritesheetURL, allowedHosts: allowedHosts)) != nil
    else { return nil }

    let petJsonString: String?
    if let customJson = raw.petJsonUrl, !customJson.isEmpty,
      let url = URL(string: customJson),
      (try? PetMarketURLPolicy.validateURL(url, allowedHosts: allowedHosts)) != nil
    {
      petJsonString = customJson
    } else {
      let base = source.catalogURLString.hasSuffix("/pets.json")
        ? String(source.catalogURLString.dropLast("/pets.json".count))
        : "https://raw.githubusercontent.com/legeling/awesome-codex-pet/main"
      let candidate = "\(base)/pets/\(raw.slug)/pet.json"
      if let url = URL(string: candidate),
        (try? PetMarketURLPolicy.validateURL(url, allowedHosts: allowedHosts)) != nil
      {
        petJsonString = candidate
      } else {
        petJsonString = nil
      }
    }

    var previewString: String?
    if let explicit = raw.previewUrl, let url = URL(string: explicit),
      (try? PetMarketURLPolicy.validateURL(url, allowedHosts: allowedHosts)) != nil
    {
      previewString = explicit
    } else if source.id == PetRegistrySource.awesomeCodexPet.id {
      let candidate = "https://codexpet.top/assets/previews/\(raw.slug)/webp/idle.webp"
      if let url = URL(string: candidate),
        (try? PetMarketURLPolicy.validateURL(url, allowedHosts: allowedHosts)) != nil
      {
        previewString = candidate
      }
    }

    let author = PetBubbleCatalog.sanitizeDisplayLabel(raw.author ?? "Community", maxLength: 32)
    let license = PetBubbleCatalog.sanitizeDisplayLabel(raw.license ?? "CC BY-NC 4.0", maxLength: 40)
    let category = localizeCategory(raw.primary_category ?? "Others")
    let summary = PetBubbleCatalog.sanitizeDisplayLabel(raw.description ?? "", maxLength: 96)
    let version = (raw.spriteVersionNumber == 2) ? 2 : 1

    return PetMarketEntry(
      id: canonicalPackID(sourceID: source.id, slug: raw.slug),
      sourceID: source.id,
      slug: raw.slug,
      displayName: displayName,
      localizedZh: zh,
      localizedEn: en,
      author: author.isEmpty ? "Community" : author,
      license: license.isEmpty ? "Community" : license,
      category: category,
      summary: summary,
      spriteVersion: version,
      spritesheetURLString: spritesheetURLString,
      petJsonURLString: petJsonString,
      previewURLString: previewString
    )
  }

  private static func makePetdexOrCustomEntry(
    _ raw: PetdexPetRaw,
    source: PetRegistrySource,
    allowedHosts: [String]
  ) -> PetMarketEntry? {
    guard isValidSlug(raw.slug) else { return nil }
    let name = PetBubbleCatalog.sanitizeDisplayLabel(raw.displayName ?? raw.name ?? raw.slug, maxLength: 40)
    guard !name.isEmpty else { return nil }
    guard let spritesURL = URL(string: raw.spritesheetUrl),
      (try? PetMarketURLPolicy.validateURL(spritesURL, allowedHosts: allowedHosts)) != nil
    else { return nil }

    let petJsonURL: String? = raw.petJsonUrl.flatMap { candidate in
      guard let url = URL(string: candidate),
        (try? PetMarketURLPolicy.validateURL(url, allowedHosts: allowedHosts)) != nil
      else { return nil }
      return candidate
    }
    let previewURL: String? = raw.previewUrl.flatMap { candidate in
      guard let url = URL(string: candidate),
        (try? PetMarketURLPolicy.validateURL(url, allowedHosts: allowedHosts)) != nil
      else { return nil }
      return candidate
    }

    let author = PetBubbleCatalog.sanitizeDisplayLabel(
      raw.submittedBy ?? raw.author ?? "Petdex Community", maxLength: 32)
    let license = PetBubbleCatalog.sanitizeDisplayLabel(raw.license ?? "Community", maxLength: 40)
    let category = localizeCategory(raw.category ?? raw.kind ?? "character")
    let summary = PetBubbleCatalog.sanitizeDisplayLabel(raw.description ?? "", maxLength: 96)
    let version = (raw.spriteVersionNumber == 2) ? 2 : 1

    return PetMarketEntry(
      id: canonicalPackID(sourceID: source.id, slug: raw.slug),
      sourceID: source.id,
      slug: raw.slug,
      displayName: name,
      localizedZh: nil,
      localizedEn: nil,
      author: author.isEmpty ? "Community" : author,
      license: license.isEmpty ? "Community" : license,
      category: category,
      summary: summary,
      spriteVersion: version,
      spritesheetURLString: raw.spritesheetUrl,
      petJsonURLString: petJsonURL,
      previewURLString: previewURL
    )
  }

  public static func localizeCategory(_ raw: String) -> String {
    switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
    case "game characters": return "游戏角色"
    case "anime characters": return "动漫角色"
    case "animals": return "萌宠动物"
    case "mascots": return "吉祥物"
    case "robots": return "机器人"
    case "original characters": return "原创角色"
    case "fantasy creatures", "creature": return "奇幻生物"
    case "memes": return "梗图趣味"
    case "human avatars", "character": return "人物角色"
    case "objects & props", "object": return "物件道具"
    case "others", "other": return "其他"
    default:
      let clean = PetBubbleCatalog.sanitizeDisplayLabel(raw, maxLength: 24)
      return clean.isEmpty ? "其他" : clean
    }
  }
}

private struct AwesomeCodexPetRaw: Decodable {
  let slug: String
  let name: String
  let localized_names: [String: String]?
  let author: String?
  let primary_category: String?
  let license: String?
  let description: String?
  let spriteVersionNumber: Int?
  let spritesheetUrl: String?
  let petJsonUrl: String?
  let previewUrl: String?
}

private struct PetdexEnvelopeRaw: Decodable {
  let pets: [PetdexPetRaw]
}

private struct PetdexPetRaw: Decodable {
  let slug: String
  let displayName: String?
  let name: String?
  let kind: String?
  let category: String?
  let submittedBy: String?
  let author: String?
  let license: String?
  let description: String?
  let spritesheetUrl: String
  let petJsonUrl: String?
  let previewUrl: String?
  let spriteVersionNumber: Int?
}

// MARK: - Custom Registry Tap Store & Disk Cache

public final class PetMarketRegistryStore: @unchecked Sendable {
  public static let defaultKey = "devpilot.pet.registries.v1"
  public static let maxCustomSources = 12
  public static let maxPayloadBytes = 32_768

  private struct Envelope: Codable {
    var schemaVersion: Int
    var customSources: [PetRegistrySource]
    var disabledBuiltInIDs: [String]
  }

  private let defaults: UserDefaults
  private let key: String
  private let lock = NSLock()
  private var envelope: Envelope
  public private(set) var requiresRecovery: Bool = false

  public init(defaults: UserDefaults = .standard, key: String = PetMarketRegistryStore.defaultKey) {
    self.defaults = defaults
    self.key = key
    if let raw = defaults.object(forKey: key) {
      if let data = raw as? Data, data.count <= Self.maxPayloadBytes,
        let decoded = try? JSONDecoder().decode(Envelope.self, from: data),
        decoded.schemaVersion == 1
      {
        self.envelope = decoded
      } else {
        self.envelope = Envelope(schemaVersion: 1, customSources: [], disabledBuiltInIDs: [])
        self.requiresRecovery = true
      }
    } else {
      self.envelope = Envelope(schemaVersion: 1, customSources: [], disabledBuiltInIDs: [])
    }
  }

  public var allSources: [PetRegistrySource] {
    lock.withLock {
      let disabled = Set(envelope.disabledBuiltInIDs)
      let builtIns = PetRegistrySource.builtInSources.map { src -> PetRegistrySource in
        var copy = src
        copy.enabled = !disabled.contains(src.id)
        return copy
      }
      return builtIns + envelope.customSources
    }
  }

  @discardableResult
  public func addCustomSource(name: String, urlString: String) throws -> PetRegistrySource {
    let (url, host) = try PetMarketURLPolicy.validateCustomTapURL(urlString)
    let cleanName = PetBubbleCatalog.sanitizeDisplayLabel(name, maxLength: 36)
    let finalName = cleanName.isEmpty ? host : cleanName
    let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
    let shortHash = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
    let source = PetRegistrySource(
      id: "tap.\(shortHash)",
      name: finalName,
      subtitle: host,
      catalogURLString: url.absoluteString,
      kind: .customJSON,
      allowedAssetHosts: [host],
      isBuiltIn: false,
      enabled: true
    )
    try lock.withLock {
      guard !requiresRecovery else { throw PetPreferencesError.corruptStorageRequiresExplicitReset }
      guard envelope.customSources.count < Self.maxCustomSources else {
        throw PetPreferencesError.payloadTooLarge
      }
      if let idx = envelope.customSources.firstIndex(where: { $0.catalogURLString == source.catalogURLString }) {
        envelope.customSources[idx] = source
      } else {
        envelope.customSources.append(source)
      }
      try persistLocked()
    }
    return source
  }

  public func setEnabled(sourceID: String, enabled: Bool) throws {
    try lock.withLock {
      guard !requiresRecovery else { throw PetPreferencesError.corruptStorageRequiresExplicitReset }
      if PetRegistrySource.builtInSources.contains(where: { $0.id == sourceID }) {
        var set = Set(envelope.disabledBuiltInIDs)
        if enabled { set.remove(sourceID) } else { set.insert(sourceID) }
        envelope.disabledBuiltInIDs = Array(set).sorted()
      } else if let idx = envelope.customSources.firstIndex(where: { $0.id == sourceID }) {
        envelope.customSources[idx].enabled = enabled
      }
      try persistLocked()
    }
  }

  public func removeCustomSource(id: String) throws {
    try lock.withLock {
      guard !requiresRecovery else { throw PetPreferencesError.corruptStorageRequiresExplicitReset }
      envelope.customSources.removeAll { $0.id == id && !$0.isBuiltIn }
      try persistLocked()
    }
  }

  public func resetCorruptStorage() {
    lock.withLock {
      defaults.removeObject(forKey: key)
      envelope = Envelope(schemaVersion: 1, customSources: [], disabledBuiltInIDs: [])
      requiresRecovery = false
    }
  }

  private func persistLocked() throws {
    let data = try JSONEncoder().encode(envelope)
    guard data.count <= Self.maxPayloadBytes else { throw PetPreferencesError.payloadTooLarge }
    defaults.set(data, forKey: key)
  }
}

/// Private, bounded on-disk cache (`0700`/`0600`) for market catalog JSON and sanitized thumbnails.
public struct PetMarketDiskCache: Sendable {
  public let cacheDirectory: URL
  public static let catalogTTLSeconds: TimeInterval = 6 * 3600

  public init(cacheDirectory: URL = PetMarketDiskCache.defaultDirectory()) {
    self.cacheDirectory = cacheDirectory
  }

  public static func defaultDirectory() -> URL {
    FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent("Library/Caches/MacDevPilot/PetMarket", isDirectory: true)
  }

  public struct CachedCatalog: Codable, Sendable {
    public let fetchedAtUnix: Double
    public let entries: [PetMarketEntry]
  }

  public func loadCatalog(sourceID: String, maxAge: TimeInterval = catalogTTLSeconds, now: Date = Date()) -> CachedCatalog? {
    let fileURL = catalogFileURL(sourceID: sourceID)
    guard let data = try? Data(contentsOf: fileURL), data.count <= PetMarketURLPolicy.maxCatalogBytes,
      let cached = try? JSONDecoder().decode(CachedCatalog.self, from: data)
    else { return nil }
    let age = now.timeIntervalSince1970 - cached.fetchedAtUnix
    guard age >= 0, age <= maxAge else { return nil }
    return cached
  }

  public func saveCatalog(sourceID: String, entries: [PetMarketEntry], now: Date = Date()) {
    guard ensureSafeDirectory(cacheDirectory) else { return }
    let payload = CachedCatalog(fetchedAtUnix: now.timeIntervalSince1970, entries: entries)
    guard let data = try? JSONEncoder().encode(payload), data.count <= PetMarketURLPolicy.maxCatalogBytes else {
      return
    }
    let fileURL = catalogFileURL(sourceID: sourceID)
    try? data.write(to: fileURL, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
  }

  public func loadThumbnail(urlString: String) -> Data? {
    let url = thumbnailFileURL(urlString: urlString)
    guard let data = try? Data(contentsOf: url), data.count <= PetMarketURLPolicy.maxPreviewBytes else {
      return nil
    }
    return data
  }

  public func saveThumbnail(urlString: String, pngData: Data) {
    let dir = cacheDirectory.appendingPathComponent("thumbs", isDirectory: true)
    guard pngData.count <= PetMarketURLPolicy.maxPreviewBytes, ensureSafeDirectory(dir) else { return }
    let url = thumbnailFileURL(urlString: urlString)
    try? pngData.write(to: url, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  private func catalogFileURL(sourceID: String) -> URL {
    let hash = SHA256.hash(data: Data(sourceID.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    return cacheDirectory.appendingPathComponent("catalog-\(hash).json")
  }

  private func thumbnailFileURL(urlString: String) -> URL {
    let hash = SHA256.hash(data: Data(urlString.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    return cacheDirectory
      .appendingPathComponent("thumbs", isDirectory: true)
      .appendingPathComponent("\(hash).png")
  }

  private func ensureSafeDirectory(_ dir: URL) -> Bool {
    let fm = FileManager.default
    if !fm.fileExists(atPath: dir.path) {
      do {
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      } catch {
        return false
      }
    }
    var st = stat()
    guard lstat(dir.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, st.st_uid == getuid() else {
      return false
    }
    return true
  }
}
