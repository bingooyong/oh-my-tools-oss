import Foundation
import Testing

@testable import DevPilotCore

@Suite("PasteMemo parity core primitives")
struct ClipboardPasteMemoParityTests {
  // MARK: - ClipboardColorParser

  @Test func colorParserParsesHexRGBAndHSLFormats() throws {
    for format in ClipboardColorFormat.allCases {
      #expect(!format.title.isEmpty)
    }

    let hex3 = try #require(ClipboardColorParser.parse("  #f0a \n"))
    #expect(hex3.formatted(.hex) == "#FF00AA")
    #expect(hex3.formatted(.rgb) == "rgb(255, 0, 170)")
    #expect(hex3.formatted(.rgba) == "rgba(255, 0, 170, 1)")
    #expect(hex3.formatted(.hsl) == "hsl(320, 100%, 50%)")
    #expect(!hex3.hasExplicitAlpha)

    let hex4 = try #require(ClipboardColorParser.parse("#f088"))
    #expect(hex4.hasExplicitAlpha)
    #expect(hex4.formatted(.hex) == "#FF008888")

    let hex6 = try #require(ClipboardColorParser.parse("#1a2b3c"))
    #expect(!hex6.hasExplicitAlpha)
    #expect(hex6.formatted(.hex) == "#1A2B3C")
    #expect(hex6.formatted(.rgb) == "rgb(26, 43, 60)")

    let hex8 = try #require(ClipboardColorParser.parse("#FF000080"))
    #expect(hex8.hasExplicitAlpha)
    #expect(hex8.formatted(.hex) == "#FF000080")
    #expect(hex8.formatted(.rgba) == "rgba(255, 0, 0, 0.502)")

    let rgbComma = try #require(ClipboardColorParser.parse("rgb(255, 128, 0)"))
    #expect(!rgbComma.hasExplicitAlpha)
    #expect(rgbComma.formatted(.hex) == "#FF8000")

    let rgbPercent = try #require(ClipboardColorParser.parse("rgb(100%, 0%, 50%)"))
    #expect(rgbPercent.formatted(.rgb) == "rgb(255, 0, 128)")

    let rgbSpaceAlpha = try #require(ClipboardColorParser.parse("rgb(0 128 255 / 50%)"))
    #expect(rgbSpaceAlpha.hasExplicitAlpha)
    #expect(rgbSpaceAlpha.formatted(.rgba) == "rgba(0, 128, 255, 0.5)")
    #expect(rgbSpaceAlpha.formatted(.hex) == "#0080FF80")

    let rgbaComma = try #require(ClipboardColorParser.parse("rgba(10, 20, 30, .25)"))
    #expect(rgbaComma.hasExplicitAlpha)
    #expect(rgbaComma.formatted(.rgba) == "rgba(10, 20, 30, 0.25)")

    let rgbaSpace = try #require(ClipboardColorParser.parse("rgba(255 0 0 / 0.5)"))
    #expect(rgbaSpace.hasExplicitAlpha)
    #expect(rgbaSpace.formatted(.rgba) == "rgba(255, 0, 0, 0.5)")

    let hslComma = try #require(ClipboardColorParser.parse("hsl(120, 100%, 50%)"))
    #expect(!hslComma.hasExplicitAlpha)
    #expect(hslComma.formatted(.hex) == "#00FF00")
    #expect(hslComma.formatted(.hsl) == "hsl(120, 100%, 50%)")

    let hslDeg = try #require(ClipboardColorParser.parse("hsl(240deg, 100%, 50%)"))
    #expect(hslDeg.formatted(.hex) == "#0000FF")

    let hslWrap360 = try #require(ClipboardColorParser.parse("hsl(360 100% 50%)"))
    #expect(hslWrap360.formatted(.hex) == "#FF0000")
    #expect(hslWrap360.formatted(.hsl) == "hsl(0, 100%, 50%)")

    let hslaComma = try #require(ClipboardColorParser.parse("hsla(0, 100%, 50%, 0.5)"))
    #expect(hslaComma.hasExplicitAlpha)
    #expect(hslaComma.formatted(.rgba) == "rgba(255, 0, 0, 0.5)")

    let hslaSpace = try #require(ClipboardColorParser.parse("hsla(120 100% 50% / 25%)"))
    #expect(hslaSpace.hasExplicitAlpha)
    #expect(hslaSpace.formatted(.rgba) == "rgba(0, 255, 0, 0.25)")
  }

