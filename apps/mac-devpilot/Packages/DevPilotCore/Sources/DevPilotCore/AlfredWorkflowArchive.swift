import CryptoKit
import Foundation
import zlib

public struct AlfredWorkflowArchive: Codable, Equatable, Sendable {
  public static let maximumArchiveBytes = 32 * 1024 * 1024

  public let digest: String
  public let name: String
  public let bundleID: String
  public let version: String
  public let nodes: [AlfredWorkflowObject]
  public let edges: [AlfredWorkflowConnection]
  public let variables: [String: String]
  public var createdBy: String? = nil
  public var website: String? = nil

  public static func read(_ data: Data) throws -> Self {
    guard data.count <= maximumArchiveBytes else {
      throw AlfredWorkflowArchiveError.archiveTooLarge
    }
    let plist = try data.withUnsafeBytes { try AlfredWorkflowZIP(bytes: $0).rootPlist() }
    let metadata = try AlfredWorkflowMetadata.read(plist)
    let bundleID = metadata.bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
    // Legacy identity survives repacking and edits to the version, layout, and graph.
    let identity = try JSONEncoder().encode([
      metadata.name, metadata.createdBy ?? "", metadata.website ?? "",
    ])
    return Self(
      digest: digestHex(data), name: metadata.name,
      bundleID: bundleID.isEmpty ? "alfred.legacy.\(digestHex(identity))" : bundleID,
      version: metadata.version, nodes: metadata.nodes, edges: metadata.edges,
      variables: metadata.variables, createdBy: metadata.createdBy, website: metadata.website)
  }

  private static func digestHex(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
}

public struct AlfredWorkflowObject: Codable, Equatable, Sendable {
  public let id: String
  public let type: String
  public let version: Int
  public let x: Double
  public let y: Double
  public let keyword: String?
  public let title: String
  public let subtitle: String
  public let argumentType: Int
  public let withSpace: Bool
  public var inlineScript: WorkflowScript? = nil
  public var scriptLanguageID: Int? = nil
  public var scriptArgumentID: Int? = nil
  public var scriptIsConcurrent: Bool? = nil
  public var scriptFile: String? = nil
  public var rawScript: String? = nil
}

public struct AlfredWorkflowConnection: Codable, Equatable, Sendable {
  public let source: String
  public let destination: String
  public let modifiers: Int
  public let conditional: Bool
  public var modifierSubtext: String? = nil
  public var closesAlfred: Bool? = nil
}

public enum AlfredWorkflowArchiveError: LocalizedError, Equatable, Sendable {
  case archiveTooLarge
  case invalidZIP
  case unsupportedZIP
  case unsafePath
  case duplicatePath
  case archiveLimitsExceeded
  case missingInfoPlist
  case corruptInfoPlist
  case invalidWorkflowMetadata

  public var errorDescription: String? {
    switch self {
    case .archiveTooLarge: "The Alfred workflow archive exceeds 32 MiB."
    case .invalidZIP: "The Alfred workflow archive has inconsistent ZIP records."
    case .unsupportedZIP: "The archive uses unsupported ZIP compression, flags, or entry types."
    case .unsafePath: "The archive contains an unsafe entry path."
    case .duplicatePath: "The archive contains duplicate or conflicting entry paths."
    case .archiveLimitsExceeded: "The archive exceeds an Alfred workflow import limit."
    case .missingInfoPlist: "The archive is missing a root info.plist file."
    case .corruptInfoPlist: "The archive's info.plist failed decompression or integrity validation."
    case .invalidWorkflowMetadata:
      "The archive's info.plist does not contain valid Alfred workflow metadata."
    }
  }
}

private struct AlfredWorkflowZIP {
  private static let maximumEntries = 2_048
  private static let maximumExpandedBytes = 128 * 1024 * 1024
  private static let maximumEntryBytes = 64 * 1024 * 1024
  private static let maximumPlistBytes = 2 * 1024 * 1024
  private static let descriptorFlag = 0x0008

  private struct Entry {
    let path: String
    let nameBytes: Range<Int>
    let isDirectory: Bool
    let method: Int
    let flags: Int
    let checksum: Int
    let compressedSize: Int
    let expandedSize: Int
    let localOffset: Int

    var usesDescriptor: Bool { flags & AlfredWorkflowZIP.descriptorFlag != 0 }
  }

