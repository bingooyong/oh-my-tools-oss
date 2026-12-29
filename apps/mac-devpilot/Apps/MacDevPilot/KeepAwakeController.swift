import AppKit
import Combine
import DevPilotCore
import Foundation
import IOKit.ps
import IOKit.pwr_mgt

// MARK: - Preferences Store (Schema v1, Fail-Closed, Never Persists Active State)

struct KeepAwakePreferences: Codable, Equatable, Sendable {
  var allowDisplaySleep: Bool
  var batteryPolicy: KeepAwakeBatteryPolicy
  var showMenuBarBadge: Bool

  init(
    allowDisplaySleep: Bool = false,
    batteryPolicy: KeepAwakeBatteryPolicy = KeepAwakeBatteryPolicy(),
    showMenuBarBadge: Bool = true
  ) {
    self.allowDisplaySleep = allowDisplaySleep
    self.batteryPolicy = batteryPolicy
    self.showMenuBarBadge = showMenuBarBadge
  }

  func validate() throws {
    try batteryPolicy.validate()
  }

  private enum CodingKeys: String, CodingKey, CaseIterable {
    case allowDisplaySleep
    case batteryPolicy
    case showMenuBarBadge
  }

  private struct DynamicKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  init(from decoder: Decoder) throws {
    let all = try decoder.container(keyedBy: DynamicKey.self)
    let allowed = Set(CodingKeys.allCases.map(\.rawValue))
    for key in all.allKeys where !allowed.contains(key.stringValue) {
      throw KeepAwakePreferencesError.invalidSettings("包含未知字段: \(key.stringValue)")
    }
    let container = try decoder.container(keyedBy: CodingKeys.self)
    allowDisplaySleep = try container.decode(Bool.self, forKey: .allowDisplaySleep)
    batteryPolicy = try container.decode(KeepAwakeBatteryPolicy.self, forKey: .batteryPolicy)
    showMenuBarBadge = try container.decode(Bool.self, forKey: .showMenuBarBadge)
    try validate()
  }
}

enum KeepAwakePreferencesError: Error, Equatable, Sendable {
  case invalidSettings(String)
  case recoveryRequired
  case backupFailed
}

extension KeepAwakePreferencesError: LocalizedError {
  var errorDescription: String? {
    switch self {
    case .invalidSettings(let detail): "防休眠设置无效：\(detail)"
    case .recoveryRequired: "检测到异常防休眠配置，已保留原始数据，请先确认恢复。"
    case .backupFailed: "无法写入或校验原始配置备份，已阻止重置。"
    }
  }
}

@MainActor
final class KeepAwakePreferencesStore: ObservableObject {
  nonisolated static let storageKey = "devpilot.keepAwake.preferences.v1"
  nonisolated static let backupKey = "devpilot.keepAwake.recoveryBackup"
  nonisolated static let schemaVersion = 1
  nonisolated static let maxStoredBytes = 4_096
  nonisolated static let maxBackupBytes = 1_048_576

  @Published private(set) var preferences: KeepAwakePreferences
  @Published private(set) var requiresRecovery: Bool
  @Published private(set) var recoveryReason: String?