  @Test func colorParserRejectsMalformedOutOfRangeAndOversizedInputs() {
    let oversized = " " + String(repeating: " ", count: ClipboardColorParser.maxInputBytes) + "#fff"
    for invalid in [
      "",
      "   ",
      oversized,
      "#12",
      "#12345",
      "#1234567",
      "#123456789",
      "#GGGGGG",
      "rgb(256, 0, 0)",
      "rgb(-1, 0, 0)",
      "rgb(101%, 0%, 0%)",
      "rgb(255, 50%, 0)",
      "rgb(255, 0)",
      "rgb(255, 0, 0, 0.5, 1)",
      "rgb(255, 0, 0 / 0.5)",
      "rgb(255 0 0 / 0.5 / 1)",
      "rgb(255 0 0 /)",
      "rgb (255, 0, 0)",
      "rgba(255, 0, 0)",
      "rgba(255 0 0)",
      "rgba(255, 0, 0, 1.5)",
      "rgba(255, 0, 0, -0.1)",
      "rgba(255, 0, 0, 120%)",
      "hsl(361, 50%, 50%)",
      "hsl(-1, 50%, 50%)",
      "hsl(120, 100, 50)",
      "hsl(120, 101%, 50%)",
      "hsl(120, 50%, 101%)",
      "hsla(120, 100%, 50%)",
      "hsla(120 100% 50%)",
      "rgb(NaN, 0, 0)",
      "rgb(1e2, 0, 0)",
      "rgb(0xFF, 0, 0)",
      "rgb(255,\n0, 0)",
      "oklch(0.5 0.1 120)",
      "red",
    ] {
      #expect(ClipboardColorParser.parse(invalid) == nil)
    }
  }

  // MARK: - ClipboardTransformRecipe