  let bytes: UnsafeRawBufferPointer

  func rootPlist() throws -> Data {
    let end = try endOfCentralDirectory()
    let count = u16(end + 10)
    let centralOffset = u32(end + 16)
    guard u16(end + 4) == 0, u16(end + 6) == 0, u16(end + 8) == count,
      count != 0xffff, centralOffset != 0xffff_ffff, u32(end + 12) != 0xffff_ffff
    else { throw AlfredWorkflowArchiveError.unsupportedZIP }
    guard count <= Self.maximumEntries else {
      throw AlfredWorkflowArchiveError.archiveLimitsExceeded
    }
    guard centralOffset + u32(end + 12) == end else { throw AlfredWorkflowArchiveError.invalidZIP }

    var entries: [Entry] = []
    var explicitPaths: [String: Bool] = [:]
    var directories: Set<String> = []
    var expandedTotal = 0
    var offset = centralOffset
    for _ in 0..<count {
      let entry = try centralEntry(offset: &offset, limit: end)
      try register(entry, explicitPaths: &explicitPaths, directories: &directories)
      expandedTotal += entry.expandedSize
      guard expandedTotal <= Self.maximumExpandedBytes else {
        throw AlfredWorkflowArchiveError.archiveLimitsExceeded
      }
      entries.append(entry)
    }
    guard offset == end else { throw AlfredWorkflowArchiveError.invalidZIP }

    // Central-directory order can differ from physical local-record order.
    entries.sort { $0.localOffset < $1.localOffset }
    guard (entries.first?.localOffset ?? centralOffset) == 0 else {
      throw AlfredWorkflowArchiveError.invalidZIP
    }
    var plist: (Entry, Range<Int>)?
    for index in entries.indices {
      let entry = entries[index]
      let next = index + 1
      let recordEnd = next < entries.count ? entries[next].localOffset : centralOffset
      let payload = try localPayload(for: entry, recordEnd: recordEnd)
      if entry.path == "info.plist", !entry.isDirectory {
        plist = (entry, payload)
      }
    }
    guard let (entry, payload) = plist else { throw AlfredWorkflowArchiveError.missingInfoPlist }
    return try readPlist(entry, payload: payload)
  }

  private func endOfCentralDirectory() throws -> Int {
    let length = 22
    guard bytes.count >= length else { throw AlfredWorkflowArchiveError.invalidZIP }
    let last = bytes.count - length
    for offset in stride(from: last, through: max(0, last - 0xffff), by: -1) {
      if u32(offset) == 0x0605_4b50, offset + length + u16(offset + 20) == bytes.count {
        return offset
      }
    }
    throw AlfredWorkflowArchiveError.invalidZIP
  }

  private func centralEntry(offset: inout Int, limit: Int) throws -> Entry {
    guard offset + 46 <= limit, u32(offset) == 0x0201_4b50 else {
      throw AlfredWorkflowArchiveError.invalidZIP
    }
    let flags = u16(offset + 8)
    let method = u16(offset + 10)
    let checksum = u32(offset + 16)
    let compressed = u32(offset + 20)
    let expanded = u32(offset + 24)
    let disk = u16(offset + 34)
    let attributes = u32(offset + 38)
    let localOffset = u32(offset + 42)
    let nameStart = offset + 46
    let nameEnd = nameStart + u16(offset + 28)
    let extraEnd = nameEnd + u16(offset + 30)
    let next = extraEnd + u16(offset + 32)
    let allowedFlags = 0x0800 | Self.descriptorFlag | (method == 8 ? 0x0006 : 0)
    guard next <= limit, localOffset < limit else { throw AlfredWorkflowArchiveError.invalidZIP }
    guard [0, 8].contains(method), flags & ~allowedFlags == 0, disk == 0,
      compressed != 0xffff_ffff, expanded != 0xffff_ffff
    else { throw AlfredWorkflowArchiveError.unsupportedZIP }
    guard expanded <= Self.maximumEntryBytes else {
      throw AlfredWorkflowArchiveError.archiveLimitsExceeded
    }
    guard method != 0 || compressed == expanded, method != 8 || compressed > 0 else {
      throw AlfredWorkflowArchiveError.invalidZIP
    }

    let nameBytes = nameStart..<nameEnd
    let path = try readPath(nameBytes)
    let isDirectory = bytes[nameEnd - 1] == 0x2f
    // UNIX file types are in the high word. Reject reparse points independently of the host marker.
    let unixType = (attributes >> 28) & 0x0f
    guard unixType == 0 || unixType == (isDirectory ? 4 : 8),
      attributes & 0x0400 == 0, isDirectory || attributes & 0x10 == 0
    else { throw AlfredWorkflowArchiveError.unsupportedZIP }
    guard !isDirectory || (expanded == 0 && checksum == 0) else {
      throw AlfredWorkflowArchiveError.invalidZIP
    }
    try validateExtras(nameEnd..<extraEnd, nameBytes: nameBytes)
    offset = next
    return Entry(
      path: path, nameBytes: nameBytes, isDirectory: isDirectory, method: method, flags: flags,
      checksum: checksum, compressedSize: compressed, expandedSize: expanded,
      localOffset: localOffset)
  }

