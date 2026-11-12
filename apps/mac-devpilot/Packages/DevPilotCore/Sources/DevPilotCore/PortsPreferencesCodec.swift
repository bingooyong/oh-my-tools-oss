import CoreFoundation
import Foundation

struct PortsRecoveryBackup: Equatable, Sendable {
  let capturedAtUTC: String
  let originalValueBase64: String
}

struct PortsPreferencesEnvelope: Equatable, Sendable {
  let settings: PortsPreferences
  let backup: PortsRecoveryBackup?
}

enum PortsPreferencesCodec {
  private static let settingKeys: Set<String> = [
    "enabled", "refreshOnOpen", "refreshIntervalSeconds", "scanTimeoutSeconds",
    "showSystemProcesses", "showIPv6", "showLoopback", "enableTermination", "allowForceKill",
    "favorites", "protectedPorts", "defaultFilter", "showAssociatedFirst", "auditRetentionDays",
    "auditMaximumBytes",
  ]

  static func decode(_ data: Data) throws -> PortsPreferencesEnvelope {
    guard data.count <= PortsPreferencesStore.maximumBytes else {
      throw PortsPreferencesError.oversized
    }
    guard String(data: data, encoding: .utf8) != nil else {
      throw PortsPreferencesError.invalidStoredValue
    }
    var preflight = JSONKeyPreflight(bytes: Array(data))
    try preflight.validate()
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      Set(object.keys) == ["schemaVersion", "settings", "recoveryBackup"]
    else { throw PortsPreferencesError.invalidStoredValue }
    let version = try integer(object["schemaVersion"])
    guard version == 1 else { throw PortsPreferencesError.unsupportedVersion }
    guard let fields = object["settings"] as? [String: Any], Set(fields.keys) == settingKeys else {
      throw PortsPreferencesError.invalidSettings
    }
    var settings = PortsPreferences()
    settings.enabled = try boolean(fields["enabled"])
    settings.refreshOnOpen = try boolean(fields["refreshOnOpen"])
    settings.refreshIntervalSeconds = try integer(fields["refreshIntervalSeconds"])
    settings.scanTimeoutSeconds = try integer(fields["scanTimeoutSeconds"])
    settings.showSystemProcesses = try boolean(fields["showSystemProcesses"])
    settings.showIPv6 = try boolean(fields["showIPv6"])
    settings.showLoopback = try boolean(fields["showLoopback"])
    settings.enableTermination = try boolean(fields["enableTermination"])
    settings.allowForceKill = try boolean(fields["allowForceKill"])
    settings.favorites = try ports(fields["favorites"])
    settings.protectedPorts = try ports(fields["protectedPorts"])
    guard let filterText = fields["defaultFilter"] as? String,
      let filter = PortListFilter(rawValue: filterText)
    else { throw PortsPreferencesError.invalidSettings }
    settings.defaultFilter = filter
    settings.showAssociatedFirst = try boolean(fields["showAssociatedFirst"])
    settings.auditRetentionDays = try integer(fields["auditRetentionDays"])
    settings.auditMaximumBytes = try integer(fields["auditMaximumBytes"])
    try settings.validate()
    let backup = try decodeBackup(object["recoveryBackup"])
    return PortsPreferencesEnvelope(settings: settings, backup: backup)
  }

  static func encode(settings: PortsPreferences, backup: PortsRecoveryBackup?) throws -> Data {
    try settings.validate()
    let fields: [String: Any] = [
      "enabled": settings.enabled, "refreshOnOpen": settings.refreshOnOpen,
      "refreshIntervalSeconds": settings.refreshIntervalSeconds,
      "scanTimeoutSeconds": settings.scanTimeoutSeconds,
      "showSystemProcesses": settings.showSystemProcesses,
      "showIPv6": settings.showIPv6, "showLoopback": settings.showLoopback,
      "enableTermination": settings.enableTermination, "allowForceKill": settings.allowForceKill,
      "favorites": settings.favorites.map(Int.init),
      "protectedPorts": settings.protectedPorts.map(Int.init),
      "defaultFilter": settings.defaultFilter.rawValue,
      "showAssociatedFirst": settings.showAssociatedFirst,
      "auditRetentionDays": settings.auditRetentionDays,
      "auditMaximumBytes": settings.auditMaximumBytes,
    ]
    let backupObject: Any
    if let value = backup {
      backupObject = [
        "capturedAtUTC": value.capturedAtUTC,
        "sourceKey": PortsPreferencesStore.storageKey,
        "encoding": "binary-plist-base64",
        "originalValueBase64": value.originalValueBase64,
      ]
    } else {
      backupObject = NSNull()
    }
    let data: Data
    do {
      data = try JSONSerialization.data(
        withJSONObject: ["schemaVersion": 1, "settings": fields, "recoveryBackup": backupObject],
        options: [.sortedKeys, .withoutEscapingSlashes])
    } catch { throw PortsPreferencesError.invalidSettings }
    guard data.count <= PortsPreferencesStore.maximumBytes else {
      throw PortsPreferencesError.oversized
    }
    // The writer and reader share one validation boundary, including backup shape and bounds.
    _ = try decode(data)
    return data
  }