  private let defaults: UserDefaults
  private var baseline: Data?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    self.preferences = KeepAwakePreferences()
    self.requiresRecovery = false
    self.recoveryReason = nil
    loadFromDefaults()
  }

  func reload() {
    loadFromDefaults()
  }

  func save(_ updated: KeepAwakePreferences) throws {
    guard !requiresRecovery else {
      throw KeepAwakePreferencesError.recoveryRequired
    }
    try updated.validate()

    let liveRaw = try captureRaw(defaults.object(forKey: Self.storageKey))
    guard liveRaw == baseline else {
      enterRecovery(reason: "配置已在其他位置修改，已拒绝覆盖并保留原始字节。")
      throw KeepAwakePreferencesError.recoveryRequired
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(Envelope(schemaVersion: Self.schemaVersion, settings: updated))
    guard data.count <= Self.maxStoredBytes else {
      throw KeepAwakePreferencesError.invalidSettings("配置超过 4 KiB 上限")
    }

    defaults.set(data, forKey: Self.storageKey)
    guard let readback = defaults.object(forKey: Self.storageKey) as? Data,
      readback == data
    else {
      enterRecovery(reason: "配置写入后读回校验失败，已切换至恢复模式。")
      throw KeepAwakePreferencesError.invalidSettings("配置保存后校验失败")
    }
    baseline = try captureRaw(readback)
    preferences = updated
    requiresRecovery = false
    recoveryReason = nil
  }

  func resetPreservingBackup() throws {
    if let original = defaults.object(forKey: Self.storageKey) {
      let originalBytes: Data
      do {
        originalBytes = try PropertyListSerialization.data(
          fromPropertyList: original, format: .binary, options: 0)
      } catch {
        throw KeepAwakePreferencesError.backupFailed
      }
      var archive: [String: Data] = ["originalValue": originalBytes]
      if let previousBackup = defaults.object(forKey: Self.backupKey),
        let previousBytes = try? PropertyListSerialization.data(
          fromPropertyList: previousBackup, format: .binary, options: 0)
      {
        archive["previousBackup"] = previousBytes
      }
      let backupData: Data
      do {
        backupData = try PropertyListSerialization.data(
          fromPropertyList: archive, format: .binary, options: 0)
      } catch {
        throw KeepAwakePreferencesError.backupFailed
      }
      guard backupData.count <= Self.maxBackupBytes else {
        throw KeepAwakePreferencesError.backupFailed
      }
      defaults.set(backupData, forKey: Self.backupKey)
      guard defaults.data(forKey: Self.backupKey) == backupData else {
        throw KeepAwakePreferencesError.backupFailed
      }
    }

    let fresh = KeepAwakePreferences()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(Envelope(schemaVersion: Self.schemaVersion, settings: fresh))
    defaults.set(data, forKey: Self.storageKey)
    guard let readback = defaults.object(forKey: Self.storageKey) as? Data, readback == data else {
      throw KeepAwakePreferencesError.invalidSettings("重置默认配置后校验失败")
    }
    baseline = try captureRaw(readback)
    preferences = fresh
    requiresRecovery = false
    recoveryReason = nil
  }

  private struct Envelope: Codable {
    let schemaVersion: Int
    let settings: KeepAwakePreferences

    private enum CodingKeys: String, CodingKey, CaseIterable {
      case schemaVersion, settings
    }

    private struct DynamicKey: CodingKey {
      let stringValue: String
      var intValue: Int? { nil }
      init?(stringValue: String) { self.stringValue = stringValue }
      init?(intValue: Int) { nil }
    }

    init(schemaVersion: Int, settings: KeepAwakePreferences) {
      self.schemaVersion = schemaVersion
      self.settings = settings
    }

    init(from decoder: Decoder) throws {
      let all = try decoder.container(keyedBy: DynamicKey.self)
      let allowed = Set(CodingKeys.allCases.map(\.rawValue))
      for key in all.allKeys where !allowed.contains(key.stringValue) {
        throw KeepAwakePreferencesError.invalidSettings("根对象包含未知字段: \(key.stringValue)")
      }
      let container = try decoder.container(keyedBy: CodingKeys.self)
      schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
      settings = try container.decode(KeepAwakePreferences.self, forKey: .settings)
    }
  }

  private func loadFromDefaults() {
    guard let raw = defaults.object(forKey: Self.storageKey) else {
      baseline = nil
      preferences = KeepAwakePreferences()
      requiresRecovery = false
      recoveryReason = nil
      return
    }
    let captured = try? captureRaw(raw)
    guard let data = raw as? Data, data.count <= Self.maxStoredBytes else {
      baseline = captured
      preferences = KeepAwakePreferences()
      requiresRecovery = true
      recoveryReason = "防休眠配置格式无效或超过 4 KiB 上限，已保留原始值。"
      return
    }
    do {
      try KeepAwakeStrictJSONValidator.validateEnvelope(
        data, expectedSchemaVersion: Self.schemaVersion, maximumBytes: Self.maxStoredBytes)
      let envelope = try JSONDecoder().decode(Envelope.self, from: data)
      guard envelope.schemaVersion == Self.schemaVersion else {
        throw KeepAwakePreferencesError.invalidSettings("不支持的 schemaVersion: \(envelope.schemaVersion)")
      }
      try envelope.settings.validate()
      baseline = captured
      preferences = envelope.settings
      requiresRecovery = false
      recoveryReason = nil
    } catch {
      baseline = captured
      preferences = KeepAwakePreferences()
      requiresRecovery = true
      recoveryReason = error.localizedDescription
    }
  }

  private func enterRecovery(reason: String) {
    baseline = try? captureRaw(defaults.object(forKey: Self.storageKey))
    preferences = KeepAwakePreferences()
    requiresRecovery = true
    recoveryReason = reason
  }

  private func captureRaw(_ object: Any?) throws -> Data? {
    guard let object else { return nil }
    return try PropertyListSerialization.data(fromPropertyList: object, format: .binary, options: 0)
  }
}

/// Pure-Swift RFC 8259 raw UTF-8 JSON pre-validator for `KeepAwakePreferencesStore`.
/// Rejects duplicate keys (including `\uXXXX` escape equivalents), unknown/missing keys,
/// explicit `null`, BOM, non-integer numbers, and trailing garbage before `JSONDecoder`.
enum KeepAwakeStrictJSONValidator {
  private static let rootKeys: Set<String> = ["schemaVersion", "settings"]
  private static let settingsKeys: Set<String> = [
    "allowDisplaySleep", "batteryPolicy", "showMenuBarBadge",
  ]
  private static let batteryKeys: Set<String> = ["stopOnLowBattery", "thresholdPercent"]