  private func readPath(_ range: Range<Int>) throws -> String {
    guard !range.isEmpty, range.count <= 1_024,
      let path = String(bytes: bytes[range], encoding: .utf8),
      !path.utf8.contains(0x5c), !path.utf8.contains(0x3a),
      !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { throw AlfredWorkflowArchiveError.unsafePath }
    let pathBytes = path.utf8
    let relative = pathBytes.last == 0x2f ? pathBytes.dropLast() : pathBytes[...]
    let components = relative.split(separator: 0x2f, omittingEmptySubsequences: false)
    guard !components.isEmpty, components.count <= 32,
      components.allSatisfy({ !$0.isEmpty && $0.last != 0x2e && $0.last != 0x20 })
    else { throw AlfredWorkflowArchiveError.unsafePath }
    return path
  }

  private func register(
    _ entry: Entry, explicitPaths: inout [String: Bool], directories: inout Set<String>
  ) throws {
    let relative =
      entry.isDirectory ? String(decoding: entry.path.utf8.dropLast(), as: UTF8.self) : entry.path
    let path = relative
      .precomposedStringWithCanonicalMapping
      .folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    guard explicitPaths[path] == nil, entry.isDirectory || !directories.contains(path) else {
      throw AlfredWorkflowArchiveError.duplicatePath
    }
    explicitPaths[path] = entry.isDirectory
    let pathBytes = path.utf8
    for separator in pathBytes.indices where pathBytes[separator] == 0x2f {
      let parent = String(decoding: pathBytes[..<separator], as: UTF8.self)
      guard explicitPaths[parent] != false else { throw AlfredWorkflowArchiveError.duplicatePath }
      directories.insert(parent)
    }
  }

  private func validateExtras(_ range: Range<Int>, nameBytes: Range<Int>) throws {
    var offset = range.lowerBound
    while offset < range.upperBound {
      guard offset + 4 <= range.upperBound else { throw AlfredWorkflowArchiveError.invalidZIP }
      let type = u16(offset)
      let body = offset + 4
      let end = body + u16(offset + 2)
      guard end <= range.upperBound else { throw AlfredWorkflowArchiveError.invalidZIP }
      switch type {
      case 0x0001, 0x000d, 0x756e:  // ZIP64 and UNIX extra fields that can encode links.
        throw AlfredWorkflowArchiveError.unsupportedZIP
      case 0x7075:  // The Info-ZIP Unicode path must not define a second interpretation.
        guard body + 5 <= end, bytes[body] == 1,
          bytes[(body + 5)..<end].elementsEqual(bytes[nameBytes]),
          u32(body + 1) == Int(crc32(0, pointer(at: nameBytes.lowerBound), uInt(nameBytes.count)))
        else { throw AlfredWorkflowArchiveError.unsafePath }
      default:
        break
      }
      offset = end
    }
  }

