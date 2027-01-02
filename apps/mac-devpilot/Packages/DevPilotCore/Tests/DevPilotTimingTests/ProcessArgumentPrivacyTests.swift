import Foundation
import Testing

@testable import DevPilotCore

func syntheticProcArgs(_ arguments: [String], environment: [UInt8] = []) -> [UInt8] {
  var count = Int32(arguments.count)
  var bytes = withUnsafeBytes(of: &count) { Array($0) }
  bytes += Array("/synthetic/executable".utf8) + [0, 0, 0]
  for argument in arguments { bytes += Array(argument.utf8) + [0] }
  return bytes + environment
}

@Suite("Process arguments default-deny privacy")
struct ProcessArgumentPrivacyTests {
  @Test func unknownValuesAndURLsNeverReachDisplaySummary() {
    let secrets = [
      "SYNTHETIC_UNMARKED_VALUE", "--token=SYNTHETIC_TOKEN", "--password",
      "SYNTHETIC_PASSWORD", "https://user:secret@example.test/?token=SYNTHETIC_QUERY",
      "/private/SYNTHETIC_PATH", "雪_SENSITIVE_VALUE",
    ]
    let result = ProcessArgumentRedactor.parseKernelBuffer(
      syntheticProcArgs(["fake-tool"] + secrets))
    #expect(result.state == .redacted)
    #expect(result.argumentCount == secrets.count + 1)
    for secret in secrets { #expect(result.displayText?.contains(secret) == false) }
    #expect(result.displayText?.contains("fake-tool") == false)
  }

  @Test func knownFlagsAreHiddenInEveryContext() {
    let result = ProcessArgumentRedactor.parseKernelBuffer(
      syntheticProcArgs(["program", "--watch", "--token", "--version", "--", "--help"]))
    #expect(result.displayText == "[已隐藏] [已隐藏] [已隐藏] [已隐藏] [已隐藏] [已隐藏]")
  }

  @Test func formerAllowlistedFlagsDoNotEscapeConservativeDisplay() {
    let result = ProcessArgumentRedactor.parseKernelBuffer(
      syntheticProcArgs(["program", "--skip-build", "--color=SECRET", "--verbose", "--WATCH"]))
    #expect(result.displayText == "[已隐藏] [已隐藏] [已隐藏] [已隐藏] [已隐藏]")
    #expect(result.argumentCount == 5)
  }

  @Test func environmentBytesAreNotParsedOrPublished() {
    let arbitraryEnvironment: [UInt8] = [255, 254, 10, 0] + Array("TOKEN=SYNTHETIC_ENV".utf8)
    let result = ProcessArgumentRedactor.parseKernelBuffer(
      syntheticProcArgs(["program", "--help"], environment: arbitraryEnvironment))
    #expect(result.state == .redacted)
    #expect(result.displayText == "[已隐藏] [已隐藏]")
    #expect(result.argumentCount == 2)
  }

  @Test func emptyArgvZeroNeverShiftsParsingIntoSyntheticEnvironment() {
    let expected = ProcessArgumentRedactor.parseKernelBuffer(syntheticProcArgs(["", "--help"]))
    for environment in [
      Array("TOKEN=SYNTHETIC_ENV".utf8) + [0],
      Array("--version".utf8) + [0],
      [255, 254, 10, 0],
    ] {
      let result = ProcessArgumentRedactor.parseKernelBuffer(
        syntheticProcArgs(["", "--help"], environment: environment))
      #expect(result == expected)
      #expect(result.argumentCount == 2)
      #expect(result.displayText == "[已隐藏] [已隐藏]")
    }
  }

  @Test func malformedUTF8AndControlBytesAreNeverDecoded() {
    var invalidUTF8 = syntheticProcArgs(["program", "PLACEHOLDER"])
    invalidUTF8[invalidUTF8.count - 2] = 255
    for bytes in [invalidUTF8, syntheticProcArgs(["program", "secret\nnext"])] {
      let result = ProcessArgumentRedactor.parseKernelBuffer(bytes)
      #expect(result.state == .redacted)
      #expect(result.displayText == "[已隐藏] [已隐藏]")
      #expect(result.argumentCount == 2)
    }
  }

  @Test func onlyTheCompleteCountHeaderIsRequiredAndRead() {
    var count: Int32 = 1
    let header = withUnsafeBytes(of: &count) { Array($0) }
    let partialExecutable = header + Array("/unterminated".utf8)
    for length in 0..<MemoryLayout<Int32>.size {
      #expect(
        ProcessArgumentRedactor.parseKernelBuffer(Array(header.prefix(length))) == .unavailable)
    }
    let expected = ProcessArgumentRedactor.parseKernelBuffer(header)
    #expect(expected.argumentCount == 1 && expected.displayText == "[已隐藏]")
    for bytes in [partialExecutable, header + [255, 254, 0], header + [0, 0, 0]] {
      #expect(ProcessArgumentRedactor.parseKernelBuffer(bytes) == expected)
    }
  }

  @Test func argumentCountAndByteBoundsRejectWithoutPartialSummary() {
    for value in [Int32(-1), 0, 129, Int32.max] {
      var count = value
      let header = withUnsafeBytes(of: &count) { Array($0) }
      #expect(ProcessArgumentRedactor.parseKernelBuffer(header + [0, 1, 0]) == .unavailable)
    }
    #expect(
      ProcessArgumentRedactor.parseKernelBuffer(
        [UInt8](repeating: 0, count: ProcessArgumentRedactor.maximumBytes + 1)) == .unavailable)
    let longArgument = ProcessArgumentRedactor.parseKernelBuffer(
      syntheticProcArgs(["program", String(repeating: "x", count: 4_097)]))
    #expect(longArgument.argumentCount == 2)
    #expect(longArgument.displayText == "[已隐藏] [已隐藏]")
  }

  @Test func emptyArgumentsRemainBoundedAndHidden() {
    let result = ProcessArgumentRedactor.parseKernelBuffer(
      syntheticProcArgs(["program", "", "--help"]))
    #expect(result.state == .redacted)
    #expect(result.displayText == "[已隐藏] [已隐藏] [已隐藏]")
  }

  @Test func kernelReportedLengthBoundsOnlyTheCountHeaderAndStorage() {
    let bytes = syntheticProcArgs(["program", "--watch"])
    #expect(
      ProcessArgumentRedactor.parseKernelBuffer(bytes, count: bytes.count + 1) == .unavailable)
    for length in [-1, 0, MemoryLayout<Int32>.size - 1] {
      #expect(ProcessArgumentRedactor.parseKernelBuffer(bytes, count: length) == .unavailable)
    }
    let expected = ProcessArgumentRedactor.parseKernelBuffer(bytes)
    #expect(ProcessArgumentRedactor.parseKernelBuffer(bytes, count: bytes.count - 1) == expected)
    #expect(
      ProcessArgumentRedactor.parseKernelBuffer(bytes, count: MemoryLayout<Int32>.size) == expected)
    #expect(
      ProcessArgumentRedactor.parseKernelBuffer(bytes + [255, 255], count: bytes.count).state
        == .redacted)
  }

  @Test func maximumAllowedArgumentCountHasNoRawValueEscape() {
    let arguments = ["program"] + (1..<128).map { "SYNTHETIC_SECRET_\($0)" }
    let result = ProcessArgumentRedactor.parseKernelBuffer(syntheticProcArgs(arguments))
    #expect(result.state == .redacted)
    #expect(result.argumentCount == 128)
    #expect(result.displayText?.contains("SYNTHETIC") == false)
  }
}