  static func validateEnvelope(
    _ data: Data, expectedSchemaVersion: Int, maximumBytes: Int
  ) throws {
    guard !data.isEmpty, data.count <= maximumBytes else {
      throw KeepAwakePreferencesError.invalidSettings("配置数据为空或超过 4 KiB 上限")
    }
    let bytes = Array(data)
    if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
      throw KeepAwakePreferencesError.invalidSettings("不允许包含 UTF-8 BOM")
    }
    var parser = Parser(bytes: bytes)
    let root = try parser.parseValue(depth: 0)
    parser.skipWhitespace()
    guard parser.isAtEnd else {
      throw KeepAwakePreferencesError.invalidSettings("JSON 末尾存在多余内容")
    }

    let rootObj = try requireExactObject(root, expected: rootKeys, context: "根对象")
    guard case .number(let verRaw, true) = rootObj["schemaVersion"]!,
      let ver = Int(verRaw), ver == expectedSchemaVersion
    else {
      throw KeepAwakePreferencesError.invalidSettings("schemaVersion 无效")
    }
    let settingsObj = try requireExactObject(rootObj["settings"]!, expected: settingsKeys, context: "settings")
    try requireBool(settingsObj["allowDisplaySleep"]!, context: "settings.allowDisplaySleep")
    try requireBool(settingsObj["showMenuBarBadge"]!, context: "settings.showMenuBarBadge")
    let batteryObj = try requireExactObject(
      settingsObj["batteryPolicy"]!, expected: batteryKeys, context: "settings.batteryPolicy")
    try requireBool(batteryObj["stopOnLowBattery"]!, context: "batteryPolicy.stopOnLowBattery")
    guard case .number(let thrRaw, true) = batteryObj["thresholdPercent"]!,
      let thr = Int(thrRaw), KeepAwakeBatteryPolicy.supportedThresholds.contains(thr)
    else {
      throw KeepAwakePreferencesError.invalidSettings("batteryPolicy.thresholdPercent 无效")
    }
  }

  private static func requireExactObject(
    _ value: JSONValue, expected: Set<String>, context: String
  ) throws -> [String: JSONValue] {
    guard case .object(let fields) = value else {
      throw KeepAwakePreferencesError.invalidSettings("\(context) 必须是 JSON 对象")
    }
    let keys = Set(fields.keys)
    if let unknown = keys.subtracting(expected).sorted().first {
      throw KeepAwakePreferencesError.invalidSettings("\(context) 包含未知字段: \(unknown)")
    }
    if let missing = expected.subtracting(keys).sorted().first {
      throw KeepAwakePreferencesError.invalidSettings("\(context) 缺少必需字段: \(missing)")
    }
    return fields
  }

  private static func requireBool(_ value: JSONValue, context: String) throws {
    guard case .bool = value else {
      throw KeepAwakePreferencesError.invalidSettings("\(context) 必须是布尔值")
    }
  }

  private enum JSONValue {
    case object([String: JSONValue])
    case bool(Bool)
    case number(raw: String, isInteger: Bool)
    case other
  }

  private struct Parser {
    let bytes: [UInt8]
    var index = 0
    var isAtEnd: Bool { index >= bytes.count }

    mutating func skipWhitespace() {
      while index < bytes.count {
        switch bytes[index] {
        case 0x20, 0x09, 0x0A, 0x0D: index += 1
        default: return
        }
      }
    }

    mutating func parseValue(depth: Int) throws -> JSONValue {
      skipWhitespace()
      guard depth <= 6, index < bytes.count else {
        throw KeepAwakePreferencesError.invalidSettings("JSON 结构异常或过深")
      }
      switch bytes[index] {
      case 0x7B: return try parseObject(depth: depth + 1)
      case 0x74: try expect("true"); return .bool(true)
      case 0x66: try expect("false"); return .bool(false)
      case 0x6E:
        try expect("null")
        throw KeepAwakePreferencesError.invalidSettings("不允许显式 null 值")
      case 0x2D, 0x30...0x39: return try parseNumber()
      default:
        throw KeepAwakePreferencesError.invalidSettings("JSON 包含非法值")
      }
    }

    private mutating func parseObject(depth: Int) throws -> JSONValue {
      index += 1
      skipWhitespace()
      var result: [String: JSONValue] = [:]
      if consume(0x7D) { return .object(result) }
      while true {
        skipWhitespace()
        guard index < bytes.count, bytes[index] == 0x22 else {
          throw KeepAwakePreferencesError.invalidSettings("JSON 对象键必须是字符串")
        }
        let key = try parseString()
        guard result[key] == nil else {
          throw KeepAwakePreferencesError.invalidSettings("检测到重复键: \(key)")
        }
        skipWhitespace()
        guard consume(0x3A) else {
          throw KeepAwakePreferencesError.invalidSettings("JSON 对象键后缺少冒号")
        }
        result[key] = try parseValue(depth: depth)
        skipWhitespace()
        if consume(0x7D) { return .object(result) }
        guard consume(0x2C) else {
          throw KeepAwakePreferencesError.invalidSettings("JSON 对象缺少逗号或结束符")
        }
      }
    }

    private mutating func parseString() throws -> String {
      guard consume(0x22) else { throw KeepAwakePreferencesError.invalidSettings("预期字符串引号") }
      var scalars = String.UnicodeScalarView()
      while index < bytes.count {
        let b = bytes[index]
        if b == 0x22 { index += 1; return String(scalars) }
        if b < 0x20 { throw KeepAwakePreferencesError.invalidSettings("JSON 字符串包含控制字符") }
        if b == 0x5C {
          index += 1
          guard index < bytes.count else { throw KeepAwakePreferencesError.invalidSettings("转义截断") }
          let esc = bytes[index]
          index += 1
          switch esc {
          case 0x22: scalars.append("\"")
          case 0x5C: scalars.append("\\")
          case 0x2F: scalars.append("/")
          case 0x62: scalars.append("\u{0008}")
          case 0x66: scalars.append("\u{000C}")
          case 0x6E: scalars.append("\n")
          case 0x72: scalars.append("\r")
          case 0x74: scalars.append("\t")
          case 0x75:
            let unit = try parseHex4()
            if (0xD800...0xDBFF).contains(unit) {
              guard consume(0x5C), consume(0x75) else {
                throw KeepAwakePreferencesError.invalidSettings("孤立高代理项")
              }
              let low = try parseHex4()
              guard (0xDC00...0xDFFF).contains(low),
                let scalar = UnicodeScalar(0x10000 + ((UInt32(unit) - 0xD800) << 10) + (UInt32(low) - 0xDC00))
              else { throw KeepAwakePreferencesError.invalidSettings("无效代理项对") }
              scalars.append(scalar)
            } else if (0xDC00...0xDFFF).contains(unit) {
              throw KeepAwakePreferencesError.invalidSettings("孤立低代理项")
            } else if let scalar = UnicodeScalar(unit) {
              scalars.append(scalar)
            } else {
              throw KeepAwakePreferencesError.invalidSettings("无效 Unicode 转义")
            }
          default: throw KeepAwakePreferencesError.invalidSettings("非法转义序列")
          }
        } else if b < 0x80 {
          index += 1
          scalars.append(UnicodeScalar(b))
        } else {
          let len = (b & 0xE0 == 0xC0) ? 2 : (b & 0xF0 == 0xE0) ? 3 : (b & 0xF8 == 0xF0) ? 4 : 0
          guard len > 0, index + len <= bytes.count,
            let s = String(bytes: bytes[index..<(index + len)], encoding: .utf8),
            s.unicodeScalars.count == 1, let scalar = s.unicodeScalars.first
          else { throw KeepAwakePreferencesError.invalidSettings("非法 UTF-8 序列") }
          index += len
          scalars.append(scalar)
        }
      }
      throw KeepAwakePreferencesError.invalidSettings("JSON 字符串未闭合")
    }

    private mutating func parseHex4() throws -> UInt16 {
      guard index + 4 <= bytes.count else { throw KeepAwakePreferencesError.invalidSettings("转义过短") }
      var val: UInt16 = 0
      for _ in 0..<4 {
        let b = bytes[index]; index += 1
        let d: UInt16
        switch b {
        case 0x30...0x39: d = UInt16(b - 0x30)
        case 0x41...0x46: d = UInt16(b - 0x41 + 10)
        case 0x61...0x66: d = UInt16(b - 0x61 + 10)
        default: throw KeepAwakePreferencesError.invalidSettings("非十六进制字符")
        }
        val = (val << 4) | d
      }
      return val
    }

    private mutating func parseNumber() throws -> JSONValue {
      let start = index
      if consume(0x2D) {}
      guard index < bytes.count else { throw KeepAwakePreferencesError.invalidSettings("数字截断") }
      if bytes[index] == 0x30 {
        index += 1
        if index < bytes.count, (0x30...0x39).contains(bytes[index]) {
          throw KeepAwakePreferencesError.invalidSettings("数字不允许前导零")
        }
      } else if (0x31...0x39).contains(bytes[index]) {
        while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
      } else {
        throw KeepAwakePreferencesError.invalidSettings("数字无效")
      }
      var isInt = true
      if consume(0x2E) {
        isInt = false
        let fracStart = index
        while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
        guard index > fracStart else { throw KeepAwakePreferencesError.invalidSettings("小数无效") }
      }
      if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 {
        isInt = false
        index += 1
        if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { index += 1 }
        let expStart = index
        while index < bytes.count, (0x30...0x39).contains(bytes[index]) { index += 1 }
        guard index > expStart else { throw KeepAwakePreferencesError.invalidSettings("指数无效") }
      }
      guard let raw = String(bytes: bytes[start..<index], encoding: .utf8),
        let parsed = Double(raw), parsed.isFinite
      else { throw KeepAwakePreferencesError.invalidSettings("数字非有限") }
      return .number(raw: raw, isInteger: isInt)
    }

    private mutating func expect(_ literal: String) throws {
      let expected = Array(literal.utf8)
      guard index + expected.count <= bytes.count else {
        throw KeepAwakePreferencesError.invalidSettings("字面量截断")
      }
      for i in 0..<expected.count where bytes[index + i] != expected[i] {
        throw KeepAwakePreferencesError.invalidSettings("字面量无效")
      }
      index += expected.count
    }

    private mutating func consume(_ byte: UInt8) -> Bool {
      guard index < bytes.count, bytes[index] == byte else { return false }
      index += 1
      return true
    }
  }
}

