import Testing

@testable import DevPilotCore

struct ClipboardTextRecognizerTests {
  @Test func recognizesOnlyBoundedNonSensitiveText() throws {
    typealias OCR = ClipboardTextRecognizer
    #expect(try OCR.indexableText(["  中文", "English  "]) == "中文\nEnglish")
    #expect(throws: OCR.Failure.empty) { try OCR.indexableText([" \t", ""]) }
    #expect(throws: OCR.Failure.tooLong) {
      try OCR.indexableText([String(repeating: "图", count: 5462)])
    }
    #expect(throws: OCR.Failure.sensitive) {
      try OCR.indexableText(["sample", "password=synthetic-fixture-only"])
    }
  }
}