  private static func decodeBackup(_ value: Any?) throws -> PortsRecoveryBackup? {
    if value is NSNull { return nil }
    guard let fields = value as? [String: Any],
      Set(fields.keys) == ["capturedAtUTC", "sourceKey", "encoding", "originalValueBase64"],
      fields["sourceKey"] as? String == PortsPreferencesStore.storageKey,
      fields["encoding"] as? String == "binary-plist-base64",
      let timestamp = fields["capturedAtUTC"] as? String, timestamp.hasSuffix("Z"),
      ISO8601DateFormatter().date(from: timestamp) != nil,
      let text = fields["originalValueBase64"] as? String,
      let decoded = Data(base64Encoded: text), decoded.base64EncodedString() == text,
      decoded.count <= PortsPreferencesStore.maximumBytes,
      decoded.starts(with: Data("bplist00".utf8)),
      (try? PropertyListSerialization.propertyList(from: decoded, options: [], format: nil)) != nil
    else { throw PortsPreferencesError.invalidStoredValue }
    return PortsRecoveryBackup(capturedAtUTC: timestamp, originalValueBase64: text)
  }

  private static func boolean(_ value: Any?) throws -> Bool {
    guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
      throw PortsPreferencesError.invalidSettings
    }
    return number.boolValue
  }

  private static func integer(_ value: Any?) throws -> Int {
    guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
      !["f", "d"].contains(String(cString: number.objCType)),
      let result = Int(number.stringValue)
    else { throw PortsPreferencesError.invalidSettings }
    return result
  }

  private static func ports(_ value: Any?) throws -> [UInt16] {
    guard let array = value as? [Any], array.count <= 128 else {
      throw PortsPreferencesError.invalidSettings
    }
    let result = try array.map { item -> UInt16 in
      guard let port = UInt16(exactly: try integer(item)), port > 0 else {
        throw PortsPreferencesError.invalidSettings
      }
      return port
    }
    guard Set(result).count == result.count else { throw PortsPreferencesError.invalidSettings }
    return result
  }
}

/// JSONSerialization keeps the last duplicate key. Reject duplicates before decoding so
/// ambiguous policy input never becomes consent. This preflight is bounded by 64 KiB / depth 8;
/// JSONSerialization still validates complete JSON scalar syntax afterward.
private struct JSONKeyPreflight {
  let bytes: [UInt8]
  private var index = 0

  init(bytes: [UInt8]) { self.bytes = bytes }

  mutating func validate() throws {
    try value(depth: 0)
    whitespace()
    guard index == bytes.count else { throw PortsPreferencesError.invalidStoredValue }
  }

  private mutating func value(depth: Int) throws {
    whitespace()
    guard depth <= 8, index < bytes.count else { throw PortsPreferencesError.invalidStoredValue }
    switch bytes[index] {
    case 123:
      index += 1
      whitespace()
      if consume(125) { return }
      var keys = Set<String>()
      while true {
        let key = try string()
        guard keys.insert(key).inserted else { throw PortsPreferencesError.invalidStoredValue }
        whitespace()
        guard consume(58) else { throw PortsPreferencesError.invalidStoredValue }
        try value(depth: depth + 1)
        whitespace()
        if consume(125) { return }
        guard consume(44) else { throw PortsPreferencesError.invalidStoredValue }
        whitespace()
      }
    case 91:
      index += 1
      whitespace()
      if consume(93) { return }
      while true {
        try value(depth: depth + 1)
        whitespace()
        if consume(93) { return }
        guard consume(44) else { throw PortsPreferencesError.invalidStoredValue }
      }
    case 34: _ = try string()
    default:
      let start = index
      while index < bytes.count, ![9, 10, 13, 32, 44, 93, 125].contains(bytes[index]) {
        index += 1
      }
      guard index > start else { throw PortsPreferencesError.invalidStoredValue }
      if bytes[start] == 45 || (48...57).contains(bytes[start]),
        bytes[start..<index].contains(where: { $0 == 46 || $0 == 69 || $0 == 101 })
      {
        throw PortsPreferencesError.invalidSettings
      }
    }
  }

  private mutating func string() throws -> String {
    let start = index
    guard consume(34) else { throw PortsPreferencesError.invalidStoredValue }
    while index < bytes.count {
      let byte = bytes[index]
      index += 1
      if byte == 92 {
        guard index < bytes.count else { throw PortsPreferencesError.invalidStoredValue }
        index += 1
      } else if byte == 34 {
        guard
          let text = try? JSONSerialization.jsonObject(
            with: Data(bytes[start..<index]), options: .fragmentsAllowed) as? String
        else { throw PortsPreferencesError.invalidStoredValue }
        return text
      }
    }
    throw PortsPreferencesError.invalidStoredValue
  }

  private mutating func whitespace() {
    while index < bytes.count, [9, 10, 13, 32].contains(bytes[index]) { index += 1 }
  }

  private mutating func consume(_ byte: UInt8) -> Bool {
    guard index < bytes.count, bytes[index] == byte else { return false }
    index += 1
    return true
  }
}