// MARK: - Protocol Seams (for Fake IOKit / Power Injection in Harnesses)

struct KeepAwakeAssertionToken: Equatable, Hashable, Sendable {
  let id: UUID
  let allowDisplaySleep: Bool

  init(id: UUID = UUID(), allowDisplaySleep: Bool) {
    self.id = id
    self.allowDisplaySleep = allowDisplaySleep
  }
}

@MainActor
protocol KeepAwakeAssertionBackend: AnyObject {
  func acquire(allowDisplaySleep: Bool, reason: String) -> KeepAwakeAssertionToken?
  func release(_ token: KeepAwakeAssertionToken)
}

@MainActor
protocol KeepAwakePowerMonitoring: AnyObject {
  func currentStatus() -> KeepAwakePowerStatus
  @discardableResult
  func startMonitoring(onChange: @escaping @MainActor (KeepAwakePowerStatus) -> Void) -> Bool
  func stopMonitoring()
}

// MARK: - Public IOKit Backends (0 TCC, 0 Polling, 0 sudoers/pmset)

@MainActor
final class IOKitKeepAwakeBackend: KeepAwakeAssertionBackend {
  private var activeAssertions: [UUID: [IOPMAssertionID]] = [:]

  func acquire(allowDisplaySleep: Bool, reason: String) -> KeepAwakeAssertionToken? {
    var created: [IOPMAssertionID] = []
    var systemID: IOPMAssertionID = 0
    let sysStatus = IOPMAssertionCreateWithName(
      kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
      IOPMAssertionLevel(kIOPMAssertionLevelOn),
      reason as CFString,
      &systemID
    )
    guard sysStatus == kIOReturnSuccess else { return nil }
    created.append(systemID)

    if !allowDisplaySleep {
      var displayID: IOPMAssertionID = 0
      let dispStatus = IOPMAssertionCreateWithName(
        kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
        IOPMAssertionLevel(kIOPMAssertionLevelOn),
        reason as CFString,
        &displayID
      )
      guard dispStatus == kIOReturnSuccess else {
        IOPMAssertionRelease(systemID)
        return nil
      }
      created.append(displayID)
    }

    let token = KeepAwakeAssertionToken(allowDisplaySleep: allowDisplaySleep)
    activeAssertions[token.id] = created
    return token
  }

