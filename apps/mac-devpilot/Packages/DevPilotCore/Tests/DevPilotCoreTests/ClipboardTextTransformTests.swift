import Foundation
import Testing

@testable import DevPilotCore

@Suite struct ClipboardTextTransformTests {
  private typealias Failure = ClipboardTextTransform.Failure

  @Test func textEditsRespectUnicodeAndLineBoundaries() throws {
    #expect(try ClipboardTextTransform.trim.apply("\u{3000}\t中 文\r\n ") == "中 文")
    #expect(try ClipboardTextTransform.uppercase.apply("Straße，中") == "STRASSE，中")
    #expect(try ClipboardTextTransform.lowercase.apply("HELLO，中") == "hello，中")
    #expect(try ClipboardTextTransform.singleLine.apply("甲  \r\n乙\t\u{2028}\n丙") == "甲   乙\t  丙")
    #expect(try ClipboardTextTransform.uniqueLines.apply("甲\r\n乙\n甲\r丙\u{2028}乙") == "甲\r\n乙\n丙")
    #expect(try ClipboardTextTransform.uniqueLines.apply("甲\n\n甲\r\n") == "甲\n\r\n")
    #expect(try ClipboardTextTransform.uniqueLines.apply("甲\r甲\n\n乙") == "甲\r\n\n乙")
    let distinct = "\u{00E9}\ne\u{0301}\n\u{00E9}"
    let retained = try ClipboardTextTransform.uniqueLines.apply(distinct)
    #expect(retained.utf8.elementsEqual("\u{00E9}\ne\u{0301}".utf8))
  }

