import Combine
import Foundation

public enum WindowLayoutPreferencesError: Error, Equatable, Sendable {
  case invalidSettings(String)
  case recoveryRequired
  case backupFailed
}

extension WindowLayoutPreferencesError: LocalizedError {
  public var errorDescription: String? {
    switch self {
    case .invalidSettings(let detail):
      "窗口布局设置无效：\(detail)"
    case .recoveryRequired:
      "检测到异常或外部变更的窗口布局配置，已安全停用并保留原始数据，请先确认恢复。"
    case .backupFailed:
      "无法完整写入或保留原始配置备份（可能超过 1 MiB 上限），已阻止重置，请手工导出备份。"
    }
  }
}

@MainActor
public final class WindowLayoutPreferencesStore: ObservableObject {
  public nonisolated static let storageKey = "devpilot.windowManagement.preferences.v1"
  public nonisolated static let backupKey = "devpilot.windowManagement.recoveryBackup"
  public nonisolated static let schemaVersion = 1
  public nonisolated static let maxStoredBytes = 65_536
  public nonisolated static let maxBackupBytes = 1_048_576

  @Published public private(set) var settings: WindowLayoutSettings
  @Published public private(set) var requiresRecovery: Bool
  @Published public private(set) var recoveryReason: String?
  public private(set) var revision: UInt64
  public var onStateDidChange: (@MainActor () -> Void)?