  private func localPayload(for entry: Entry, recordEnd: Int) throws -> Range<Int> {
    let offset = entry.localOffset
    guard offset + 30 <= recordEnd, u32(offset) == 0x0403_4b50,
      u16(offset + 6) == entry.flags, u16(offset + 8) == entry.method
    else { throw AlfredWorkflowArchiveError.invalidZIP }
    let nameStart = offset + 30
    let nameEnd = nameStart + u16(offset + 26)
    let payloadStart = nameEnd + u16(offset + 28)
    let payloadEnd = payloadStart + entry.compressedSize
    guard payloadEnd <= recordEnd, bytes[nameStart..<nameEnd].elementsEqual(bytes[entry.nameBytes])
    else {
      throw AlfredWorkflowArchiveError.invalidZIP
    }
    try validateExtras(nameEnd..<payloadStart, nameBytes: entry.nameBytes)
    let localValues = [u32(offset + 14), u32(offset + 18), u32(offset + 22)]
    let sizes = [entry.checksum, entry.compressedSize, entry.expandedSize]
    if entry.usesDescriptor {
      guard zip(localValues, sizes).allSatisfy({ $0 == 0 || $0 == $1 }) else {
        throw AlfredWorkflowArchiveError.invalidZIP
      }
      // ZIP permits either a 12-byte descriptor or the same descriptor with a 4-byte signature.
      let descriptor: Int
      switch recordEnd - payloadEnd {
      case 12:
        descriptor = payloadEnd
      case 16 where u32(payloadEnd) == 0x0807_4b50:
        descriptor = payloadEnd + 4
      default:
        throw AlfredWorkflowArchiveError.invalidZIP
      }
      guard [u32(descriptor), u32(descriptor + 4), u32(descriptor + 8)] == sizes else {
        throw AlfredWorkflowArchiveError.invalidZIP
      }
    } else {
      guard payloadEnd == recordEnd, localValues == sizes else {
        throw AlfredWorkflowArchiveError.invalidZIP
      }
    }
    return payloadStart..<payloadEnd
  }

  private func readPlist(_ entry: Entry, payload: Range<Int>) throws -> Data {
    guard entry.expandedSize <= Self.maximumPlistBytes else {
      throw AlfredWorkflowArchiveError.archiveLimitsExceeded
    }
    let data: Data
    if entry.method == 0 {
      data = Data(bytes[payload])
    } else {
      var stream = z_stream()
      guard
        inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK
      else {
        throw AlfredWorkflowArchiveError.corruptInfoPlist
      }
      defer { inflateEnd(&stream) }
      stream.next_in = UnsafeMutablePointer(mutating: pointer(at: payload.lowerBound))
      stream.avail_in = uInt(payload.count)
      // An extra byte lets zlib reach the stream end and detects output beyond the declared length.
      var output = Data(count: entry.expandedSize + 1)
      let status = output.withUnsafeMutableBytes { buffer in
        stream.next_out = buffer.baseAddress?.assumingMemoryBound(to: Bytef.self)
        stream.avail_out = uInt(buffer.count)
        return inflate(&stream, Z_FINISH)
      }
      guard status == Z_STREAM_END, stream.avail_in == 0, stream.total_out == entry.expandedSize
      else {
        throw AlfredWorkflowArchiveError.corruptInfoPlist
      }
      output.removeLast()
      data = output
    }
    let checksum = data.withUnsafeBytes { buffer in
      crc32(0, buffer.baseAddress?.assumingMemoryBound(to: Bytef.self), uInt(buffer.count))
    }
    guard checksum == entry.checksum else { throw AlfredWorkflowArchiveError.corruptInfoPlist }
    return data
  }

  private func pointer(at offset: Int) -> UnsafePointer<Bytef>? {
    bytes.baseAddress?.assumingMemoryBound(to: Bytef.self).advanced(by: offset)
  }

  private func u16(_ offset: Int) -> Int {
    Int(UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self)))
  }

  private func u32(_ offset: Int) -> Int {
    Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self)))
  }
}

private struct AlfredWorkflowMetadata: Decodable {
  private static let maximumNodes = 256
  private static let maximumEdges = 1_024
  private static let maximumVariables = 128

  let name: String
  let bundleID: String
  let version: String
  let createdBy: String?
  let website: String?
  let nodes: [AlfredWorkflowObject]
  let edges: [AlfredWorkflowConnection]
  let variables: [String: String]

  private enum CodingKeys: String, CodingKey {
    case name, bundleid, version, createdby, webaddress, objects, connections, uidata, variables
  }

  static func read(_ plist: Data) throws -> Self {
    do {
      let checked: Data
      if plist.starts(with: "bplist00".utf8) {
        try plist.withUnsafeBytes { try AlfredBinaryPlistPreflight(bytes: $0).validate() }
        checked = plist
      } else {
        checked = try AlfredXMLPlistPreflight.validate(plist)
      }
      return try PropertyListDecoder().decode(Self.self, from: checked)
    } catch let error as AlfredWorkflowArchiveError {
      throw error
    } catch {
      throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
    }
  }