  @Test func collapseBlankLinesHandlesWhitespaceCRLFAndBoundaries() throws {
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("a\n\n\nb") == "a\n\nb")
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("a\n\nb") == "a\n\nb")
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("a\n  \n\t\n\u{3000}\nb") == "a\n\nb")
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("a\r\n   \r\n\r\nb") == "a\r\n\r\nb")
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("\n\n\na\n\n\n") == "\na\n\n")
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("a\n") == "a\n")
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("a\n\n") == "a\n\n")
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("   \n\t\n  ") == "\n")
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("a\u{2028}\u{2028}\u{2028}b") == "a\u{2028}\u{2028}b")
    #expect(try ClipboardTextTransform.collapseBlankLines.apply("a\nb\nc") == "a\nb\nc")
    #expect(ClipboardTextTransform.collapseBlankLines.title == "合并空行")
  }

  @Test func jsonPreservesTokens() throws {
    let source =
      #" { "z" : 9007199254740993123456789, "a" : "中 \" a \/ b \\ ", "z" : [ -0, 1.2300e+05, {}, [] ] } "#
    let compact =
      #"{"z":9007199254740993123456789,"a":"中 \" a \/ b \\ ","z":[-0,1.2300e+05,{},[]]}"#
    let pretty = #"""
      {
        "z": 9007199254740993123456789,
        "a": "中 \" a \/ b \\ ",
        "z": [
          -0,
          1.2300e+05,
          {},
          []
        ]
      }
      """#
    #expect(try ClipboardTextTransform.jsonCompact.apply(source) == compact)
    #expect(try ClipboardTextTransform.jsonPretty.apply(source) == pretty)
    #expect(try ClipboardTextTransform.jsonCompact.apply(pretty) == compact)
    #expect(try ClipboardTextTransform.jsonPretty.apply("  true\n") == "true")
  }

  @Test(arguments: [
    "[1,]", #"{"a":0,}"#, #"[1 2]"#, "true false", "1 2", #"{a:1}"#, #"["\x00"]"#,
  ])
  func invalidJSONFails(_ input: String) {
    #expect(throws: Failure.invalidJSON) { try ClipboardTextTransform.jsonCompact.apply(input) }
    #expect(throws: Failure.invalidJSON) { try ClipboardTextTransform.jsonPretty.apply(input) }
  }

  @Test func jsonDepthBoundary() throws {
    let nested = String(repeating: "[", count: 64) + "0" + String(repeating: "]", count: 64)
    #expect(try ClipboardTextTransform.jsonCompact.apply(nested) == nested)
    #expect(throws: Failure.jsonTooDeep) {
      try ClipboardTextTransform.jsonPretty.apply("[\(nested)]")
    }
  }

  @Test func urlUsesPercentEncodingAndPreservesLiteralPlus() throws {
    let text = "中 文\n+a/%?~"
    let encoded = "%E4%B8%AD%20%E6%96%87%0A%2Ba%2F%25%3F~"
    #expect(try ClipboardTextTransform.urlEncode.apply(text) == encoded)
    #expect(try ClipboardTextTransform.urlDecode.apply(encoded) == text)
    #expect(try ClipboardTextTransform.urlDecode.apply("a+b%2Bc") == "a+b+c")
    #expect(try ClipboardTextTransform.urlDecode.apply("%2520") == "%20")
  }

  @Test(arguments: ["%", "%A", "%GG", "%FF", "%C0%AF", "%ED%A0%80"])
  func invalidURLFails(_ input: String) {
    #expect(throws: Failure.invalidURL) { try ClipboardTextTransform.urlDecode.apply(input) }
  }

  @Test func base64AcceptsPaddedWrappedAndURLSafeText() throws {
    let text = "中 文\n🙂"
    let encoded = "5LitIOaWhwrwn5mC"
    #expect(try ClipboardTextTransform.base64Encode.apply(text) == encoded)
    #expect(try ClipboardTextTransform.base64Decode.apply(" 5LitIOaW\r\nhwrwn5mC ") == text)
    #expect(try ClipboardTextTransform.base64Decode.apply("4KC_") == "\u{083F}")
    #expect(try ClipboardTextTransform.base64Decode.apply("Zg==") == "f")
    #expect(try ClipboardTextTransform.base64Decode.apply("Zg") == "f")
    #expect(
      try ClipboardTextTransform.base64Decode.apply("77u/YQ==").utf8.elementsEqual("\u{FEFF}a".utf8)
    )
  }

  @Test(arguments: ["A", "Zg=", "Zh==", "Zg==!", "Zg==Zg==", "==", " \n "])
  func invalidBase64Fails(_ input: String) {
    #expect(throws: Failure.invalidBase64) { try ClipboardTextTransform.base64Decode.apply(input) }
  }

  @Test func decodersRejectBinaryNULAndCredentialOutput() throws {
    #expect(throws: Failure.invalidUTF8) { try ClipboardTextTransform.base64Decode.apply("/w==") }
    #expect(throws: Failure.invalidUTF8) { try ClipboardTextTransform.base64Decode.apply("wK8=") }
    #expect(throws: Failure.nulCharacter) { try ClipboardTextTransform.base64Decode.apply("YQBi") }
    #expect(throws: Failure.nulCharacter) { try ClipboardTextTransform.urlDecode.apply("a%00b") }

    let syntheticAssignment = "password=fixturepassphrase91"
    let encodedURL = try ClipboardTextTransform.urlEncode.apply(syntheticAssignment)
    let encodedBase64 = try ClipboardTextTransform.base64Encode.apply(syntheticAssignment)
    for (transform, input) in [
      (ClipboardTextTransform.urlDecode, encodedURL),
      (ClipboardTextTransform.base64Decode, encodedBase64),
    ] {
      #expect(throws: Failure.credentialDetected) { try transform.apply(input) }
    }

    let encodedMetadata = "password_min_length%3D12"
    #expect(try ClipboardTextTransform.urlDecode.apply(encodedMetadata) == "password_min_length=12")
  }

  @Test func validatesInputForEveryOperation() {
    let inputAboveLimit = String(repeating: "中", count: 21_846)
    for transform in ClipboardTextTransform.allCases {
      #expect(throws: Failure.emptyInput) { try transform.apply("") }
      #expect(throws: Failure.nulCharacter) { try transform.apply("a\0b") }
      #expect(throws: Failure.inputTooLarge) { try transform.apply(inputAboveLimit) }
      #expect(!transform.title.isEmpty)
    }
    #expect(Set(ClipboardTextTransform.allCases.map(\.title)).count == 12)
    #expect(throws: Failure.emptyOutput) { try ClipboardTextTransform.trim.apply(" \t\r\n") }
  }

  @Test func enforcesInclusiveUTF8OutputBoundary() throws {
    let limit = 65_536
    let maximumInput = String(repeating: "🙂", count: limit / 4)
    #expect(try ClipboardTextTransform.trim.apply(maximumInput) == maximumInput)
    #expect(throws: Failure.inputTooLarge) {
      try ClipboardTextTransform.trim.apply(maximumInput + "x")
    }

    let percentInput = String(repeating: " ", count: limit / 3) + "x"
    #expect(try ClipboardTextTransform.urlEncode.apply(percentInput).utf8.count == limit)
    #expect(throws: Failure.outputTooLarge) {
      try ClipboardTextTransform.urlEncode.apply(percentInput + "x")
    }
    let base64Input = String(repeating: "a", count: limit / 4 * 3)
    #expect(try ClipboardTextTransform.base64Encode.apply(base64Input).utf8.count == limit)
    #expect(throws: Failure.outputTooLarge) {
      try ClipboardTextTransform.base64Encode.apply(base64Input + "x")
    }
    let largestPretty = "[\"" + String(repeating: "x", count: limit - 8) + "\"]"
    #expect(try ClipboardTextTransform.jsonPretty.apply(largestPretty).utf8.count == limit)
    #expect(throws: Failure.outputTooLarge) {
      try ClipboardTextTransform.jsonPretty.apply(
        largestPretty.replacingOccurrences(of: "\"]", with: "x\"]"))
    }
  }

  @Test func credentialCheckIncludesEndOfMaximumSizeDecodedText() throws {
    let assignment = "\npassword=fixturepassphrase91"
    let prefix = String(repeating: "a", count: 65_536 - assignment.utf8.count - 4)
    let encoded = prefix + "%0Apassword%3Dfixturepassphrase91"
    #expect(encoded.utf8.count == 65_536)
    #expect(throws: Failure.credentialDetected) {
      try ClipboardTextTransform.urlDecode.apply(encoded)
    }
    #expect(
      try ClipboardTextTransform.urlDecode.apply(String(repeating: "a", count: 65_536)).utf8.count
        == 65_536)
  }
}
