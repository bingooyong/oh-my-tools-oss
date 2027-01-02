import Foundation

/// Bounded duplicate-key/depth preflight for local preference and approval envelopes.
/// The normal JSON decoder still validates scalar syntax and exact field types afterward.
struct CatalogJSONPreflight {
  private let bytes: [UInt8]
  private let allowFractionalNumbers: Bool
  private var index = 0

  static func validate(_ data: Data, maximumBytes: Int, allowFractionalNumbers: Bool = false) throws {
    guard !data.isEmpty, data.count <= maximumBytes, String(data: data, encoding: .utf8) != nil
    else {
      throw ServiceCatalogPreferencesError.invalidStoredValue
    }
    var parser = CatalogJSONPreflight(bytes: Array(data), allowFractionalNumbers: allowFractionalNumbers)
    try parser.value(depth: 0)
    parser.whitespace()
    guard parser.index == parser.bytes.count else {
      throw ServiceCatalogPreferencesError.invalidStoredValue
    }
  }

  private mutating func value(depth: Int) throws {
    whitespace()
    guard depth <= 8, index < bytes.count else {
      throw ServiceCatalogPreferencesError.invalidStoredValue
    }
    switch bytes[index] {
    case 123:
      index += 1
      whitespace()
      if consume(125) { return }
      var keys = Set<String>()
      while true {
        let key = try string()
        guard keys.insert(key).inserted else {
          throw ServiceCatalogPreferencesError.invalidStoredValue
        }
        whitespace()
        guard consume(58) else { throw ServiceCatalogPreferencesError.invalidStoredValue }
        try value(depth: depth + 1)
        whitespace()
        if consume(125) { return }
        guard consume(44) else { throw ServiceCatalogPreferencesError.invalidStoredValue }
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
        guard consume(44) else { throw ServiceCatalogPreferencesError.invalidStoredValue }
      }
    case 34: _ = try string()
    default:
      let start = index
      while index < bytes.count, ![9, 10, 13, 32, 44, 93, 125].contains(bytes[index]) {
        index += 1
      }
      guard index > start else { throw ServiceCatalogPreferencesError.invalidStoredValue }
      if !allowFractionalNumbers, bytes[start] == 45 || (48...57).contains(bytes[start]),
        bytes[start..<index].contains(where: { $0 == 46 || $0 == 69 || $0 == 101 })
      {
        throw ServiceCatalogPreferencesError.invalidStoredValue
      }
    }
  }

  private mutating func string() throws -> String {
    let start = index
    guard consume(34) else { throw ServiceCatalogPreferencesError.invalidStoredValue }
    while index < bytes.count {
      let byte = bytes[index]
      index += 1
      if byte == 92 {
        guard index < bytes.count else { throw ServiceCatalogPreferencesError.invalidStoredValue }
        index += 1
      } else if byte == 34 {
        guard
          let text = try? JSONSerialization.jsonObject(
            with: Data(bytes[start..<index]), options: .fragmentsAllowed) as? String
        else { throw ServiceCatalogPreferencesError.invalidStoredValue }
        return text
      }
    }
    throw ServiceCatalogPreferencesError.invalidStoredValue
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