  init(from decoder: Decoder) throws {
    let root = try decoder.container(keyedBy: CodingKeys.self)
    name = try root.text(.name, default: "")
    guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
    }
    bundleID = try root.text(.bundleid, default: "")
    version = try root.text(.version, default: "")
    createdBy = try root.text(.createdby)
    website = try root.text(.webaddress)

    let layout = try Self.dictionary(root, .uidata)
    var objects = try root.nestedUnkeyedContainer(forKey: .objects)
    var nodes: [AlfredWorkflowObject] = []
    var ids: Set<String> = []
    while !objects.isAtEnd {
      guard nodes.count < Self.maximumNodes else {
        throw AlfredWorkflowArchiveError.archiveLimitsExceeded
      }
      let object = try objects.nestedContainer(keyedBy: ObjectKey.self)
      let id = try object.text(.uid, default: "", limit: 256)
      let type = try object.text(.type, default: "", limit: 256)
      guard !id.isEmpty, !type.isEmpty, ids.insert(id).inserted else {
        throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
      }
      let config =
        try object.contains(.config)
        ? object.nestedContainer(keyedBy: ConfigKey.self, forKey: .config) : nil
      let version = try object.decodeIfPresent(Int.self, forKey: .version) ?? 0
      let position = try Self.position(layout, id: id)
      let keyword = try config?.text(.keyword)
      let title = try config?.text(.title)
      let keywordTitle = type == "alfred.workflow.input.keyword" ? try config?.text(.text) : nil
      let subtitle = try config?.text(.subtitle) ?? config?.text(.subtext) ?? ""
      let argumentType = try config?.decodeIfPresent(Int.self, forKey: .argumenttype) ?? 2
      let withSpace = try config?.decodeIfPresent(Bool.self, forKey: .withspace) ?? false
      var node = AlfredWorkflowObject(
        id: id, type: type, version: version, x: position.x, y: position.y, keyword: keyword,
        title: title ?? keywordTitle ?? "", subtitle: subtitle, argumentType: argumentType,
        withSpace: withSpace)
      if type == "alfred.workflow.action.script", let config {
        node.scriptLanguageID = try config.decodeIfPresent(Int.self, forKey: .type)
        node.scriptArgumentID = try config.decodeIfPresent(Int.self, forKey: .scriptargtype)
        node.scriptIsConcurrent = try config.decodeIfPresent(Bool.self, forKey: .concurrently)
        node.scriptFile = try config.text(.scriptfile)
        node.rawScript = try config.decodeIfPresent(String.self, forKey: .script)
        node.inlineScript = Self.convertInlineScript(node)
      }
      nodes.append(node)
    }
    self.nodes = nodes

