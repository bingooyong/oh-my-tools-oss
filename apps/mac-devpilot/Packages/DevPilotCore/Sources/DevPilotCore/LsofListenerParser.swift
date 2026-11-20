import Darwin
import Foundation

public struct LsofListenerParseResult: Equatable, Sendable {
  public let sockets: [PortSocketObservation]
  public let issues: [ScanIssue]
  public var isComplete: Bool { issues.isEmpty }
}

/// Parses `-F0pcuftPnT` bytes: NUL ends a field and LF ends a process/file set.
/// A set is admitted only after its LF; partial final bytes never produce a socket.
public enum LsofListenerParser {
  public static let maximumBytes = 2 * 1_024 * 1_024
  private static let maximumFieldBytes = 4_096
  private static let maximumFieldsPerSet = 64

  public static func parse(_ data: Data) -> LsofListenerParseResult {
    guard data.count <= maximumBytes else {
      return LsofListenerParseResult(sockets: [], issues: [.outputLimit])
    }
    var state = ParseState()
    let bytes = Array(data)
    var fieldStart = 0
    var fields: [[UInt8]] = []
    var invalidSet = false
    for index in bytes.indices {
      switch bytes[index] {
      case 0:
        let count = index - fieldStart
        if (1...maximumFieldBytes).contains(count), fields.count < maximumFieldsPerSet {
          fields.append(Array(bytes[fieldStart..<index]))
        } else {
          invalidSet = true
        }
        fieldStart = index + 1
      case 10:
        if fieldStart != index { invalidSet = true }
        if invalidSet || fields.isEmpty {
          state.rejectSet()
        } else {
          state.acceptSet(fields)
        }
        fields.removeAll(keepingCapacity: true)
        invalidSet = false
        fieldStart = index + 1
      default: break
      }
    }
    if fieldStart != bytes.count || !fields.isEmpty || invalidSet {
      state.issue(.incomplete)
    }
    state.finishProcess()
    return LsofListenerParseResult(sockets: state.sockets, issues: state.issues)
  }

  private struct ProcessRecord {
    let pid: Int32
    let uid: UInt32
    let name: String
    var hasFile = false
  }

  private struct SocketKey: Hashable {
    let pid: Int32
    let descriptor: String
  }

  private struct ParseState {
    var process: ProcessRecord?
    var sockets: [PortSocketObservation] = []
    var issues: [ScanIssue] = []
    var processIDs = Set<Int32>()
    var excludedPIDs = Set<Int32>()
    var descriptors: [SocketKey: PortSocketObservation] = [:]
    var excludedDescriptors = Set<SocketKey>()

    mutating func issue(_ value: ScanIssue) {
      // Bounded by the enum's finite cases, independent of malformed record count.
      if !issues.contains(value) { issues.append(value) }
    }

    mutating func finishProcess() {
      if let process, !process.hasFile { issue(.incomplete) }
    }

    mutating func rejectSet() {
      issue(.malformedRecord)
      // Broken delimiters can hide a process boundary. Resume only at a new valid header.
      finishProcess()
      process = nil
    }

    mutating func acceptSet(_ fields: [[UInt8]]) {
      switch fields[0][0] {
      case 112:
        finishProcess()
        process = nil
        parseProcess(fields)
      case 102:
        parseFile(fields)
      default:
        issue(.unsupportedRecord)
        process = nil
      }
    }

    mutating func parseProcess(_ fields: [[UInt8]]) {
      guard
        let values = uniqueValues(
          fields, required: [112, 99, 117], forbidden: [102, 116, 80, 110, 84])
      else {
        return
      }
      guard let pidText = values[112], let pid = Int32(pidText), pid > 0,
        String(pid) == pidText, let uidText = values[117], let uid = UInt32(uidText),
        String(uid) == uidText, let name = values[99], !name.isEmpty
      else {
        issue(.malformedRecord)
        return
      }
      guard processIDs.insert(pid).inserted else {
        // Repeated process sets can mix two instances after PID reuse. Do not combine them.
        excludedPIDs.insert(pid)
        sockets.removeAll { $0.pid == pid }
        issue(.duplicateRecord)
        return
      }
      process = ProcessRecord(pid: pid, uid: uid, name: name)
    }

