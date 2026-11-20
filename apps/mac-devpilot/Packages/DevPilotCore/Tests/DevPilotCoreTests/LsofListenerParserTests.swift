import Foundation
import Testing

@testable import DevPilotCore

private func lsofSet(_ fields: [String]) -> String { fields.joined(separator: "\0") + "\0\n" }
private func lsofProcess(_ pid: String = "42", uid: String = "501", name: String = "fixture")
  -> String
{
  lsofSet(["p\(pid)", "c\(name)", "u\(uid)"])
}
private func lsofSocket(
  _ descriptor: String = "3", family: String = "IPv4", endpoint: String = "127.0.0.1:43123",
  state: String = "LISTEN"
) -> String {
  lsofSet(["f\(descriptor)", "t\(family)", "PTCP", "n\(endpoint)", "TST=\(state)"])
}

@Suite("lsof bounded field listener parser")
struct LsofListenerParserTests {
  @Test func realMacFieldShapePreservesRepeatedTCPInformationAndBothFamilies() {
    // Synthetic equivalent of the owned macOS lsof4.91 fixture; no real host metadata.
    let data = Data(
      (lsofProcess(name: "python3.13")
        + lsofSet(["f3", "tIPv4", "PTCP", "n127.0.0.1:43123", "TST=LISTEN", "TQR=0", "TQS=0"])
        + lsofSet(["f4", "tIPv6", "PTCP", "n[::1]:43124", "TST=LISTEN", "TQR=0", "TQS=0"])
        + lsofSet(["f5", "tIPv6", "PTCP", "n127.0.0.1:43125", "TST=LISTEN", "TQR=0", "TQS=0"]))
        .utf8)
    let parsed = LsofListenerParser.parse(data)
    #expect(parsed.isComplete)
    #expect(parsed.sockets.count == 3)
    #expect(parsed.sockets.map(\.fileDescriptor) == ["3", "4", "5"])
    #expect(parsed.sockets.map(\.family) == [.ipv4, .ipv6, .ipv6])
    #expect(
      parsed.sockets.map(\.endpoint) == ["127.0.0.1:43123", "[::1]:43124", "127.0.0.1:43125"])
    #expect(parsed.sockets.allSatisfy { $0.pid == 42 && $0.uid == 501 && $0.identity == nil })
  }

  @Test func preservesSamePortAcrossDescriptorsAndProcesses() {
    let text =
      lsofProcess() + lsofSocket() + lsofSocket("4", family: "IPv6", endpoint: "[::1]:43123")
      + lsofProcess("43", uid: "0", name: "second") + lsofSocket("8")
    let result = LsofListenerParser.parse(Data(text.utf8))
    #expect(result.isComplete)
    #expect(result.sockets.map(\.pid) == [42, 42, 43])
    #expect(result.sockets.map(\.uid) == [501, 501, 0])
  }

  @Test func unknownOptionalFieldsDoNotChangeRequiredEvidence() {
    let text =
      lsofSet(["p42", "cfixture", "u501", "R1"])
      + lsofSet(["f3", "tIPv4", "PTCP", "n*:43123", "TST=LISTEN", "aU"])
    let result = LsofListenerParser.parse(Data(text.utf8))
    #expect(result.isComplete)
    #expect(result.sockets.first?.address == "*")
  }

  @Test func nonListenersAndOtherProtocolsAreExplicitlyRejected() {
    for record in [
      lsofSocket(state: "ESTABLISHED"), lsofSocket(state: "CLOSE_WAIT"),
      lsofSet(["f3", "tIPv4", "PUDP", "n*:43123", "TST=LISTEN"]),
      lsofSocket(family: "unknown"),
    ] {
      let result = LsofListenerParser.parse(Data((lsofProcess() + record).utf8))
      #expect(result.sockets.isEmpty)
      #expect(result.issues.contains(.unsupportedRecord))
    }
    let mixed = LsofListenerParser.parse(
      Data((lsofProcess() + lsofSocket() + lsofSocket("4", state: "ESTABLISHED")).utf8))
    #expect(mixed.sockets.count == 1)
    #expect(!mixed.isComplete)
  }

  @Test func onlyFullyTerminatedSetsProduceObservations() {
    let complete = lsofProcess() + lsofSocket()
    for suffix in [
      "f4\0tIPv4\0PTCP\0n127.0.0.1:43124\0TST=LISTEN\0",
      "f4\0tIPv4\0PTCP\0n127.0.0.1:43124\0TST=LISTEN",
      "f4\0tIPv4\0PTCP\0n127.0.0.1:43124\0TST=LISTEN\n",
    ] {
      let result = LsofListenerParser.parse(Data((complete + suffix).utf8))
      #expect(result.sockets.count == 1)
      #expect(!result.isComplete)
    }
    let noFile = LsofListenerParser.parse(Data(lsofProcess().utf8))
    #expect(noFile.issues.contains(.incomplete))
    #expect(noFile.sockets.isEmpty)
  }

  @Test func malformedProcessCannotLendPreviousIdentityToFollowingFiles() {
    let text =
      lsofProcess() + lsofSocket()
      + lsofSet(["p43", "cbroken"]) + lsofSocket("9")
      + lsofProcess("44", name: "recovered") + lsofSocket("10")
    let result = LsofListenerParser.parse(Data(text.utf8))
    #expect(result.sockets.map(\.pid) == [42, 44])
    #expect(result.issues.contains(.missingField))
    let unordered = LsofListenerParser.parse(Data(lsofSocket().utf8))
    #expect(unordered.sockets.isEmpty)
    #expect(!unordered.isComplete)
  }

  @Test func duplicateRequiredFieldsAndConflictingStatesAreRejected() {
    let invalid = [
      lsofSet(["f3", "f3", "tIPv4", "PTCP", "n*:43123", "TST=LISTEN"]),
      lsofSet(["f3", "tIPv4", "PTCP", "n*:43123", "n*:43124", "TST=LISTEN"]),
      lsofSet(["f3", "tIPv4", "PTCP", "n*:43123", "TST=LISTEN", "TST=ESTABLISHED"]),
      lsofSet(["f3", "tIPv4", "PTCP", "n*:43123", "TST=LISTEN", "TST=LISTEN"]),
    ]
    for file in invalid {
      let result = LsofListenerParser.parse(Data((lsofProcess() + file).utf8))
      #expect(result.sockets.isEmpty)
      #expect(result.issues.contains(.duplicateField))
    }
    let duplicatePID = LsofListenerParser.parse(
      Data((lsofSet(["p42", "p43", "cfixture", "u501"]) + lsofSocket()).utf8))
    #expect(duplicatePID.sockets.isEmpty)
    #expect(duplicatePID.issues.contains(.duplicateField))
  }

  @Test func brokenSetBoundariesCannotReuseThePrecedingProcessOwner() {
    for broken in [
      lsofSet(["f4", "p43", "cchanged", "u501"]),
      "f4\0tIPv4\0PTCP\0n127.0.0.1:43124\0TST=LISTEN\n",
      "f4\0" + String(repeating: "x", count: 4097) + "\0\n",
    ] {
      let text =
        lsofProcess() + lsofSocket() + broken + lsofSocket("9")
        + lsofProcess("44") + lsofSocket("10")
      let result = LsofListenerParser.parse(Data(text.utf8))
      #expect(result.sockets.map(\.pid) == [42, 44])
      #expect(result.sockets.map(\.fileDescriptor) == ["3", "10"])
      #expect(result.issues.contains(.malformedRecord))
      #expect(!result.isComplete)
    }
    for fileField in ["f3", "tIPv4", "PTCP", "n127.0.0.1:43123", "TST=LISTEN"] {
      let result = LsofListenerParser.parse(
        Data((lsofSet(["p42", "cfixture", "u501", fileField]) + lsofSocket()).utf8))
      #expect(result.sockets.isEmpty)
      #expect(result.issues.contains(.malformedRecord))
    }
  }

  @Test func missingRequiredFieldsAreNotZeroListenerSuccess() {
    let fields = ["f3", "tIPv4", "PTCP", "n*:43123", "TST=LISTEN"]
    for index in fields.indices {
      var missing = fields
      missing.remove(at: index)
      let result = LsofListenerParser.parse(Data((lsofProcess() + lsofSet(missing)).utf8))
      #expect(result.sockets.isEmpty)
      #expect(!result.isComplete)
    }
  }

  @Test func integerBoundsAndCanonicalDecimalsAreEnforced() {
    for pid in ["0", "-42", "042", "2147483648", "+42", " 42"] {
      let result = LsofListenerParser.parse(Data((lsofProcess(pid) + lsofSocket()).utf8))
      #expect(result.sockets.isEmpty)
      #expect(!result.isComplete)
    }
    for uid in ["-1", "0501", "4294967296", "+501"] {
      #expect(
        LsofListenerParser.parse(Data((lsofProcess(uid: uid) + lsofSocket()).utf8)).sockets.isEmpty)
    }
    for descriptor in ["-1", "03", "3u", "2147483648"] {
      #expect(
        LsofListenerParser.parse(Data((lsofProcess() + lsofSocket(descriptor)).utf8)).sockets
          .isEmpty)
    }
    let system = LsofListenerParser.parse(Data((lsofProcess("1", uid: "0") + lsofSocket()).utf8))
    #expect(system.isComplete)  // Visible system rows are displayable; action policy protects them.
  }

  @Test func endpointsRequireNumericMatchingFamilyAndValidPort() {
    for endpoint in [
      "localhost:43123", "999.0.0.1:43123", "127.0.0.1:0", "127.0.0.1:65536",
      "127.0.0.1:043123", "127.0.0.1:43123->127.0.0.1:80", "[::1]:43123",
      "http://127.0.0.1:43123", "*:43123 (LISTEN)",
    ] {
      let result = LsofListenerParser.parse(
        Data((lsofProcess() + lsofSocket(endpoint: endpoint)).utf8))
      #expect(result.sockets.isEmpty)
      #expect(result.issues.contains(.malformedRecord))
    }
    for endpoint in ["[bad]:43123", "[::1%]:43123", "[::1%bad/name]:43123", "::1:43123"] {
      #expect(
        LsofListenerParser.parse(
          Data((lsofProcess() + lsofSocket(family: "IPv6", endpoint: endpoint)).utf8)
        )
        .sockets.isEmpty)
    }
    for endpoint in ["[::]:65535", "[fe80::1%lo0]:43123", "*:1"] {
      #expect(
        LsofListenerParser.parse(
          Data((lsofProcess() + lsofSocket(family: "IPv6", endpoint: endpoint)).utf8)
        ).isComplete)
    }
  }

  @Test func duplicateDescriptorsAndRepeatedProcessSetsCannotMergeConflictingEvidence() {
    let duplicate = LsofListenerParser.parse(
      Data((lsofProcess() + lsofSocket() + lsofSocket()).utf8))
    #expect(duplicate.sockets.count == 1)
    #expect(duplicate.issues.contains(.duplicateRecord))
    let conflict = LsofListenerParser.parse(
      Data((lsofProcess() + lsofSocket() + lsofSocket(endpoint: "127.0.0.1:43124")).utf8))
    #expect(conflict.sockets.isEmpty)
    #expect(conflict.issues.contains(.duplicateRecord))
    let reusedPID = LsofListenerParser.parse(
      Data((lsofProcess() + lsofSocket() + lsofProcess(name: "changed") + lsofSocket("4")).utf8))
    #expect(reusedPID.sockets.isEmpty)
    #expect(reusedPID.issues.contains(.duplicateRecord))
  }

  @Test func namesRemainLiteralAndInvalidBytesNeverBecomeDisplayStrings() {
    let name = "空 格 'quoted' $(literal) \\x01"
    let valid = LsofListenerParser.parse(Data((lsofProcess(name: name) + lsofSocket()).utf8))
    #expect(valid.isComplete)
    #expect(valid.sockets.first?.processName == name)
    for name in ["fixture\tsecret", "bad\rname", "bad\u{7F}name"] {
      let result = LsofListenerParser.parse(Data((lsofProcess(name: name) + lsofSocket()).utf8))
      #expect(result.sockets.isEmpty)
      #expect(!result.isComplete)
    }
    var invalidUTF8 = Data("p42\0c".utf8)
    invalidUTF8.append(0xFF)
    invalidUTF8.append(Data(("\0u501\0\n" + lsofSocket()).utf8))
    #expect(LsofListenerParser.parse(invalidUTF8).sockets.isEmpty)
  }

  @Test func parserMemoryAndRecordBoundsAreExplicit() {
    #expect(LsofListenerParser.parse(Data()).isComplete)
    let tooLarge = LsofListenerParser.parse(
      Data(repeating: 65, count: LsofListenerParser.maximumBytes + 1))
    #expect(tooLarge.sockets.isEmpty)
    #expect(tooLarge.issues == [.outputLimit])
    let longName = LsofListenerParser.parse(
      Data((lsofProcess(name: String(repeating: "x", count: 4096)) + lsofSocket()).utf8))
    #expect(longName.sockets.isEmpty)
    #expect(!longName.isComplete)
    let manyFields = lsofSet(["p42", "cfixture", "u501"] + Array(repeating: "R1", count: 64))
    #expect(!LsofListenerParser.parse(Data((manyFields + lsofSocket()).utf8)).isComplete)
  }
}
