import Foundation
import Testing

@testable import DevPilotCore

@Suite("Clipboard Wave 2A core primitives")
struct ClipboardWave2CoreTests {
  // MARK: - 1. ClipboardContentCategory.classify

  @Test func classifyRecognizesHexRGBAndHSLColors() {
    let colorSamples = [
      "#fff",
      "#f0a8",
      "#1A2B3C",
      "#FF008080",
      "rgb(255, 128, 0)",
      "  rgb(100%, 0%, 50%) \n",
      "rgb(0 128 255 / 50%)",
      "rgba(10, 20, 30, 0.25)",
      "rgba(255 0 0 / 50%)",
      "hsl(120, 100%, 50%)",
      "hsl(240deg, 100%, 50%)",
      "hsla(0, 100%, 50%, 0.5)",
      "hsla(120 100% 50% / 25%)",
    ]

    for sample in colorSamples {
      #expect(
        ClipboardContentCategory.classify(sample) == .color,
        "Expected color classification for \(sample)"
      )
    }

    for nonColor in [
      "rgb(300, 0, 0)",
      "hsl(400, 50%, 50%)",
      "#12345",
      "not a color",
      "color: rgb(1, 2, 3);",
      "https://example.com/#ffffff",
    ] {
      #expect(
        ClipboardContentCategory.classify(nonColor) != .color,
        "Expected non-color classification for \(nonColor)"
      )
    }
  }

  // MARK: - 2. ClipboardCodeHighlighter

  @Test func codeHighlighterDetectsAndRoundTripsAllLanguages() {
    let samples: [(ClipboardCodeLanguage, String)] = [
      (
        .swift,
        """
        import Foundation
        public struct Greeter {
          public func greet(name: String) -> String {
            // Line comment
            /* Nested /* block */ comment */
            return "Hello, \\(name)"
          }
        }
        """
      ),
      (
        .json,
        """
        {
          "name": "devpilot",
          "count": 42,
          "enabled": true,
          "empty": null,
          "ratio": -3.14
        }
        """
      ),
      (
        .shell,
        """
        #!/bin/bash
        # Build package
        export MODE="release"
        swift test --filter Foo && echo "$MODE"
        """
      ),
      (
        .sql,
        """
        -- Active users query
        SELECT u.id, u.name
        FROM users u /* join comment */
        WHERE u.status = 'active' AND u.score >= 10;
        """
      ),
      (
        .python,
        """
        def greet(name: str) -> str:
            # Greeting helper
            message = f"hello {name}"
            return message
        """
      ),
      (
        .javascript,
        """
        export const add = (a, b) => {
          // sum
          console.log(`value=${a + b}`);
          return a + b;
        };
        """
      ),
      (
        .typescript,
        """
        export interface User {
          readonly id: number;
          name: string;
          active: boolean;
        }
        """
      ),
      (
        .go,
        """
        package main
        import "fmt"
        func main() {
          msg := "hello"
          fmt.Println(msg)
        }
        """
      ),
      (
        .rust,
        """
        pub fn add(a: i32, b: i32) -> i32 {
          let sum = a + b;
          println!("sum={}", sum);
          sum
        }
        """
      ),
      (
        .yaml,
        """
        # Config
        name: devpilot
        version: 2
        enabled: true
        items:
          - alpha
          - "beta"
        """
      ),
      (
        .html,
        """
        <!DOCTYPE html>
        <html>
          <body>
            <!-- header -->
            <div class="card" data-id='1'>Hello</div>
          </body>
        </html>
        """
      ),
      (
        .xml,
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <config env="prod">
          <!-- note -->
          <item id="1" />
        </config>
        """
      ),
      (
        .markdown,
        """
        # Title

        - item with `inline code`
        - link to [docs](https://example.invalid)

        ```swift
        let x = 1
        ```
        """
      ),
    ]

    for (expectedLanguage, source) in samples {
      let detected = ClipboardCodeHighlighter.detectLanguage(forText: source)
      #expect(detected == expectedLanguage, "Expected \(expectedLanguage), got \(detected)")

      let result = ClipboardCodeHighlighter.highlight(source)
      #expect(result.language == expectedLanguage)
      #expect(result.tokens.map(\.text).joined() == source)

      // Verify adjacent token coalescing invariant.
      for pair in zip(result.tokens, result.tokens.dropFirst()) {
        #expect(pair.0.kind != pair.1.kind, "Adjacent tokens of same kind were not coalesced")
      }
    }

    // Plain prose falls back to .plainText.
    let prose = "今天下午三点开会，请提前准备好演示文稿。"
    #expect(ClipboardCodeHighlighter.detectLanguage(forText: prose) == .plainText)
    let proseResult = ClipboardCodeHighlighter.highlight(prose)
    #expect(proseResult.language == .plainText)
    #expect(proseResult.tokens == [ClipboardCodeToken(kind: .plain, text: prose)])
  }

  @Test func codeHighlighterHandlesEmptyOversizedAndMalformedInputs() {
    let emptyResult = ClipboardCodeHighlighter.highlight("")
    #expect(emptyResult.language == .plainText)
    #expect(emptyResult.tokens.isEmpty)
    #expect(emptyResult.tokens.map(\.text).joined() == "")

    let oversized = "let x = \"" + String(repeating: "a", count: ClipboardCodeHighlighter.maxHighlightBytes) + "\""
    #expect(ClipboardCodeHighlighter.detectLanguage(forText: oversized) == .plainText)
    let oversizedResult = ClipboardCodeHighlighter.highlight(oversized, language: .swift)
    #expect(oversizedResult.language == .plainText)
    #expect(oversizedResult.tokens == [ClipboardCodeToken(kind: .plain, text: oversized)])

    // Unterminated strings & block comments must finish in linear time and preserve exact text.
    let malformedInputs: [(ClipboardCodeLanguage, String)] = [
      (.swift, "let s = \"unterminated\\"),
      (.swift, "let t = \"\"\"unterminated triple quote"),
      (.swift, "/* outer /* inner unclosed comment"),
      (.json, "{\"key\": \"unterminated"),
      (.sql, "SELECT 'unterminated''string /* unclosed"),
      (.shell, "echo \"unterminated 'single"),
      (.html, "<!-- unclosed comment <div attr=\"unterminated"),
      (.markdown, "# heading\n```swift\nlet unclosed = 1"),
      (.python, "def f():\n    x = \"\"\"unterminated"),
      (.rust, "fn f<'a>(s: &'a str) -> &'a str { /* unclosed"),
    ]
    for (lang, text) in malformedInputs {
      let result = ClipboardCodeHighlighter.highlight(text, language: lang)
      #expect(result.language == lang)
      #expect(result.tokens.map(\.text).joined() == text)
    }

    // Two shell comment lines without shebang should not misclassify as markdown.
    let shellComments = "# Step 1\n# Step 2\necho hello"
    #expect(ClipboardCodeHighlighter.detectLanguage(forText: shellComments) == .plainText
      || ClipboardCodeHighlighter.detectLanguage(forText: shellComments) == .shell)
    #expect(ClipboardCodeHighlighter.detectLanguage(forText: shellComments) != .markdown)
  }

  @Test func codeHighlighterLanguageTitlesAndCategoryOverrides() {
    for language in ClipboardCodeLanguage.allCases {
      #expect(!language.title.isEmpty)
    }
    #expect(
      ClipboardCodeHighlighter.detectLanguage(
        forText: "func foo() {}", fallbackCategory: .color) == .plainText
    )
    #expect(
      ClipboardCodeHighlighter.detectLanguage(
        forText: "https://example.invalid/path", fallbackCategory: .link) == .plainText
    )
  }

  // MARK: - 3. ClipboardBackup progress callbacks

  @Test func backupProgressCallbacksAreMonotonicBoundedAndComplete() async throws {
    let fixture = try BackupFixture()
    let repository = try await fixture.openHistory()
    try await repository.record(text: "record one", sourceBundleID: "com.example.one")
    try await repository.record(text: "record two", sourceBundleID: "com.example.two")
    try await repository.record(text: "record three", sourceBundleID: "com.example.three")
    let saved = try await repository.backupEntries()
    #expect(saved.count == 3)

    let exportRecorder = ProgressRecorder()
    try await ClipboardBackup.export(
      saved,
      to: fixture.archive,
      password: "fixture-password-123",
      repository: repository,
      onProgress: { progress in
        exportRecorder.record(progress)
      }
    )

    let exportEvents = exportRecorder.snapshot()
    #expect(exportEvents.count >= 3)
    assertMonotonicAndComplete(exportEvents, expectedLabelNotContaining: "fixture-password-123")
    #expect(exportEvents.first?.phase == "derivingKey")
    #expect(exportEvents.last?.phase == "completed")

    let readRecorder = ProgressRecorder()
    let restored = try await ClipboardBackup.read(
      from: fixture.archive,
      password: "fixture-password-123",
      onProgress: { progress in
        readRecorder.record(progress)
      }
    )
    #expect(restored.count == 3)

    let readEvents = readRecorder.snapshot()
    #expect(readEvents.count >= 3)
    assertMonotonicAndComplete(readEvents, expectedLabelNotContaining: "fixture-password-123")
    #expect(readEvents.first?.phase == "derivingKey")
    #expect(readEvents.last?.phase == "completed")

    // Empty archive also emits monotonic start -> completion.
    let emptyArchive = fixture.root.appendingPathComponent("empty.dpclip")
    let emptyExportRecorder = ProgressRecorder()
    try await ClipboardBackup.export(
      [],
      to: emptyArchive,
      password: "fixture-password-123",
      repository: repository,
      onProgress: { emptyExportRecorder.record($0) }
    )
    assertMonotonicAndComplete(
      emptyExportRecorder.snapshot(), expectedLabelNotContaining: "fixture-password-123")

    let emptyReadRecorder = ProgressRecorder()
    let emptyRestored = try await ClipboardBackup.read(
      from: emptyArchive,
      password: "fixture-password-123",
      onProgress: { emptyReadRecorder.record($0) }
    )
    #expect(emptyRestored.isEmpty)
    assertMonotonicAndComplete(
      emptyReadRecorder.snapshot(), expectedLabelNotContaining: "fixture-password-123")

    // Fraction edge cases.
    #expect(ClipboardBackupProgress(completed: 0, total: 0, phase: "idle").fraction == 0.0)
    #expect(ClipboardBackupProgress(completed: 5, total: 2, phase: "done").fraction == 1.0)
    #expect(ClipboardBackupProgress(completed: -1, total: 4, phase: "init").completed == 0)
  }

  private func assertMonotonicAndComplete(
    _ events: [ClipboardBackupProgress],
    expectedLabelNotContaining secret: String
  ) {
    #expect(!events.isEmpty)
    var previousCompleted = -1
    var previousFraction = -1.0
    for event in events {
      #expect(event.total > 0)
      #expect(event.completed >= previousCompleted)
      #expect(event.completed <= event.total)
      #expect(event.fraction >= 0.0 && event.fraction <= 1.0)
      #expect(event.fraction >= previousFraction)
      #expect(!event.phase.isEmpty)
      #expect(!event.phase.contains(secret))
      previousCompleted = event.completed
      previousFraction = event.fraction
    }
    if let last = events.last {
      #expect(last.completed == last.total)
      #expect(last.fraction == 1.0)
    }
  }

  // MARK: - 4. ClipboardCaptureRuleEngine validation & evaluation

  @Test func captureRuleValidationRejectsInvalidCatalogs() {
    let validRule = ClipboardCaptureRule(
      name: "SQL Tagging",
      enabled: true,
      sortOrder: 0,
      matchLogic: .all,
      conditions: [.formatTag(.code), .sourceBundleIDs(["com.example.editor"])],
      actions: [.assignGroup("Dev"), .addTags(["sql", "query"]), .setFavorite]
    )
    let validCatalog = ClipboardAutomationCatalog(autoRulesEnabled: true, rules: [validRule])
    #expect(ClipboardCaptureRuleEngine.validate(validCatalog))

    // Bad version.
    #expect(
      !ClipboardCaptureRuleEngine.validate(
        ClipboardAutomationCatalog(version: 2, autoRulesEnabled: false, rules: [])
      )
    )

    // Duplicate rule ID.
    let duplicateID = UUID()
    let dupA = ClipboardCaptureRule(
      id: duplicateID, name: "A", conditions: [.entryKind(.text)], actions: [.setFavorite])
    let dupB = ClipboardCaptureRule(
      id: duplicateID, name: "B", conditions: [.entryKind(.text)], actions: [.setFavorite])
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [dupA, dupB])))

    // Too many rules (> 32).
    let tooManyRules = (0...ClipboardAutomationCatalog.maxRules).map { index in
      ClipboardCaptureRule(
        name: "Rule \(index)",
        conditions: [.entryKind(.text)],
        actions: [.setFavorite]
      )
    }
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: tooManyRules)))

    // Empty conditions.
    let emptyConditions = ClipboardCaptureRule(
      name: "No Cond", conditions: [], actions: [.setFavorite])
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [emptyConditions])))

    // Empty actions.
    let emptyActions = ClipboardCaptureRule(
      name: "No Act", conditions: [.entryKind(.text)], actions: [])
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [emptyActions])))

    // Too many conditions (> 8).
    let tooManyConditions = Array(
      repeating: ClipboardCaptureRule.Condition.entryKind(.text),
      count: ClipboardAutomationCatalog.maxConditionsPerRule + 1
    )
    let badCondRule = ClipboardCaptureRule(
      name: "Many Conds", conditions: tooManyConditions, actions: [.setFavorite])
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [badCondRule])))

    // Too many actions (> 6).
    let tooManyActions = Array(
      repeating: ClipboardCaptureRule.Action.setFavorite,
      count: ClipboardAutomationCatalog.maxActionsPerRule + 1
    )
    let badActRule = ClipboardCaptureRule(
      name: "Many Acts", conditions: [.entryKind(.text)], actions: tooManyActions)
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [badActRule])))

    // Control characters in name / match text / group / tag.
    let ctrlName = ClipboardCaptureRule(
      name: "Bad\nName", conditions: [.entryKind(.text)], actions: [.setFavorite])
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [ctrlName])))

    let ctrlMatch = ClipboardCaptureRule(
      name: "Bad Match", conditions: [.containsText("foo\u{00}bar")], actions: [.setFavorite])
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [ctrlMatch])))

    let ctrlGroup = ClipboardCaptureRule(
      name: "Bad Group", conditions: [.entryKind(.text)], actions: [.assignGroup("A\tB")])
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [ctrlGroup])))

    let ctrlTag = ClipboardCaptureRule(
      name: "Bad Tag", conditions: [.entryKind(.text)], actions: [.addTags(["ok", "bad\r"])])
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [ctrlTag])))

    // Uppercase or invalid bundle ID.
    let upperBundle = ClipboardCaptureRule(
      name: "Upper ID",
      conditions: [.sourceBundleIDs(["com.Example.App"])],
      actions: [.setFavorite]
    )
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [upperBundle])))

    let badBundle = ClipboardCaptureRule(
      name: "Invalid ID",
      conditions: [.sourceBundleIDs(["com..example"])],
      actions: [.setFavorite]
    )
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [badBundle])))

    // Oversized group / tag / too many tags.
    let longGroup = ClipboardCaptureRule(
      name: "Long Group",
      conditions: [.entryKind(.text)],
      actions: [.assignGroup(String(repeating: "g", count: 65))]
    )
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [longGroup])))

    let longTag = ClipboardCaptureRule(
      name: "Long Tag",
      conditions: [.entryKind(.text)],
      actions: [.addTags([String(repeating: "t", count: 33)])]
    )
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [longTag])))

    let tooManyTags = ClipboardCaptureRule(
      name: "Many Tags",
      conditions: [.entryKind(.text)],
      actions: [.addTags((0..<17).map { "t\($0)" })]
    )
    #expect(!ClipboardCaptureRuleEngine.validate(ClipboardAutomationCatalog(rules: [tooManyTags])))

    // Oversized encoded catalog (> 64 KiB).
    let oversizedRules = (0..<ClipboardAutomationCatalog.maxRules).map { index in
      ClipboardCaptureRule(
        name: "Big \(index) " + String(repeating: "n", count: 55),
        conditions: Array(
          repeating: .containsText(String(repeating: "x", count: 120)),
          count: ClipboardAutomationCatalog.maxConditionsPerRule
        ),
        actions: Array(
          repeating: .addTags((0..<16).map { "tag\($0)-" + String(repeating: "z", count: 25) }),
          count: ClipboardAutomationCatalog.maxActionsPerRule
        )
      )
    }
    let oversizedCatalog = ClipboardAutomationCatalog(rules: oversizedRules)
    #expect(!ClipboardCaptureRuleEngine.validate(oversizedCatalog))
  }

  @Test func captureRuleEvaluationCoversLogicPriorityShortCircuitAndBounds() {
    let disabledCatalog = ClipboardAutomationCatalog(
      autoRulesEnabled: false,
      rules: [
        ClipboardCaptureRule(
          name: "Would Skip",
          enabled: true,
          sortOrder: 0,
          conditions: [.entryKind(.text)],
          actions: [.skipCapture]
        )
      ]
    )
    let disabledOutcome = ClipboardCaptureRuleEngine.evaluate(
      catalog: disabledCatalog,
      kind: .text,
      text: "hello",
      category: .text,
      sourceBundleID: "com.example.App"
    )
    #expect(disabledOutcome == ClipboardCaptureRuleOutcome())

    let ruleFirst = ClipboardCaptureRule(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
      name: "First Group And Tags",
      enabled: true,
      sortOrder: 1,
      matchLogic: .all,
      conditions: [
        .entryKind(.text),
        .sourceBundleIDs(["com.example.app"]),
        .textPrefix("https://"),
        .textSuffix("/docs"),
        .containsText("example"),
      ],
      actions: [
        .assignGroup("Primary"),
        .addTags((0..<10).map { "tag-\($0)" } + ["tag-0", "tag-1"]),
        .setFavorite,
      ]
    )
    let ruleSecond = ClipboardCaptureRule(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
      name: "Second Group Loses And Tags Cap At 16",
      enabled: true,
      sortOrder: 2,
      matchLogic: .any,
      conditions: [.formatTag(.json), .formatTag(.url)],
      actions: [
        .assignGroup("Secondary"),
        .addTags((8..<22).map { "tag-\($0)" }),
      ]
    )
    let ruleDisabled = ClipboardCaptureRule(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
      name: "Disabled Skip",
      enabled: false,
      sortOrder: 0,
      matchLogic: .all,
      conditions: [.entryKind(.text)],
      actions: [.skipCapture]
    )

    let catalog = ClipboardAutomationCatalog(
      autoRulesEnabled: true,
      rules: [ruleSecond, ruleDisabled, ruleFirst]
    )
    let outcome = ClipboardCaptureRuleEngine.evaluate(
      catalog: catalog,
      kind: .text,
      text: "https://example.invalid/docs",
      category: .link,
      sourceBundleID: "com.EXAMPLE.app"
    )
    #expect(!outcome.skipCapture)
    #expect(outcome.group == "Primary")
    #expect(outcome.setFavorite)
    #expect(outcome.tags.count == 16)
    #expect(Set(outcome.tags).count == 16)
    #expect(outcome.matchedRuleIDs == [ruleFirst.id, ruleSecond.id])

    // Skip capture short-circuits, clears prior group/tags/favorite, and stops later rules.
    let skipRule = ClipboardCaptureRule(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
      name: "Skip Secrets",
      enabled: true,
      sortOrder: 2,
      matchLogic: .all,
      conditions: [.containsText("example")],
      actions: [.skipCapture]
    )
    let ruleAfterSkip = ClipboardCaptureRule(
      id: UUID(uuidString: "00000000-0000-0000-0000-000000000005")!,
      name: "Should Not Run",
      enabled: true,
      sortOrder: 3,
      matchLogic: .all,
      conditions: [.entryKind(.text)],
      actions: [.assignGroup("AfterSkip")]
    )
    let skipCatalog = ClipboardAutomationCatalog(
      autoRulesEnabled: true,
      rules: [ruleAfterSkip, ruleFirst, skipRule]
    )
    let skipOutcome = ClipboardCaptureRuleEngine.evaluate(
      catalog: skipCatalog,
      kind: .text,
      text: "https://example.invalid/docs",
      category: .link,
      sourceBundleID: "com.example.app"
    )
    #expect(skipOutcome.skipCapture)
    #expect(skipOutcome.group == nil)
    #expect(skipOutcome.tags.isEmpty)
    #expect(!skipOutcome.setFavorite)
    #expect(skipOutcome.matchedRuleIDs == [ruleFirst.id, skipRule.id])
  }

  @Test func captureRuleCatalogRoundTripsCodable() throws {
    let catalog = ClipboardAutomationCatalog(
      autoRulesEnabled: true,
      rules: [
        ClipboardCaptureRule(
          id: UUID(uuidString: "11111111-2222-3333-4444-555555555555")!,
          name: "Code Rule",
          enabled: true,
          sortOrder: 5,
          matchLogic: .any,
          conditions: [.formatTag(.code), .textPrefix("SELECT ")],
          actions: [.assignGroup("SQL"), .addTags(["db"]), .setFavorite]
        )
      ]
    )
    let encoded = try JSONEncoder().encode(catalog)
    let decoded = try JSONDecoder().decode(ClipboardAutomationCatalog.self, from: encoded)
    #expect(decoded == catalog)
  }

  // MARK: - Helpers

  private final class ProgressRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [ClipboardBackupProgress] = []

    func record(_ progress: ClipboardBackupProgress) {
      lock.lock()
      defer { lock.unlock() }
      events.append(progress)
    }

    func snapshot() -> [ClipboardBackupProgress] {
      lock.lock()
      defer { lock.unlock() }
      return events
    }
  }

  private struct BackupFixture {
    let root: URL
    let storage: URL
    let archive: URL

    init() throws {
      root = FileManager.default.temporaryDirectory
        .appendingPathComponent("devpilot-w2a-backup-\(UUID().uuidString)")
      storage = root.appendingPathComponent("storage")
      archive = root.appendingPathComponent("backup.dpclip")
      try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func openHistory() async throws -> ClipboardHistoryRepository {
      let repository = ClipboardHistoryRepository(directory: storage)
      try await repository.setMode(.disk)
      return repository
    }
  }
}