  func release(_ token: KeepAwakeAssertionToken) {
    guard let ids = activeAssertions.removeValue(forKey: token.id) else { return }
    for id in ids {
      IOPMAssertionRelease(id)
    }
  }
}

private final class KeepAwakePowerCallbackBox {
  let handler: @MainActor () -> Void
  init(handler: @escaping @MainActor () -> Void) { self.handler = handler }
}

@MainActor
final class IOKitPowerMonitor: KeepAwakePowerMonitoring {
  private var runLoopSource: CFRunLoopSource?
  private var callbackBox: Unmanaged<KeepAwakePowerCallbackBox>?
  private var onChange: (@MainActor (KeepAwakePowerStatus) -> Void)?

  func currentStatus() -> KeepAwakePowerStatus {
    guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
      let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef],
      !sources.isEmpty
    else {
      // Desktop Mac with no battery: safely treat as AC / not on battery.
      return KeepAwakePowerStatus(isOnBattery: false, batteryPercent: nil)
    }

    var onBattery = false
    var lowestPercent: Int?

    for source in sources {
      guard
        let description = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue()
          as? [String: Any]
      else { continue }
      let type = description[kIOPSTypeKey] as? String
      if type != nil && type != kIOPSInternalBatteryType { continue }
      guard let state = description[kIOPSPowerSourceStateKey] as? String else { continue }
      if state == kIOPSBatteryPowerValue {
        onBattery = true
      }
      if let current = description[kIOPSCurrentCapacityKey] as? Int,
        let maxCap = description[kIOPSMaxCapacityKey] as? Int,
        maxCap > 0
      {
        let pct = max(0, min(100, Int((Double(current) / Double(maxCap) * 100.0).rounded())))
        lowestPercent = min(lowestPercent ?? pct, pct)
      }
    }

