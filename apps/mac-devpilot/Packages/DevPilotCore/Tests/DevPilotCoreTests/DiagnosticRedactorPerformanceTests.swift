import Foundation
import Testing

@testable import DevPilotCore

@Suite("Diagnostic redactor performance")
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
}
