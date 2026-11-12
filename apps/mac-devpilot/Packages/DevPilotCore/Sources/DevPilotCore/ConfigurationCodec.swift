internal import CYaml
import Foundation
import Yams

/// Display-only metadata. It is never a partially accepted executable service definition.
public struct UnsupportedServiceSummary: Equatable, Sendable, Identifiable {
  public let id: String
  public let name: String
  public let kind: String
}

public struct ConfigurationDocumentInspection: Equatable, Sendable {
  public let schemaVersion: Int
  public let services: [UnsupportedServiceSummary]
}

public enum ConfigurationCodec {
  fileprivate static let maximumInputBytes = 1_048_576
  fileprivate static let maximumEvents = 50_000
  fileprivate static let maximumDepth = 32

  public static func decode(_ data: Data) throws -> DevPilotConfiguration {
    try YAMLInputPreflight.validate(data)
    do {
      // The parser owns anchors. Keep it alive through Node validation and decoding.
      let parser = try Parser(yaml: data, resolver: .default, encoding: .utf8)
      return try withExtendedLifetime(parser) {
        guard let node = try parser.singleRoot() else { throw ConfigurationError.decodingFailed }
        try validate(node: node, depth: 0)
        let configuration = try YAMLDecoder().decode(DevPilotConfiguration.self, from: node)
        try ConfigurationValidator.validate(configuration)
        return configuration
      }
    } catch let error as ConfigurationError {
      throw error
    } catch let error as YamlError {
      if case .duplicatedKeysInMapping = error { throw ConfigurationError.duplicateYAMLKey }
      throw ConfigurationError.decodingFailed
    } catch {
      throw ConfigurationError.decodingFailed
    }
  }

  public static func encode(_ configuration: DevPilotConfiguration) throws -> Data {
    try ConfigurationValidator.validate(configuration)
    do {
      return Data(try YAMLEncoder().encode(configuration).utf8)
    } catch {
      throw ConfigurationError.encodingFailed
    }
  }

  /// Inspect only bounded labels after the same YAML preflight as strict decoding.
  /// Unknown drivers/versions can be shown read-only without admitting their command fields.
  public static func inspectDocument(_ data: Data) throws -> ConfigurationDocumentInspection {
    try YAMLInputPreflight.validate(data)
    do {
      let parser = try Parser(yaml: data, resolver: .default, encoding: .utf8)
      return try withExtendedLifetime(parser) {
        guard let node = try parser.singleRoot(), node.mapping != nil else {
          throw ConfigurationError.decodingFailed
        }
        try validate(node: node, depth: 0)
        guard let version = node["schemaVersion"]?.int else {
          throw ConfigurationError.decodingFailed
        }
        guard let services = node["services"]?.sequence, services.count <= 1_000 else {
          if node["services"] == nil {
            return ConfigurationDocumentInspection(schemaVersion: version, services: [])
          }
          throw ConfigurationError.decodingFailed
        }
        var ids = Set<String>()
        let summaries = try services.map { entry -> UnsupportedServiceSummary in
          guard entry.mapping != nil, let id = entry["id"]?.string,
            CatalogStorageValidation.validIdentifier(id), ids.insert(id).inserted,
            let kind = entry["kind"]?.string, CatalogStorageValidation.validIdentifier(kind),
            let name = entry["name"]?.string, (1...256).contains(name.utf8.count),
            !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
          else { throw ConfigurationError.decodingFailed }
          return UnsupportedServiceSummary(id: id, name: name, kind: kind)
        }
        return ConfigurationDocumentInspection(schemaVersion: version, services: summaries)
      }
    } catch let error as ConfigurationError {
      throw error
    } catch {
      throw ConfigurationError.decodingFailed
    }
  }

  private static func validate(node: Node, depth: Int) throws {
    guard depth <= maximumDepth else { throw ConfigurationError.inputTooComplex }
    guard node.anchor == nil else { throw ConfigurationError.unsupportedYAMLConstruct }

    switch node {
    case .alias:
      throw ConfigurationError.unsupportedYAMLConstruct
    case .scalar:
      return
    case .sequence(let sequence):
      for child in sequence {
        try validate(node: child, depth: depth + 1)
      }
    case .mapping(let mapping):
      var keys = Set<String>()
      for pair in mapping {
        guard case .scalar = pair.key, pair.key.tag == Tag(.str), let key = pair.key.string else {
          throw ConfigurationError.unsupportedYAMLConstruct
        }
        guard keys.insert(key).inserted else { throw ConfigurationError.duplicateYAMLKey }
        try validate(node: pair.key, depth: depth + 1)
        try validate(node: pair.value, depth: depth + 1)
      }
    }
  }
}

private enum YAMLInputPreflight {
  static func validate(_ data: Data) throws {
    guard !data.isEmpty, data.count <= ConfigurationCodec.maximumInputBytes else {
      throw ConfigurationError.inputTooLarge
    }

    var parser = yaml_parser_t()
    guard yaml_parser_initialize(&parser) == 1 else { throw ConfigurationError.decodingFailed }
    defer { yaml_parser_delete(&parser) }
    yaml_parser_set_encoding(&parser, YAML_UTF8_ENCODING)

    try data.withUnsafeBytes { rawBuffer in
      guard let bytes = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else {
        throw ConfigurationError.decodingFailed
      }
      yaml_parser_set_input_string(&parser, bytes, rawBuffer.count)
      try consumeEvents(parser: &parser)
    }
  }

  private static func consumeEvents(parser: inout yaml_parser_t) throws {
    var documentCount = 0
    var eventCount = 0
    var depth = 0

    while true {
      var event = yaml_event_t()
      guard yaml_parser_parse(&parser, &event) == 1 else { throw ConfigurationError.decodingFailed }
      defer { yaml_event_delete(&event) }

      eventCount += 1
      guard eventCount <= ConfigurationCodec.maximumEvents else {
        throw ConfigurationError.inputTooComplex
      }

      switch event.type {
      case YAML_DOCUMENT_START_EVENT:
        documentCount += 1
        guard documentCount == 1 else { throw ConfigurationError.unsupportedYAMLConstruct }
      case YAML_ALIAS_EVENT:
        throw ConfigurationError.unsupportedYAMLConstruct
      case YAML_SCALAR_EVENT:
        guard event.data.scalar.anchor == nil, event.data.scalar.tag == nil else {
          throw ConfigurationError.unsupportedYAMLConstruct
        }
      case YAML_SEQUENCE_START_EVENT:
        guard event.data.sequence_start.anchor == nil, event.data.sequence_start.tag == nil else {
          throw ConfigurationError.unsupportedYAMLConstruct
        }
        depth += 1
        guard depth <= ConfigurationCodec.maximumDepth else {
          throw ConfigurationError.inputTooComplex
        }
      case YAML_MAPPING_START_EVENT:
        guard event.data.mapping_start.anchor == nil, event.data.mapping_start.tag == nil else {
          throw ConfigurationError.unsupportedYAMLConstruct
        }
        depth += 1
        guard depth <= ConfigurationCodec.maximumDepth else {
          throw ConfigurationError.inputTooComplex
        }
      case YAML_SEQUENCE_END_EVENT, YAML_MAPPING_END_EVENT:
        depth -= 1
        guard depth >= 0 else { throw ConfigurationError.decodingFailed }
      case YAML_STREAM_END_EVENT:
        guard documentCount == 1, depth == 0 else { throw ConfigurationError.decodingFailed }
        return
      default:
        break
      }
    }
  }
}