    return KeepAwakePowerStatus(isOnBattery: onBattery, batteryPercent: lowestPercent)
  }

  @discardableResult
  func startMonitoring(onChange: @escaping @MainActor (KeepAwakePowerStatus) -> Void) -> Bool {
    stopMonitoring()
    self.onChange = onChange

    let box = KeepAwakePowerCallbackBox { [weak self] in
      guard let self else { return }
      self.onChange?(self.currentStatus())
    }
    let unmanaged = Unmanaged.passRetained(box)
    let rawContext = unmanaged.toOpaque()

    guard
      let source = IOPSNotificationCreateRunLoopSource(
        { context in
          guard let context else { return }
          let box = Unmanaged<KeepAwakePowerCallbackBox>.fromOpaque(context).takeUnretainedValue()
          if Thread.isMainThread {
            MainActor.assumeIsolated { box.handler() }
          } else {
            Task { @MainActor in box.handler() }
          }
        },
        rawContext
      )?.takeRetainedValue()
    else {
      unmanaged.release()
      self.onChange = nil
      return false
    }

    callbackBox = unmanaged
    runLoopSource = source
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    return true
  }

  func stopMonitoring() {
    if let source = runLoopSource {
      CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
      runLoopSource = nil
    }
    if let unmanaged = callbackBox {
      callbackBox = nil
      unmanaged.release()
    }
    onChange = nil
  }
}

// MARK: - Controller

@MainActor
final class KeepAwakeController: ObservableObject {
  let store: KeepAwakePreferencesStore
  private let assertionBackend: any KeepAwakeAssertionBackend
  private let powerMonitor: any KeepAwakePowerMonitoring
  private let workspaceCenter: NotificationCenter
  private let clockCenter: NotificationCenter
  private let nowProvider: @Sendable () -> Date
  private let sleepProvider: @Sendable (Duration) async throws -> Void

  @Published private(set) var isActive = false
  @Published private(set) var activePreset: KeepAwakePreset?
  @Published private(set) var expiresAt: Date?
  @Published private(set) var lastStopReason: KeepAwakeStopReason?
  @Published private(set) var statusMessage: String?
  @Published private(set) var powerMonitoringDegraded = false

  private var activeToken: KeepAwakeAssertionToken?
  private var expirationTask: Task<Void, Never>?
  private var relativeDeadline: ContinuousClock.Instant?
  private var generation: UInt64 = 0
  private var wakeObservers: [any NSObjectProtocol] = []
  private var clockObservers: [any NSObjectProtocol] = []
  private var isTerminated = false

  init(
    store: KeepAwakePreferencesStore = KeepAwakePreferencesStore(),
    assertionBackend: any KeepAwakeAssertionBackend = IOKitKeepAwakeBackend(),
    powerMonitor: any KeepAwakePowerMonitoring = IOKitPowerMonitor(),
    workspaceCenter: NotificationCenter = NSWorkspace.shared.notificationCenter,
    clockCenter: NotificationCenter = NotificationCenter.default,
    nowProvider: @escaping @Sendable () -> Date = Date.init,
    sleepProvider: @escaping @Sendable (Duration) async throws -> Void = { duration in
      try await Task.sleep(for: duration)
    }
  ) {
    self.store = store
    self.assertionBackend = assertionBackend
    self.powerMonitor = powerMonitor
    self.workspaceCenter = workspaceCenter
    self.clockCenter = clockCenter
    self.nowProvider = nowProvider
    self.sleepProvider = sleepProvider
  }

  var showActiveMenuBarBadge: Bool {
    isActive && store.preferences.showMenuBarBadge
  }

  func togglePreset(_ preset: KeepAwakePreset) {
    if isActive, activePreset == preset {
      stop(reason: .userStopped)
    } else {
      activate(preset)
    }
  }