    edges = try Self.readEdges(Self.dictionary(root, .connections))
    variables = try Self.readVariables(Self.dictionary(root, .variables))
  }

  private enum ObjectKey: String, CodingKey {
    case uid, type, version, config
  }

  private enum ConfigKey: String, CodingKey {
    case keyword, title, text, subtitle, subtext, argumenttype, withspace
    case type, scriptargtype, concurrently, scriptfile, script
  }

  private static func convertInlineScript(_ node: AlfredWorkflowObject) -> WorkflowScript? {
    // Alfred uses 1 for argv and 0 for source substitution via {query}.
    guard node.scriptArgumentID == 1, (node.scriptFile ?? "").isEmpty,
      let source = node.rawScript, source.utf8.count <= WorkflowLimits.maxScriptBytes,
      !source.utf8.contains(0), !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
      source.range(of: "{query}", options: .literal) == nil
    else { return nil }
    let language: WorkflowScript.Language
    // IDs from Alfred 5.5's script type table. DevPilot uses fixed interpreter paths.
    switch node.scriptLanguageID {
    case 0: language = .bash
    case 5, 11: language = .zsh
    case 9: language = .python3
    default: return nil
    }
    return WorkflowScript(language: language, input: .argv, source: source)
  }

  private enum PositionKey: String, CodingKey {
    case xpos, ypos
  }

  private struct Key: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
  }

  private static func dictionary(
    _ root: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys
  ) throws -> KeyedDecodingContainer<Key>? {
    try root.contains(key) ? root.nestedContainer(keyedBy: Key.self, forKey: key) : nil
  }

  private static func position(_ layout: KeyedDecodingContainer<Key>?, id: String) throws -> (
    x: Double, y: Double
  ) {
    let key = Key(stringValue: id)
    guard let layout, layout.contains(key) else { return (0, 0) }
    let item = try layout.nestedContainer(keyedBy: PositionKey.self, forKey: key)
    let x = try item.decodeIfPresent(Double.self, forKey: .xpos) ?? 0
    let y = try item.decodeIfPresent(Double.self, forKey: .ypos) ?? 0
    guard x.isFinite, y.isFinite else { throw AlfredWorkflowArchiveError.invalidWorkflowMetadata }
    return (x, y)
  }

  private static func readEdges(_ connections: KeyedDecodingContainer<Key>?) throws
    -> [AlfredWorkflowConnection]
  {
    guard let connections else { return [] }
    let sources = connections.allKeys
    guard sources.count <= maximumEdges else {
      throw AlfredWorkflowArchiveError.archiveLimitsExceeded
    }
    let supportedKeys: Set<String> = [
      "destinationuid", "modifiers", "conditional", "modifiersubtext", "vitoclose",
    ]
    var edges: [AlfredWorkflowConnection] = []
    for source in sources.sorted(by: { $0.stringValue < $1.stringValue }) {
      guard !source.stringValue.isEmpty, source.stringValue.utf8.count <= 256 else {
        throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
      }
      var list = try connections.nestedUnkeyedContainer(forKey: source)
      while !list.isAtEnd {
        guard edges.count < maximumEdges else {
          throw AlfredWorkflowArchiveError.archiveLimitsExceeded
        }
        let edge = try list.nestedContainer(keyedBy: Key.self)
        let destination = try edge.text(Key(stringValue: "destinationuid"), default: "", limit: 256)
        guard !destination.isEmpty else { throw AlfredWorkflowArchiveError.invalidWorkflowMetadata }
        let modifiers =
          try edge.decodeIfPresent(Int.self, forKey: Key(stringValue: "modifiers")) ?? 0
        let conditional =
          try edge.decodeIfPresent(Bool.self, forKey: Key(stringValue: "conditional")) ?? false
        let subtext = try edge.text(Key(stringValue: "modifiersubtext"))
        let closes = try edge.decodeIfPresent(Bool.self, forKey: Key(stringValue: "vitoclose"))
        // Keep unknown routing options visible as unsupported without exposing arbitrary values.
        let hasUnknownOptions = edge.allKeys.contains { !supportedKeys.contains($0.stringValue) }
        edges.append(
          AlfredWorkflowConnection(
            source: source.stringValue, destination: destination, modifiers: modifiers,
            conditional: conditional || hasUnknownOptions, modifierSubtext: subtext,
            closesAlfred: closes))
      }
    }
    return edges
  }

  private static func readVariables(_ variables: KeyedDecodingContainer<Key>?) throws -> [String:
    String]
  {
    guard let variables else { return [:] }
    let keys = variables.allKeys
    guard keys.count <= maximumVariables else {
      throw AlfredWorkflowArchiveError.archiveLimitsExceeded
    }
    var result: [String: String] = [:]
    for key in keys {
      guard !key.stringValue.isEmpty, key.stringValue.utf8.count <= 256 else {
        throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
      }
      result[key.stringValue] = try variables.text(key, limit: 16_384)
    }
    return result
  }
}

extension KeyedDecodingContainer {
  fileprivate func text(_ key: Key, limit: Int = 4_096) throws -> String? {
    guard let value = try decodeIfPresent(String.self, forKey: key) else { return nil }
    guard value.utf8.count <= limit else { throw AlfredWorkflowArchiveError.archiveLimitsExceeded }
    return value
  }

  fileprivate func text(_ key: Key, default fallback: String, limit: Int = 4_096) throws -> String {
    try text(key, limit: limit) ?? fallback
  }
}

private final class AlfredXMLPlistPreflight: NSObject, XMLParserDelegate {
  private static let appleDoctype =
    #"\A<!DOCTYPE\s+plist\s+PUBLIC\s+["']-//Apple(?: Computer)?//DTD PLIST 1\.0//EN["']\s+["']https?://www\.apple\.com/DTDs/PropertyList-1\.0\.dtd["']\s*>\z"#