    mutating func parseFile(_ fields: [[UInt8]]) {
      guard !fields.contains(where: { [112, 99, 117].contains($0[0]) }) else {
        // A process header embedded in a file set invalidates the inherited owner too.
        issue(.malformedRecord)
        process = nil
        return
      }
      guard var current = process, !excludedPIDs.contains(current.pid) else {
        issue(.missingField)
        return
      }
      current.hasFile = true
      process = current
      guard
        let values = uniqueValues(
          fields, required: [102, 116, 80, 110], forbidden: [112, 99, 117], repeated: 84)
      else { return }
      guard let descriptor = values[102], let number = Int32(descriptor), number >= 0,
        String(number) == descriptor
      else {
        issue(.malformedRecord)
        return
      }
      let stateFields = fields.filter { $0[0] == 84 }.compactMap {
        String(bytes: $0.dropFirst(), encoding: .utf8)
      }
      let states = stateFields.filter { $0.hasPrefix("ST=") }
      guard states.count == 1 else {
        issue(states.isEmpty ? .missingField : .duplicateField)
        return
      }
      guard values[80] == "TCP", states[0] == "ST=LISTEN",
        let familyText = values[116], let family = family(familyText)
      else {
        issue(.unsupportedRecord)
        return
      }
      guard let endpointText = values[110],
        let endpoint = LsofListenerParser.endpoint(endpointText, family: family)
      else {
        issue(.malformedRecord)
        return
      }
      let socket = PortSocketObservation(
        pid: current.pid, uid: current.uid, processName: current.name,
        fileDescriptor: descriptor, address: endpoint.address, port: endpoint.port, family: family)
      let key = SocketKey(pid: current.pid, descriptor: descriptor)
      if let previous = descriptors[key] {
        issue(.duplicateRecord)
        if previous != socket {
          excludedDescriptors.insert(key)
          sockets.removeAll { $0.pid == key.pid && $0.fileDescriptor == key.descriptor }
        }
        return
      }
      guard !excludedDescriptors.contains(key) else { return }
      descriptors[key] = socket
      sockets.append(socket)
    }

    mutating func uniqueValues(
      _ fields: [[UInt8]], required: Set<UInt8>, forbidden: Set<UInt8>, repeated: UInt8? = nil
    ) -> [UInt8: String]? {
      var values: [UInt8: String] = [:]
      var invalid = false
      for field in fields {
        let key = field[0]
        guard (65...90).contains(key) || (97...122).contains(key),
          let value = String(bytes: field.dropFirst(), encoding: .utf8),
          value.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else {
          issue(.malformedRecord)
          invalid = true
          continue
        }
        if forbidden.contains(key) {
          issue(.malformedRecord)
          invalid = true
        }
        if key == repeated {
          // lsof -Ts also emits TQR/TQS on macOS. Only ST governs LISTEN admission.
          guard value.contains("=") else {
            issue(.malformedRecord)
            invalid = true
            continue
          }
          continue
        }
        if values.updateValue(value, forKey: key) != nil {
          issue(.duplicateField)
          invalid = true
        }
      }
      if !required.isSubset(of: Set(values.keys)) {
        issue(.missingField)
        invalid = true
      }
      return invalid ? nil : values
    }

    private func family(_ text: String) -> PortAddressFamily? {
      switch text {
      case "IPv4": .ipv4
      case "IPv6": .ipv6
      default: nil
      }
    }
  }

  private static func endpoint(_ value: String, family: PortAddressFamily)
    -> (address: String, port: UInt16)?
  {
    guard value.utf8.count <= 256, let colon = value.lastIndex(of: ":") else { return nil }
    let portText = value[value.index(after: colon)...]
    guard let port = UInt16(portText), port > 0, String(port) == portText else { return nil }
    let host = String(value[..<colon])
    if host == "*" { return (host, port) }
    switch family {
    case .ipv4:
      var address = in_addr()
      guard host.withCString({ inet_pton(AF_INET, $0, &address) }) == 1 else { return nil }
    case .ipv6:
      // macOS lsof can report an IPv4-mapped listener with an IPv6 protocol
      // field while retaining an unbracketed IPv4 endpoint.
      var mappedAddress = in_addr()
      if host.withCString({ inet_pton(AF_INET, $0, &mappedAddress) }) == 1 {
        return (host, port)
      }
      guard host.first == "[", host.last == "]" else { return nil }
      let parts = host.dropFirst().dropLast().split(
        separator: "%", omittingEmptySubsequences: false)
      guard (1...2).contains(parts.count) else { return nil }
      if parts.count == 2 {
        let zone = parts[1]
        guard (1...32).contains(zone.utf8.count),
          zone.utf8.allSatisfy({
            $0 == 45 || $0 == 46 || $0 == 95 || (48...57).contains($0)
              || (65...90).contains($0) || (97...122).contains($0)
          })
        else { return nil }
      }
      var address = in6_addr()
      guard String(parts[0]).withCString({ inet_pton(AF_INET6, $0, &address) }) == 1 else {
        return nil
      }
    }
    return (host, port)
  }
}