  func activate(_ preset: KeepAwakePreset) {
    guard !isTerminated else { return }
    let now = nowProvider()
    if case .until(let targetDate) = preset, targetDate <= now {
      statusMessage = "结束时间必须在当前时间之后。"
      return
    }

    // Check low-battery policy immediately BEFORE creating a new assertion.
    let currentPower = powerMonitor.currentStatus()
    if KeepAwakeSchedule.shouldStopForBattery(
      policy: store.preferences.batteryPolicy, power: currentPower)
    {
      if isActive { stop(reason: .lowBattery) }
      lastStopReason = .lowBattery
      statusMessage = batteryStopMessage(currentPower)
      return
    }

    let allowDisplaySleep = store.preferences.allowDisplaySleep
    let reason = "MacDevPilot Keep Awake (\(preset.shortLabel))"
    // Create new assertion FIRST before releasing the previous assertion.
    guard let newToken = assertionBackend.acquire(allowDisplaySleep: allowDisplaySleep, reason: reason)
    else {
      lastStopReason = .assertionFailed
      statusMessage = "无法创建系统防休眠断言。"
      return
    }

    let previousToken = activeToken
    activeToken = newToken
    if let previousToken {
      assertionBackend.release(previousToken)
    }

    generation &+= 1
    let currentGen = generation
    isActive = true
    activePreset = preset
    lastStopReason = nil
    statusMessage = "防休眠已开启：\(preset.shortLabel)"

    // Start event-driven power source monitoring (0 polling).
    if store.preferences.batteryPolicy.stopOnLowBattery {
      let ok = powerMonitor.startMonitoring { [weak self] power in
        guard let self, !self.isTerminated, self.isActive, self.generation == currentGen else {
          return
        }
        if KeepAwakeSchedule.shouldStopForBattery(
          policy: self.store.preferences.batteryPolicy, power: power)
        {
          self.stop(reason: .lowBattery, detail: self.batteryStopMessage(power))
        }
      }
      powerMonitoringDegraded = !ok
      if !ok {
        statusMessage = "防休眠已开启：\(preset.shortLabel)（低电量自动停止暂不可用）"
      }
    } else {
      powerMonitor.stopMonitoring()
      powerMonitoringDegraded = false
    }

    installWakeAndClockObserversIfNeeded()
    scheduleExpiration(for: preset, now: now, generation: currentGen)
  }

  func stop(reason: KeepAwakeStopReason = .userStopped, detail: String? = nil) {
    generation &+= 1
    expirationTask?.cancel()
    expirationTask = nil
    relativeDeadline = nil
    removeWakeAndClockObservers()
    powerMonitor.stopMonitoring()
    powerMonitoringDegraded = false

    if let token = activeToken {
      activeToken = nil
      assertionBackend.release(token)
    }

    let wasActive = isActive
    isActive = false
    activePreset = nil
    expiresAt = nil
    if wasActive || reason != .userStopped {
      lastStopReason = reason
    }
    if let detail {
      statusMessage = detail
    } else if wasActive {
      switch reason {
      case .userStopped: statusMessage = "防休眠已停止。"
      case .expired: statusMessage = "防休眠已到期并自动停止。"
      case .lowBattery: statusMessage = "电量低于阈值，防休眠已自动停止。"
      case .shutdown: statusMessage = nil
      case .assertionFailed: statusMessage = "无法创建系统防休眠断言。"
      }
    }
  }

  func updatePreferences(_ mutate: (inout KeepAwakePreferences) -> Void) -> Bool {
    guard !isTerminated else { return false }
    var next = store.preferences
    mutate(&next)
    do {
      try store.save(next)
    } catch {
      statusMessage = error.localizedDescription
      return false
    }

    // PA03: Replace active IOKit assertion in place when `allowDisplaySleep` changes so the
    // remaining bounded countdown (`expiresAt` / `relativeDeadline` / `expirationTask`) is preserved.
    if isActive, let preset = activePreset {
      if activeToken?.allowDisplaySleep != next.allowDisplaySleep {
        let reason = "MacDevPilot Keep Awake (\(preset.shortLabel))"
        guard let newToken = assertionBackend.acquire(allowDisplaySleep: next.allowDisplaySleep, reason: reason)
        else {
          statusMessage = "无法切换系统防休眠断言，已保留当前模式。"
          return false
        }
        let previous = activeToken
        activeToken = newToken
        if let previous {
          assertionBackend.release(previous)
        }
      }
      if next.batteryPolicy.stopOnLowBattery {
        let power = powerMonitor.currentStatus()
        if KeepAwakeSchedule.shouldStopForBattery(policy: next.batteryPolicy, power: power) {
          stop(reason: .lowBattery, detail: batteryStopMessage(power))
          return true
        }
        let currentGen = generation
        let ok = powerMonitor.startMonitoring { [weak self] status in
          guard let self, !self.isTerminated, self.isActive, self.generation == currentGen else {
            return
          }
          if KeepAwakeSchedule.shouldStopForBattery(
            policy: self.store.preferences.batteryPolicy, power: status)
          {
            self.stop(reason: .lowBattery, detail: self.batteryStopMessage(status))
          }
        }
        powerMonitoringDegraded = !ok
      } else {
        powerMonitor.stopMonitoring()
        powerMonitoringDegraded = false
      }
    }
    return true
  }

  func resetCorruptStorage() {
    guard !isTerminated else { return }
    do {
      try store.resetPreservingBackup()
      statusMessage = "已保留原备份并恢复防休眠默认设置。"
    } catch {
      statusMessage = error.localizedDescription
    }
  }

  @discardableResult
  func handleCommand(_ command: KeepAwakeCommandParser.Command) -> String {
    switch command {
    case .status:
      if isActive, let preset = activePreset {
        if let remaining = remainingSummary() {
          return "防休眠运行中：\(preset.shortLabel)（\(remaining)）"
        }
        return "防休眠运行中：\(preset.shortLabel)"
      }
      return "防休眠当前未开启。"
    case .activate(let preset):
      activate(preset)
      return statusMessage ?? "防休眠已开启：\(preset.shortLabel)"
    case .stop:
      stop(reason: .userStopped)
      return statusMessage ?? "防休眠已停止。"
    }
  }