  private var depth = 0
  private var elements = 0
  private var exceededLimits = false

  static func validate(_ data: Data) throws -> Data {
    // Normalize UTF-16 to UTF-8 before the plist decoder. A plist may have a UTF-8 or UTF-16 BOM.
    let utf16 = data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff])
    let encoding: String.Encoding
    if utf16 {
      encoding = .utf16
    } else if data.starts(with: [0x00, 0x3c]) {
      encoding = .utf16BigEndian
    } else if data.starts(with: [0x3c, 0x00]) {
      encoding = .utf16LittleEndian
    } else {
      encoding = .utf8
    }
    guard var xml = String(data: data, encoding: encoding), !xml.utf8.contains(0) else {
      throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
    }
    if let start = xml.range(of: "<!DOCTYPE") {
      guard let end = xml[start.upperBound...].firstIndex(of: ">"),
        xml[start.lowerBound...end].range(of: appleDoctype, options: .regularExpression) != nil,
        !xml[xml.index(after: end)...].contains("<!DOCTYPE")
      else { throw AlfredWorkflowArchiveError.invalidWorkflowMetadata }
      xml.removeSubrange(start.lowerBound...end)
    }

    if xml.hasPrefix("\u{feff}") { xml.removeFirst() }
    if xml.hasPrefix("<?xml"), let declarationEnd = xml.range(of: "?>") {
      xml.removeSubrange(..<declarationEnd.upperBound)
    }
    let checked = Data(xml.utf8)
    let delegate = AlfredXMLPlistPreflight()
    let parser = XMLParser(data: checked)
    parser.externalEntityResolvingPolicy = .never
    parser.delegate = delegate
    guard parser.parse(), delegate.elements > 0 else {
      throw delegate.exceededLimits
        ? AlfredWorkflowArchiveError.archiveLimitsExceeded
        : AlfredWorkflowArchiveError.invalidWorkflowMetadata
    }
    return checked
  }

  func parser(
    _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
    qualifiedName: String?,
    attributes attributeDict: [String: String]
  ) {
    guard elements > 0 || elementName == "plist" else {
      parser.abortParsing()
      return
    }
    depth += 1
    elements += 1
    if depth > 64 || elements > 65_536 {
      exceededLimits = true
      parser.abortParsing()
    }
  }

  func parser(
    _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
    qualifiedName: String?
  ) {
    depth -= 1
  }
}

private struct AlfredBinaryPlistPreflight {
  private struct ObjectSpan {
    let length: Int
    let references: Range<Int>?
  }

  private struct Cost {
    var bytes: Int
    var objects = 1
    var height = 1
  }

  let bytes: UnsafeRawBufferPointer