  private let defaults: UserDefaults
  private var baseline: Data?

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    self.settings = WindowLayoutSettings()
    self.requiresRecovery = false
    self.recoveryReason = nil
    self.revision = 0
    self.baseline = nil
    loadFromDefaults()
  }

  public func reload() {
    loadFromDefaults()
    revision &+= 1
    onStateDidChange?()
  }

  public func save(_ updated: WindowLayoutSettings) throws {
    guard !requiresRecovery else {
      throw WindowLayoutPreferencesError.recoveryRequired
    }
    try updated.validate()

    let liveRaw = try captureRaw(defaults.object(forKey: Self.storageKey))
    guard liveRaw == baseline else {
      enterRecovery(reason: "配置已在其他位置修改，已拒绝覆盖并保留原始字节。")
      throw WindowLayoutPreferencesError.recoveryRequired
    }

    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let data = try encoder.encode(Envelope(schemaVersion: Self.schemaVersion, settings: updated))
    guard data.count <= Self.maxStoredBytes else {
      throw WindowLayoutPreferencesError.invalidSettings("配置序列化后超过 64 KiB 上限")
    }

    defaults.set(data, forKey: Self.storageKey)
    guard let readback = defaults.object(forKey: Self.storageKey) as? Data,
      readback == data,
      (try? Self.decodeAndValidate(readback)) != nil
    else {
      enterRecovery(reason: "配置写入后读回校验失败，已切换至恢复模式。")
      throw WindowLayoutPreferencesError.invalidSettings("配置保存后校验失败")
    }

    baseline = try captureRaw(readback)
    settings = updated
    requiresRecovery = false
    recoveryReason = nil
    revision &+= 1
    onStateDidChange?()
  }

  public func resetPreservingBackup() throws {
    if let original = defaults.object(forKey: Self.storageKey) {
      let originalBytes: Data
      do {
        originalBytes = try PropertyListSerialization.data(
          fromPropertyList: original, format: .binary, options: 0
        )
      } catch {
        throw WindowLayoutPreferencesError.backupFailed
      }

      var archive: [String: Data] = ["originalValue": originalBytes]
      if let previousBackup = defaults.object(forKey: Self.backupKey) {
        let previousBytes: Data
        do {
          previousBytes = try PropertyListSerialization.data(
            fromPropertyList: previousBackup, format: .binary, options: 0
          )
        } catch {
          throw WindowLayoutPreferencesError.backupFailed
        }
        archive["previousBackup"] = previousBytes
      }

      let backupData: Data
      do {
        backupData = try PropertyListSerialization.data(
          fromPropertyList: archive, format: .binary, options: 0
        )
      } catch {
        throw WindowLayoutPreferencesError.backupFailed
      }

      guard backupData.count <= Self.maxBackupBytes else {
        throw WindowLayoutPreferencesError.backupFailed
      }

      defaults.set(backupData, forKey: Self.backupKey)
      guard defaults.data(forKey: Self.backupKey) == backupData else {
        throw WindowLayoutPreferencesError.backupFailed
      }
    }

    let defaultSettings = WindowLayoutSettings()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let defaultData = try encoder.encode(
      Envelope(schemaVersion: Self.schemaVersion, settings: defaultSettings)
    )
    defaults.set(defaultData, forKey: Self.storageKey)

    guard let readback = defaults.object(forKey: Self.storageKey) as? Data,
      readback == defaultData
    else {
      enterRecovery(reason: "重置默认配置后读回校验失败，已保持停用。")
      throw WindowLayoutPreferencesError.invalidSettings("重置默认配置后校验失败")
    }

    baseline = try captureRaw(readback)
    settings = defaultSettings
    requiresRecovery = false
    recoveryReason = nil
    revision &+= 1
    onStateDidChange?()
  }

  private func loadFromDefaults() {
    guard let rawObject = defaults.object(forKey: Self.storageKey) else {
      baseline = nil
      settings = WindowLayoutSettings()
      requiresRecovery = false
      recoveryReason = nil
      return
    }

    let capturedBaseline = try? captureRaw(rawObject)
    guard let data = rawObject as? Data else {
      baseline = capturedBaseline
      settings = WindowLayoutSettings()
      requiresRecovery = true
      recoveryReason = "存储值类型无效（非 JSON Data），已保留原始值。"
      return
    }

    do {
      let decoded = try Self.decodeAndValidate(data)
      baseline = capturedBaseline
      settings = decoded
      requiresRecovery = false
      recoveryReason = nil
    } catch {
      baseline = capturedBaseline
      settings = WindowLayoutSettings()
      requiresRecovery = true
      recoveryReason = error.localizedDescription
    }
  }

  private func enterRecovery(reason: String) {
    baseline = try? captureRaw(defaults.object(forKey: Self.storageKey))
    settings = WindowLayoutSettings()
    requiresRecovery = true
    recoveryReason = reason
    revision &+= 1
    onStateDidChange?()
  }

  private func captureRaw(_ object: Any?) throws -> Data? {
    guard let object else { return nil }
    do {
      return try PropertyListSerialization.data(
        fromPropertyList: object, format: .binary, options: 0
      )
    } catch {
      throw WindowLayoutPreferencesError.invalidSettings("无法序列化当前存储值")
    }
  }

  private struct Envelope: Codable {
    let schemaVersion: Int
    let settings: WindowLayoutSettings
  }

  static func decodeAndValidate(_ data: Data) throws -> WindowLayoutSettings {
    try WindowLayoutStrictJSONValidator.validateEnvelope(
      data,
      expectedSchemaVersion: schemaVersion,
      maximumBytes: maxStoredBytes
    )
    let envelope: Envelope
    do {
      envelope = try JSONDecoder().decode(Envelope.self, from: data)
    } catch let error as WindowLayoutPreferencesError {
      throw error
    } catch {
      throw WindowLayoutPreferencesError.invalidSettings("JSON 结构解码失败")
    }
    guard envelope.schemaVersion == schemaVersion else {
      throw WindowLayoutPreferencesError.invalidSettings("不支持的 schemaVersion: \(envelope.schemaVersion)")
    }
    try envelope.settings.validate()
    return envelope.settings
  }
}

/// Pure-Swift RFC 8259 raw UTF-8 JSON parser and schema pre-validator.
/// Intentionally does NOT use `JSONSerialization` because it silently overwrites duplicate keys.
enum WindowLayoutStrictJSONValidator {
  private static let maxDepth = 8
  private static let rootKeys: Set<String> = ["schemaVersion", "settings"]
  private static let requiredSettingsKeys: Set<String> = [
    "enabled",
    "pickerEnabled",
    "pickerShortcut",
    "previewEnabled",
    "sideRepeatCyclesThirds",
    "screenGap",
    "windowGap",
    "reserveStageManagerStrip",
    "bindings",
    "ignoredBundleIdentifiers",
  ]
  private static let optionalSettingsKeys: Set<String> = ["cycleMode"]
  private static let shortcutKeys: Set<String> = [
    "keyCode", "command", "shift", "option", "control",
  ]