  @Test func builtInRecipesAreValidAndProduceExpectedOutputs() throws {
    let presets = ClipboardTransformRecipe.builtIn
    #expect(presets.count == 5)
    #expect(Set(presets.map(\.id)).count == 5)
    #expect(Set(presets.map(\.name)).count == 5)
    #expect(presets.allSatisfy { $0.isValid })

    let byID = Dictionary(uniqueKeysWithValues: presets.map { ($0.id, $0) })

    #expect(
      try byID["clean-url-trim"]?.apply(to: "  https://example.com/?a=1&utm_source=x&fbclid=y  ")
        == "https://example.com/?a=1"
    )
    #expect(
      try byID["collapse-unique-lines"]?.apply(to: "a\n\n\nb\n\na\n\n\nc")
        == "a\n\nb\nc"
    )
    #expect(
      try byID["trim-single-line"]?.apply(to: "  hello\nworld\r\n!  ")
        == "hello world !"
    )
    #expect(
      try byID["trim-json-pretty"]?.apply(to: "  {\"a\":1,\"b\":[2]}  ")
        == "{\n  \"a\": 1,\n  \"b\": [\n    2\n  ]\n}"
    )
    #expect(
      try byID["trim-lowercase"]?.apply(to: "  Hello WORLD  ")
        == "hello world"
    )
  }

  @Test func recipesSupportChainingCodableAndGuards() throws {
    let encodedURL = Data("https://example.com/?id=9&utm_medium=social&track=1".utf8)
      .base64EncodedString()
    let recipe = ClipboardTransformRecipe(
      id: "decode-clean",
      name: "解码并净化",
      steps: [.text(.base64Decode), .cleanURL(extraTrackingParameters: ["TRACK"])]
    )
    #expect(recipe.isValid)
    #expect(!recipe.steps[0].title.isEmpty)
    #expect(recipe.steps[1].title.contains("1"))

    let data = try JSONEncoder().encode(recipe)
    let decoded = try JSONDecoder().decode(ClipboardTransformRecipe.self, from: data)
    #expect(decoded == recipe)
    #expect(try decoded.apply(to: encodedURL) == "https://example.com/?id=9")

    // Invalid step counts and blank identity/name
    let emptySteps = ClipboardTransformRecipe(id: "empty", name: "空", steps: [])
    #expect(!emptySteps.isValid)
    #expect(throws: ClipboardTransformRecipe.Failure.invalidStepCount) {
      try emptySteps.apply(to: "hello")
    }
    let tooManySteps = ClipboardTransformRecipe(
      id: "many",
      name: "太多",
      steps: Array(repeating: .text(.trim), count: 7)
    )
    #expect(!tooManySteps.isValid)
    #expect(throws: ClipboardTransformRecipe.Failure.invalidStepCount) {
      try tooManySteps.apply(to: "hello")
    }
    let blankName = ClipboardTransformRecipe(id: "x", name: "   ", steps: [.text(.trim)])
    #expect(!blankName.isValid)
    #expect(throws: ClipboardTransformRecipe.Failure.invalidRecipe) {
      try blankName.apply(to: "hello")
    }

    // Input/output size, empty, NUL, and invalid URL checks
    #expect(throws: ClipboardTransformRecipe.Failure.emptyInput) {
      try recipe.apply(to: "")
    }
    #expect(throws: ClipboardTransformRecipe.Failure.nulCharacter) {
      try recipe.apply(to: "a\0b")
    }
    #expect(throws: ClipboardTransformRecipe.Failure.inputTooLarge) {
      try recipe.apply(to: String(repeating: "a", count: ClipboardCapturePolicy.maximumTextBytes + 1))
    }
    let expandRecipe = ClipboardTransformRecipe(
      id: "expand",
      name: "扩充",
      steps: [.text(.urlEncode)]
    )
    #expect(throws: ClipboardTransformRecipe.Failure.outputTooLarge) {
      try expandRecipe.apply(to: String(repeating: " ", count: 30_000))
    }
    let cleanOnly = ClipboardTransformRecipe(
      id: "clean-only",
      name: "仅净化",
      steps: [.cleanURL()]
    )
    #expect(throws: ClipboardTransformRecipe.Failure.invalidURL) {
      try cleanOnly.apply(to: "not a url")
    }

    // Egress secret scanner blocks credentials even for non-decoding steps
    let secret = "  ghp_syntheticfakefictionalvalue0000000  "
    let trimLower = try #require(ClipboardTransformRecipe.builtIn.first { $0.id == "trim-lowercase" })
    do {
      _ = try trimLower.apply(to: secret)
      Issue.record("Expected credentialDetected error")
    } catch let error as ClipboardTransformRecipe.Failure {
      #expect(error == .credentialDetected)
      #expect(error.errorDescription?.contains("ghp_") == false)
    }

    let encodedSecret = Data("password=fixturepassphrase91".utf8).base64EncodedString()
    let decodeOnly = ClipboardTransformRecipe(
      id: "b64",
      name: "解码",
      steps: [.text(.base64Decode)]
    )
    #expect(throws: ClipboardTransformRecipe.Failure.credentialDetected) {
      try decodeOnly.apply(to: encodedSecret)
    }
  }

  // MARK: - ClipboardQueueSplitter

  @Test func queueSplitterHandlesDelimitersTrimmingSecretsAndCaps() throws {
    for delimiter in [
      ClipboardSplitDelimiter.newline,
      .comma,
      .semicolon,
      .tab,
      .custom("::"),
    ] {
      #expect(!delimiter.title.isEmpty)
    }

    let mixed = "  first  \r\n\n  ghp_syntheticfakefictionalvalue0000000  \nsecond\u{2028}password=fixturepassphrase91\n  \nthird"
    let res = try #require(ClipboardQueueSplitter.split(mixed, delimiter: .newline))
    #expect(res.segments == ["first", "second", "third"])
    #expect(res.skippedEmptyCount == 2)
    #expect(res.skippedSecretCount == 2)
    #expect(res.truncatedCount == 0)

    let commaTrimmed = try #require(ClipboardQueueSplitter.split(" a, , b, ", delimiter: .comma))
    #expect(commaTrimmed == ClipboardSplitResult(segments: ["a", "b"], skippedEmptyCount: 2, skippedSecretCount: 0, truncatedCount: 0))

    let commaUntrimmed = try #require(
      ClipboardQueueSplitter.split(" a, , b", delimiter: .comma, trimWhitespace: false)
    )
    #expect(commaUntrimmed.segments == [" a", " ", " b"])
    #expect(commaUntrimmed.skippedEmptyCount == 0)

    let semi = try #require(ClipboardQueueSplitter.split("one;two;;three", delimiter: .semicolon))
    #expect(semi.segments == ["one", "two", "three"])
    #expect(semi.skippedEmptyCount == 1)

    let tabbed = try #require(ClipboardQueueSplitter.split("x\ty\t\tz", delimiter: .tab))
    #expect(tabbed.segments == ["x", "y", "z"])
    #expect(tabbed.skippedEmptyCount == 1)

    let custom = try #require(ClipboardQueueSplitter.split("alpha::beta::::gamma", delimiter: .custom("::")))
    #expect(custom.segments == ["alpha", "beta", "gamma"])
    #expect(custom.skippedEmptyCount == 1)

    // 50-item cap even when caller requests more
    let manyLines = (1...65).map { "item-\($0)" }.joined(separator: "\n")
    let capped = try #require(ClipboardQueueSplitter.split(manyLines, delimiter: .newline, maxItems: 100))
    #expect(capped.segments.count == 50)
    #expect(capped.segments.first == "item-1")
    #expect(capped.segments.last == "item-50")
    #expect(capped.truncatedCount == 15)

    let smallCap = try #require(ClipboardQueueSplitter.split("a,b,c,d", delimiter: .comma, maxItems: 2))
    #expect(smallCap.segments == ["a", "b"])
    #expect(smallCap.truncatedCount == 2)

    let zeroCap = try #require(ClipboardQueueSplitter.split("a,b", delimiter: .comma, maxItems: -5))
    #expect(zeroCap.segments.isEmpty)
    #expect(zeroCap.truncatedCount == 2)
  }

  @Test func queueSplitterRejectsInvalidInputs() {
    #expect(ClipboardQueueSplitter.split("", delimiter: .newline) == nil)
    #expect(ClipboardQueueSplitter.split("a\0b", delimiter: .newline) == nil)
    #expect(
      ClipboardQueueSplitter.split(
        String(repeating: "a", count: ClipboardCapturePolicy.maximumTextBytes + 1),
        delimiter: .newline
      ) == nil
    )
    #expect(ClipboardQueueSplitter.split("a,b", delimiter: .custom("")) == nil)
    #expect(ClipboardQueueSplitter.split("a,b", delimiter: .custom("\0")) == nil)
  }
}