  func validate() throws {
    guard bytes.count >= 40 else { throw AlfredWorkflowArchiveError.invalidWorkflowMetadata }
    let trailer = bytes.count - 32
    let offsetWidth = Int(bytes[trailer + 6])
    let referenceWidth = Int(bytes[trailer + 7])
    let objectCount = integer(at: trailer + 8, width: 8)
    let root = integer(at: trailer + 16, width: 8)
    let table = integer(at: trailer + 24, width: 8)
    guard objectCount <= 65_536 else { throw AlfredWorkflowArchiveError.archiveLimitsExceeded }
    guard (1...8).contains(offsetWidth), (1...8).contains(referenceWidth),
      root < objectCount, table >= 8, table <= trailer,
      Int(table) + Int(objectCount) * offsetWidth == trailer
    else { throw AlfredWorkflowArchiveError.invalidWorkflowMetadata }
    let offsets = try (0..<Int(objectCount)).map { index in
      let offset = integer(at: Int(table) + index * offsetWidth, width: offsetWidth)
      guard offset >= 8, offset < table else {
        throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
      }
      return Int(offset)
    }
    let sorted = offsets.sorted()
    let ends = Dictionary(
      zip(sorted, sorted.dropFirst() + [Int(table)]), uniquingKeysWith: { first, _ in first })
    guard ends.count == offsets.count else {
      throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
    }
    let spans = try offsets.map { offset in
      guard let end = ends[offset] else { throw AlfredWorkflowArchiveError.invalidWorkflowMetadata }
      return try objectSpan(at: offset, limit: end, referenceWidth: referenceWidth)
    }

    // Validate encoded lengths against the next object's offset before budgeting the expanded graph.
    // A small reference table can alias a large subtree many times.
    var active: Set<Int> = []
    var costs: [Int: Cost] = [:]
    func visit(_ index: Int, depth: Int) throws -> Cost {
      guard depth <= 64 else { throw AlfredWorkflowArchiveError.archiveLimitsExceeded }
      if let cached = costs[index] {
        guard depth + cached.height - 1 <= 64 else {
          throw AlfredWorkflowArchiveError.archiveLimitsExceeded
        }
        return cached
      }
      guard active.insert(index).inserted else {
        throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
      }
      let span = spans[index]
      var cost = Cost(bytes: span.length)
      if let range = span.references {
        for start in stride(from: range.lowerBound, to: range.upperBound, by: referenceWidth) {
          let child = integer(at: start, width: referenceWidth)
          guard child < objectCount else {
            throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
          }
          let expanded = try visit(Int(child), depth: depth + 1)
          cost.bytes += expanded.bytes
          cost.objects += expanded.objects
          cost.height = max(cost.height, expanded.height + 1)
          guard cost.bytes <= 16 * 1024 * 1024, cost.objects <= 65_536 else {
            throw AlfredWorkflowArchiveError.archiveLimitsExceeded
          }
        }
      }
      active.remove(index)
      costs[index] = cost
      return cost
    }
    _ = try visit(Int(root), depth: 1)
  }

  private func objectSpan(at offset: Int, limit: Int, referenceWidth: Int) throws -> ObjectSpan {
    let marker = bytes[offset]
    let payload: Range<Int>
    switch marker {
    case 0x00, 0x08, 0x09:
      payload = try fixedPayload(after: offset, limit: limit, size: 0)
    case 0x10...0x14, 0x22...0x23:
      payload = try fixedPayload(after: offset, limit: limit, size: 1 << (marker & 0x0f))
    case 0x33:
      payload = try fixedPayload(after: offset, limit: limit, size: 8)
    case 0x40...0x6f:
      let elementWidth = marker >> 4 == 0x06 ? 2 : 1
      payload = try countedPayload(
        marker: marker, offset: offset, limit: limit, width: elementWidth)
    case 0x80...0x8f:
      payload = try fixedPayload(after: offset, limit: limit, size: Int(marker & 0x0f) + 1)
    case 0xa0...0xdf:
      let entryWidth = referenceWidth * (marker >> 4 == 0x0d ? 2 : 1)
      let references = try countedPayload(
        marker: marker, offset: offset, limit: limit, width: entryWidth, maximumCount: 65_536)
      return ObjectSpan(length: references.upperBound - offset, references: references)
    default:
      throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
    }
    return ObjectSpan(length: payload.upperBound - offset, references: nil)
  }

  private func fixedPayload(after offset: Int, limit: Int, size: Int) throws -> Range<Int> {
    let start = offset + 1
    guard size <= limit - start else { throw AlfredWorkflowArchiveError.invalidWorkflowMetadata }
    return start..<(start + size)
  }

  private func countedPayload(
    marker: UInt8, offset: Int, limit: Int, width: Int, maximumCount: UInt64? = nil
  ) throws -> Range<Int> {
    var count = UInt64(marker & 0x0f)
    var start = offset + 1
    if count == 0x0f {
      guard start < limit, (0x10...0x13).contains(bytes[start]) else {
        throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
      }
      let integerWidth = 1 << (bytes[start] & 0x0f)
      start += 1
      guard integerWidth <= limit - start else {
        throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
      }
      count = integer(at: start, width: integerWidth)
      start += integerWidth
    }
    if let maximumCount, count > maximumCount {
      throw AlfredWorkflowArchiveError.archiveLimitsExceeded
    }
    guard count <= UInt64((limit - start) / width) else {
      throw AlfredWorkflowArchiveError.invalidWorkflowMetadata
    }
    return start..<(start + Int(count) * width)
  }

  private func integer(at offset: Int, width: Int) -> UInt64 {
    bytes[offset..<(offset + width)].reduce(0) { ($0 << 8) | UInt64($1) }
  }
}