  static func validateEnvelope(
    _ data: Data,
    expectedSchemaVersion: Int,
    maximumBytes: Int
  ) throws {
    guard !data.isEmpty else {
      throw WindowLayoutPreferencesError.invalidSettings("配置数据为空")
    }
    guard data.count <= maximumBytes else {
      throw WindowLayoutPreferencesError.invalidSettings("配置超过 64 KiB 上限")
    }
    let bytes = Array(data)
    // Reject UTF-8 BOM
    if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
      throw WindowLayoutPreferencesError.invalidSettings("不允许包含 UTF-8 BOM")
    }
    guard String(bytes: bytes, encoding: .utf8) != nil else {
      throw WindowLayoutPreferencesError.invalidSettings("非法 UTF-8 编码")
    }

    var parser = Parser(bytes: bytes)
    let root = try parser.parseValue(depth: 0)
    parser.skipWhitespace()
    guard parser.isAtEnd else {
      throw WindowLayoutPreferencesError.invalidSettings("JSON 末尾存在多余内容")
    }

    try validateRoot(root, expectedSchemaVersion: expectedSchemaVersion)
  }

  private static func validateRoot(_ value: JSONValue, expectedSchemaVersion: Int) throws {
    let fields = try requireExactObject(value, expectedKeys: rootKeys, context: "根对象")
    let version = try requireExactInt(fields["schemaVersion"]!, context: "schemaVersion")
    guard version == expectedSchemaVersion else {
      throw WindowLayoutPreferencesError.invalidSettings("不支持的 schemaVersion: \(version)")
    }
    try validateSettings(fields["settings"]!)
  }

  private static func validateSettings(_ value: JSONValue) throws {
    let fields = try requireObject(
      value,
      requiredKeys: requiredSettingsKeys,
      optionalKeys: optionalSettingsKeys,
      context: "settings"
    )
    try requireBool(fields["enabled"]!, context: "settings.enabled")
    try requireBool(fields["pickerEnabled"]!, context: "settings.pickerEnabled")
    try validateShortcut(fields["pickerShortcut"]!, context: "settings.pickerShortcut")
    try requireBool(fields["previewEnabled"]!, context: "settings.previewEnabled")
    try requireBool(fields["sideRepeatCyclesThirds"]!, context: "settings.sideRepeatCyclesThirds")
    if let rawCycleMode = fields["cycleMode"] {
      guard case .string(let modeString) = rawCycleMode,
        WindowLayoutCycleMode(rawValue: modeString) != nil
      else {
        throw WindowLayoutPreferencesError.invalidSettings("settings.cycleMode 值无效")
      }
    }
    let screenGap = try requireFiniteNumber(fields["screenGap"]!, context: "settings.screenGap")
    guard (0...WindowLayoutSettings.maxScreenGap).contains(screenGap) else {
      throw WindowLayoutPreferencesError.invalidSettings("screenGap 超出有效范围 (0...32)")
    }
    let windowGap = try requireFiniteNumber(fields["windowGap"]!, context: "settings.windowGap")
    guard (0...WindowLayoutSettings.maxWindowGap).contains(windowGap) else {
      throw WindowLayoutPreferencesError.invalidSettings("windowGap 超出有效范围 (0...32)")
    }
    try requireBool(fields["reserveStageManagerStrip"]!, context: "settings.reserveStageManagerStrip")

    guard case .object(let bindings) = fields["bindings"]! else {
      throw WindowLayoutPreferencesError.invalidSettings("settings.bindings 必须是 JSON 对象")
    }
    for (actionKey, shortcutValue) in bindings {
      guard WindowLayoutAction(rawValue: actionKey) != nil else {
        throw WindowLayoutPreferencesError.invalidSettings("未知布局动作键: \(actionKey)")
      }
      try validateShortcut(shortcutValue, context: "settings.bindings.\(actionKey)")
    }

    guard case .array(let ignored) = fields["ignoredBundleIdentifiers"]! else {
      throw WindowLayoutPreferencesError.invalidSettings("settings.ignoredBundleIdentifiers 必须是数组")
    }
    guard ignored.count <= WindowLayoutSettings.maxIgnoredBundleIdentifiers else {
      throw WindowLayoutPreferencesError.invalidSettings("忽略应用列表超过上限 (128)")
    }
    for item in ignored {
      guard case .string = item else {
        throw WindowLayoutPreferencesError.invalidSettings("ignoredBundleIdentifiers 元素必须是字符串")
      }
    }
  }

  private static func validateShortcut(_ value: JSONValue, context: String) throws {
    let fields = try requireExactObject(value, expectedKeys: shortcutKeys, context: context)
    let keyCode = try requireExactInt(fields["keyCode"]!, context: "\(context).keyCode")
    guard (0...Int(UInt16.max)).contains(keyCode) else {
      throw WindowLayoutPreferencesError.invalidSettings("\(context).keyCode 超出 UInt16 范围")
    }
    try requireBool(fields["command"]!, context: "\(context).command")
    try requireBool(fields["shift"]!, context: "\(context).shift")
    try requireBool(fields["option"]!, context: "\(context).option")
    try requireBool(fields["control"]!, context: "\(context).control")
  }

  private static func requireExactObject(
    _ value: JSONValue,
    expectedKeys: Set<String>,
    context: String
  ) throws -> [String: JSONValue] {
    try requireObject(value, requiredKeys: expectedKeys, optionalKeys: [], context: context)
  }

  private static func requireObject(
    _ value: JSONValue,
    requiredKeys: Set<String>,
    optionalKeys: Set<String>,
    context: String
  ) throws -> [String: JSONValue] {
    guard case .object(let fields) = value else {
      throw WindowLayoutPreferencesError.invalidSettings("\(context) 必须是 JSON 对象")
    }
    let actualKeys = Set(fields.keys)
    let allowedKeys = requiredKeys.union(optionalKeys)
    let unknown = actualKeys.subtracting(allowedKeys)
    if let first = unknown.sorted().first {
      throw WindowLayoutPreferencesError.invalidSettings("\(context) 包含未知字段: \(first)")
    }
    let missing = requiredKeys.subtracting(actualKeys)
    if let first = missing.sorted().first {
      throw WindowLayoutPreferencesError.invalidSettings("\(context) 缺少必需字段: \(first)")
    }
    return fields
  }

  private static func requireBool(_ value: JSONValue, context: String) throws {
    guard case .bool = value else {
      throw WindowLayoutPreferencesError.invalidSettings("\(context) 必须是布尔值")
    }
  }

  private static func requireExactInt(_ value: JSONValue, context: String) throws -> Int {
    guard case .number(let raw, let isInteger) = value,
      isInteger,
      let parsed = Int(raw)
    else {
      throw WindowLayoutPreferencesError.invalidSettings("\(context) 必须是整数")
    }
    return parsed
  }

  private static func requireFiniteNumber(_ value: JSONValue, context: String) throws -> Double {
    guard case .number(let raw, _) = value,
      let parsed = Double(raw),
      parsed.isFinite
    else {
      throw WindowLayoutPreferencesError.invalidSettings("\(context) 必须是有限数字")
    }
    return parsed
  }

  private enum JSONValue {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(raw: String, isInteger: Bool)
    case bool(Bool)
  }

  private struct Parser {
    let bytes: [UInt8]
    var index = 0

    var isAtEnd: Bool { index >= bytes.count }

    mutating func skipWhitespace() {
      while index < bytes.count {
        switch bytes[index] {
        case 0x20, 0x09, 0x0A, 0x0D:
          index += 1
        default:
          return
        }
      }
    }

    mutating func parseValue(depth: Int) throws -> JSONValue {
      skipWhitespace()
      guard depth <= maxDepth else {
        throw WindowLayoutPreferencesError.invalidSettings("JSON 嵌套深度超过上限")
      }
      guard index < bytes.count else {
        throw WindowLayoutPreferencesError.invalidSettings("JSON 意外结束")
      }
      switch bytes[index] {
      case 0x7B: // {
        return try parseObject(depth: depth + 1)
      case 0x5B: // [
        return try parseArray(depth: depth + 1)
      case 0x22: // "
        return .string(try parseString())
      case 0x74: // t
        try expectLiteral("true")
        return .bool(true)
      case 0x66: // f
        try expectLiteral("false")
        return .bool(false)
      case 0x6E: // n
        try expectLiteral("null")
        throw WindowLayoutPreferencesError.invalidSettings("不允许显式 null 值")
      case 0x2D, 0x30...0x39:
        return try parseNumber()
      default:
        throw WindowLayoutPreferencesError.invalidSettings("JSON 包含非法字符")
      }
    }

    private mutating func parseObject(depth: Int) throws -> JSONValue {
      index += 1 // skip '{'
      skipWhitespace()
      var result: [String: JSONValue] = [:]
      if consume(0x7D) { // '}'
        return .object(result)
      }
      while true {
        skipWhitespace()
        guard index < bytes.count, bytes[index] == 0x22 else {
          throw WindowLayoutPreferencesError.invalidSettings("JSON 对象键必须是字符串")
        }
        let key = try parseString()
        guard result[key] == nil else {
          throw WindowLayoutPreferencesError.invalidSettings("检测到重复键: \(key)")
        }
        skipWhitespace()
        guard consume(0x3A) else { // ':'
          throw WindowLayoutPreferencesError.invalidSettings("JSON 对象键后缺少冒号")
        }
        let value = try parseValue(depth: depth)
        result[key] = value
        skipWhitespace()
        if consume(0x7D) { // '}'
          return .object(result)
        }
        guard consume(0x2C) else { // ','
          throw WindowLayoutPreferencesError.invalidSettings("JSON 对象缺少逗号或结束符")
        }
      }
    }

    private mutating func parseArray(depth: Int) throws -> JSONValue {
      index += 1 // skip '['
      skipWhitespace()
      var result: [JSONValue] = []
      if consume(0x5D) { // ']'
        return .array(result)
      }
      while true {
        let value = try parseValue(depth: depth)
        result.append(value)
        skipWhitespace()
        if consume(0x5D) { // ']'
          return .array(result)
        }
        guard consume(0x2C) else { // ','
          throw WindowLayoutPreferencesError.invalidSettings("JSON 数组缺少逗号或结束符")
        }
      }
    }

    private mutating func parseString() throws -> String {
      guard consume(0x22) else { // '"'
        throw WindowLayoutPreferencesError.invalidSettings("预期字符串起始引号")
      }
      var scalars = String.UnicodeScalarView()
      while index < bytes.count {
        let byte = bytes[index]
        if byte == 0x22 { // closing '"'
          index += 1
          return String(scalars)
        }
        if byte < 0x20 {
          throw WindowLayoutPreferencesError.invalidSettings("JSON 字符串包含未转义控制字符")
        }
        if byte == 0x5C { // '\\'
          index += 1
          guard index < bytes.count else {
            throw WindowLayoutPreferencesError.invalidSettings("JSON 字符串转义意外结束")
          }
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
            let codeUnit = try parseHex4()
            if (0xD800...0xDBFF).contains(codeUnit) {
              guard consume(0x5C), consume(0x75) else {
                throw WindowLayoutPreferencesError.invalidSettings("JSON 字符串包含孤立高代理项")
              }
              let low = try parseHex4()
              guard (0xDC00...0xDFFF).contains(low) else {
                throw WindowLayoutPreferencesError.invalidSettings("JSON 字符串代理项对无效")
              }
              let combined =
                0x10000
                + ((UInt32(codeUnit) - 0xD800) << 10)
                + (UInt32(low) - 0xDC00)
              guard let scalar = UnicodeScalar(combined) else {
                throw WindowLayoutPreferencesError.invalidSettings("无效 Unicode 代理项标量")
              }
              scalars.append(scalar)
            } else if (0xDC00...0xDFFF).contains(codeUnit) {
              throw WindowLayoutPreferencesError.invalidSettings("JSON 字符串包含孤立低代理项")
            } else {
              guard let scalar = UnicodeScalar(codeUnit) else {
                throw WindowLayoutPreferencesError.invalidSettings("无效 Unicode 转义标量")
              }
              scalars.append(scalar)
            }
          default:
            throw WindowLayoutPreferencesError.invalidSettings("JSON 字符串包含非法转义序列")
          }
          continue
        }

        // Decode raw UTF-8 scalar directly (no JSONSerialization).
        let scalar = try decodeUTF8Scalar()
        scalars.append(scalar)
      }
      throw WindowLayoutPreferencesError.invalidSettings("JSON 字符串未闭合")
    }

    private mutating func decodeUTF8Scalar() throws -> UnicodeScalar {
      let b0 = bytes[index]
      if b0 < 0x80 {
        index += 1
        return UnicodeScalar(b0)
      }
      let length: Int
      if b0 & 0xE0 == 0xC0 {
        length = 2
      } else if b0 & 0xF0 == 0xE0 {
        length = 3
      } else if b0 & 0xF8 == 0xF0 {
        length = 4
      } else {
        throw WindowLayoutPreferencesError.invalidSettings("非法 UTF-8 起始字节")
      }
      guard index + length <= bytes.count else {
        throw WindowLayoutPreferencesError.invalidSettings("UTF-8 序列被截断")
      }
      let slice = bytes[index..<(index + length)]
      guard let text = String(bytes: slice, encoding: .utf8),
        let scalar = text.unicodeScalars.first,
        text.unicodeScalars.count == 1
      else {
        throw WindowLayoutPreferencesError.invalidSettings("非法 UTF-8 字节序列")
      }
      index += length
      return scalar
    }

    private mutating func parseHex4() throws -> UInt16 {
      guard index + 4 <= bytes.count else {
        throw WindowLayoutPreferencesError.invalidSettings("Unicode 转义长度不足")
      }
      var value: UInt16 = 0
      for _ in 0..<4 {
        let byte = bytes[index]
        index += 1
        let digit: UInt16
        switch byte {
        case 0x30...0x39: digit = UInt16(byte - 0x30)
        case 0x41...0x46: digit = UInt16(byte - 0x41 + 10)
        case 0x61...0x66: digit = UInt16(byte - 0x61 + 10)
        default:
          throw WindowLayoutPreferencesError.invalidSettings("Unicode 转义包含非十六进制字符")
        }
        value = (value << 4) | digit
      }
      return value
    }

    private mutating func parseNumber() throws -> JSONValue {
      let start = index
      if index < bytes.count, bytes[index] == 0x2D { // '-'
        index += 1
      }
      guard index < bytes.count else {
        throw WindowLayoutPreferencesError.invalidSettings("JSON 数字意外结束")
      }
      if bytes[index] == 0x30 {
        index += 1
        if index < bytes.count, (0x30...0x39).contains(bytes[index]) {
          throw WindowLayoutPreferencesError.invalidSettings("JSON 数字不允许前导零")
        }
      } else if (0x31...0x39).contains(bytes[index]) {
        while index < bytes.count, (0x30...0x39).contains(bytes[index]) {
          index += 1
        }
      } else {
        throw WindowLayoutPreferencesError.invalidSettings("JSON 数字语法无效")
      }

      var isInteger = true
      if index < bytes.count, bytes[index] == 0x2E { // '.'
        isInteger = false
        index += 1
        let fracStart = index
        while index < bytes.count, (0x30...0x39).contains(bytes[index]) {
          index += 1
        }
        guard index > fracStart else {
          throw WindowLayoutPreferencesError.invalidSettings("JSON 小数点后缺少数字")
        }
      }
      if index < bytes.count, bytes[index] == 0x65 || bytes[index] == 0x45 { // 'e' / 'E'
        isInteger = false
        index += 1
        if index < bytes.count, bytes[index] == 0x2B || bytes[index] == 0x2D { // '+' / '-'
          index += 1
        }
        let expStart = index
        while index < bytes.count, (0x30...0x39).contains(bytes[index]) {
          index += 1
        }
        guard index > expStart else {
          throw WindowLayoutPreferencesError.invalidSettings("JSON 指数部分缺少数字")
        }
      }

      guard let raw = String(bytes: bytes[start..<index], encoding: .utf8),
        let parsed = Double(raw),
        parsed.isFinite
      else {
        throw WindowLayoutPreferencesError.invalidSettings("JSON 数字非有限或无效")
      }
      return .number(raw: raw, isInteger: isInteger)
    }

    private mutating func expectLiteral(_ literal: String) throws {
      let expected = Array(literal.utf8)
      guard index + expected.count <= bytes.count else {
        throw WindowLayoutPreferencesError.invalidSettings("JSON 字面量意外结束")
      }
      for offset in 0..<expected.count {
        guard bytes[index + offset] == expected[offset] else {
          throw WindowLayoutPreferencesError.invalidSettings("JSON 字面量无效")
        }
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
