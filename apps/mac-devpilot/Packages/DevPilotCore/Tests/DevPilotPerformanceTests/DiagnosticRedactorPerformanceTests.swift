import Foundation
import Testing

@testable import DevPilotCore

@Suite("Diagnostic redactor performance", .serialized)
struct DiagnosticRedactorPerformanceTests {
  @Test func adversarialInputsStayWithinBudget() {
    let redactor = DiagnosticRedactor()
    for size in [4_096, 8_192, 65_536] {
      let inputs = [
        String(repeating: "a", count: size) + "token",
        String(repeating: "key", count: size / 3) + " without separator",
        String(repeating: "scheme://", count: size / 9) + "tail",
        "https://example.test/?" + String(repeating: "x", count: size),
      ]
      for input in inputs {
        let samples = (0..<3).map { _ -> Duration in
          let start = ContinuousClock.now
          _ = redactor.redact(input)
          return start.duration(to: .now)
        }
        #expect((samples.min() ?? .seconds(1)) <= .milliseconds(100))
      }
    }
  }

  @Test func required64KiBAdversarialInputsStayWithinBudget() {
    let redactor = DiagnosticRedactor()
    let inputs = [
      ("dot-run", String(repeating: "a.", count: 32_768)),
      ("plus-run", String(repeating: "a+", count: 32_768)),
      ("reverse-dns", String(repeating: "com.apple.dev.", count: 4_680)),
      ("quotes", String(repeating: #"\"password\": \"secret\", "#, count: 2_520)),
      ("many-lines", String(repeating: "password=secret\r\n", count: 3_855)),
      ("emoji", String(repeating: "🚀", count: 16_384)),
    ]
    for (name, input) in inputs {
      let start = ContinuousClock.now
      _ = redactor.redact(input)
      let elapsed = start.duration(to: .now)
      print("DiagnosticRedactor \(name): \(elapsed)")
      #expect(input.utf8.count <= 65_536)
      #expect(elapsed <= .milliseconds(100))
    }
  }
}