  func remainingSummary(now: Date? = nil) -> String? {
    guard isActive else { return nil }
    guard let preset = activePreset else { return nil }
    if case .indefinite = preset { return "持续保持" }
    guard let expiresAt else { return nil }
    let remaining = max(0, Int(expiresAt.timeIntervalSince(now ?? nowProvider()).rounded()))
    if remaining >= 3_600 {
      let hours = remaining / 3_600
      let mins = (remaining % 3_600) / 60
      return mins > 0 ? "约剩 \(hours) 小时 \(mins) 分钟" : "约剩 \(hours) 小时"
    }
    if remaining >= 60 {
      return "约剩 \(remaining / 60) 分钟"
    }
    return "约剩 \(remaining) 秒"
  }

  func shutdown() {
    guard !isTerminated else { return }
    isTerminated = true
    stop(reason: .shutdown)
  }

  // MARK: - Scheduling & Wake/Clock Re-evaluation

  private func scheduleExpiration(for preset: KeepAwakePreset, now: Date, generation currentGen: UInt64) {
    expirationTask?.cancel()
    expirationTask = nil
    relativeDeadline = nil

    switch preset {
    case .indefinite:
      expiresAt = nil
    case .minutes(let mins):
      let seconds = TimeInterval(max(1, mins) * 60)
      expiresAt = now.addingTimeInterval(seconds)
      let deadline = ContinuousClock.now + .seconds(seconds)
      relativeDeadline = deadline
      let sleep = sleepProvider
      expirationTask = Task { [weak self] in
        do {
          try await sleep(.seconds(seconds))
        } catch {
          return
        }
        guard let self, !self.isTerminated, self.isActive, self.generation == currentGen else {
          return
        }
        self.stop(reason: .expired)
      }
    case .until(let targetDate):
      expiresAt = targetDate
      scheduleWallClockExpiration(until: targetDate, now: now, generation: currentGen)
    }
  }

  private func scheduleWallClockExpiration(until targetDate: Date, now: Date, generation currentGen: UInt64) {
    expirationTask?.cancel()
    let remaining = targetDate.timeIntervalSince(now)
    guard remaining > 0 else {
      stop(reason: .expired)
      return
    }
    let sleep = sleepProvider
    expirationTask = Task { [weak self] in
      do {
        try await sleep(.seconds(remaining))
      } catch {
        return
      }
      guard let self, !self.isTerminated, self.isActive, self.generation == currentGen else {
        return
      }
      // Re-verify wall clock against DST / clock-change drift.
      if let target = self.expiresAt, self.nowProvider() < target {
        self.scheduleWallClockExpiration(
          until: target, now: self.nowProvider(), generation: currentGen)
        return
      }
      self.stop(reason: .expired)
    }
  }

  private func handleWakeOrClockChange() {
    guard !isTerminated, isActive else { return }
    let now = nowProvider()
    if let preset = activePreset, case .until(let targetDate) = preset {
      if now >= targetDate {
        stop(reason: .expired)
      } else {
        scheduleWallClockExpiration(until: targetDate, now: now, generation: generation)
      }
    } else if let deadline = relativeDeadline, ContinuousClock.now >= deadline {
      stop(reason: .expired)
    }
    if store.preferences.batteryPolicy.stopOnLowBattery {
      let power = powerMonitor.currentStatus()
      if KeepAwakeSchedule.shouldStopForBattery(
        policy: store.preferences.batteryPolicy, power: power)
      {
        stop(reason: .lowBattery, detail: batteryStopMessage(power))
      }
    }
  }

  private func installWakeAndClockObserversIfNeeded() {
    guard wakeObservers.isEmpty else { return }
    let currentGen = generation
    wakeObservers.append(
      workspaceCenter.addObserver(
        forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self, self.generation == currentGen || self.isActive else { return }
          self.handleWakeOrClockChange()
        }
      }
    )
    clockObservers.append(
      clockCenter.addObserver(
        forName: .NSSystemClockDidChange, object: nil, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          guard let self, self.isActive else { return }
          self.handleWakeOrClockChange()
        }
      }
    )
  }

  private func removeWakeAndClockObservers() {
    for token in wakeObservers { workspaceCenter.removeObserver(token) }
    wakeObservers.removeAll()
    for token in clockObservers { clockCenter.removeObserver(token) }
    clockObservers.removeAll()
  }

  private func batteryStopMessage(_ power: KeepAwakePowerStatus) -> String {
    if let pct = power.batteryPercent {
      return "当前电量 \(pct)% 已达低电量阈值，防休眠已自动停止。"
    }
    return "电量低于阈值，防休眠已自动停止。"
  }
}
