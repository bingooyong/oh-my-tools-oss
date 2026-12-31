import Foundation
import Testing

@testable import DevPilotCore

@Suite struct ClipboardOrganizerTests {
  private let baseDate = Date(timeIntervalSinceReferenceDate: 750_000_000)

  private actor RecordingInferenceMock: ClipboardOrganizingInference {
    struct Call: Sendable {
      let systemPrompt: String
      let userPrompt: String
    }

    private let handler: @Sendable (String, String) throws -> String
    private(set) var calls: [Call] = []

    init(handler: @escaping @Sendable (String, String) throws -> String) {
      self.handler = handler
    }

    func completeJSON(systemPrompt: String, userPrompt: String) async throws -> String {
      calls.append(Call(systemPrompt: systemPrompt, userPrompt: userPrompt))
      return try handler(systemPrompt, userPrompt)
    }
  }

  @Test func l0SecretIsolationExcludesScannerMatchesAndTransientEntriesFromPrompts() async throws {
    let secretText = "ghp_EXAMPLE1234567890abcdef1234567890"
    let transientText = "one-time generated passphrase"
    let safeText = "swift test --package-path apps/mac-devpilot/Packages/DevPilotCore"
    let secretOCRImage = ClipboardImage(
      pngData: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 0, count: 32),
      pixelWidth: 100,
      pixelHeight: 100
    )

    let secretEntry = ClipboardEntry(
      id: UUID(), kind: .text, text: secretText, copiedAt: baseDate)
    let transientEntry = ClipboardEntry(
      id: UUID(), kind: .text, text: transientText, copiedAt: baseDate)
    let secretImageEntry = ClipboardEntry(
      id: UUID(), kind: .image, image: secretOCRImage, copiedAt: baseDate,
      annotation: ClipboardAnnotation(ocrText: "password=anexamplephrase"))
    let safeEntry = ClipboardEntry(
      id: UUID(), kind: .text, text: safeText, copiedAt: baseDate)

    let mock = RecordingInferenceMock { _, userPrompt in
      #expect(!userPrompt.contains(secretText))
      #expect(!userPrompt.contains(transientText))
      #expect(!userPrompt.contains("anexamplephrase"))
      #expect(!userPrompt.contains(secretEntry.id.uuidString))
      #expect(!userPrompt.contains(transientEntry.id.uuidString))
      #expect(!userPrompt.contains(secretImageEntry.id.uuidString))
      #expect(userPrompt.contains(safeEntry.id.uuidString))

      return """
        {"items":[{"id":"\(safeEntry.id.uuidString)","group":"DevTools","tags":["swift","cli"],"note":"Run core tests","recommendation":"keepForever","reason":"Reusable test command."}]}
        """
    }

    let engine = ClipboardOrganizerEngine(inference: mock)
    let plan = try await engine.organize([
      ClipboardOrganizerCandidate(entry: secretEntry),
      ClipboardOrganizerCandidate(entry: transientEntry, isSecretTransient: true),
      ClipboardOrganizerCandidate(entry: secretImageEntry),
      ClipboardOrganizerCandidate(entry: safeEntry),
    ])

    let calls = await mock.calls
    #expect(calls.count == 1)
    #expect(plan.batchCount == 1)
    #expect(plan.items.count == 4)
    #expect(plan.sensitiveItems.map(\.id) == [secretEntry.id, transientEntry.id, secretImageEntry.id])
    #expect(plan.sensitiveItems.allSatisfy { !$0.usedInference })
    #expect(plan.items[0].matchedSecretRule == .githubToken)
    #expect(plan.items[1].matchedSecretRule == nil)
    #expect(plan.items[2].matchedSecretRule == .credentialAssignment)
    #expect(plan.keepForeverItems.map(\.id) == [safeEntry.id])
  }

  @Test func allSensitiveEntriesSkipInferenceCompletely() async throws {
    let entry = ClipboardEntry(
      id: UUID(), kind: .text, text: "sk-proj-EXAMPLE1234567890abcdef1234567890",
      copiedAt: baseDate)
    let mock = RecordingInferenceMock { _, _ in
      Issue.record("Inference should not be invoked when all entries are sensitive")
      return "{\"items\":[]}"
    }

    let engine = ClipboardOrganizerEngine(inference: mock)
    let plan = try await engine.organize([entry])

    #expect(await mock.calls.isEmpty)
    #expect(plan.batchCount == 0)
    #expect(plan.sensitiveItems.count == 1)
    #expect(plan.sensitiveItems.first?.recommendation == .sensitiveTransient)
  }

  @Test func deterministicL0FormatTaggingCoversAllFormats() {
    let jsonEntry = ClipboardEntry(
      id: UUID(), text: "  {\"service\": \"gateway\", \"port\": 8080} ", copiedAt: baseDate)
    let urlEntry = ClipboardEntry(
      id: UUID(), text: "https://developer.apple.com/documentation/swift", copiedAt: baseDate)
    let shellEntry = ClipboardEntry(
      id: UUID(), text: "git status -sb && swift test", copiedAt: baseDate)
    let stackEntry = ClipboardEntry(
      id: UUID(),
      text: """
        Traceback (most recent call last):
          File "worker.py", line 42, in run
            execute()
        """,
      copiedAt: baseDate)
    let codeEntry = ClipboardEntry(
      id: UUID(),
      text: """
        func greet(name: String) -> String {
          return "Hello, \\(name)"
        }
        """,
      copiedAt: baseDate)
    let textEntry = ClipboardEntry(
      id: UUID(), text: "Weekly sync notes for Tuesday afternoon.", copiedAt: baseDate)
    let imageEntry = ClipboardEntry(
      id: UUID(), kind: .image,
      image: ClipboardImage(
        pngData: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) + Data(repeating: 1, count: 24),
        pixelWidth: 32, pixelHeight: 32),
      copiedAt: baseDate)

    #expect(ClipboardOrganizerEngine.detectFormatTag(for: jsonEntry) == .json)
    #expect(ClipboardOrganizerEngine.detectFormatTag(for: urlEntry) == .url)
    #expect(ClipboardOrganizerEngine.detectFormatTag(for: shellEntry) == .shellCommand)
    #expect(ClipboardOrganizerEngine.detectFormatTag(for: stackEntry) == .stackTrace)
    #expect(ClipboardOrganizerEngine.detectFormatTag(for: codeEntry) == .code)
    #expect(ClipboardOrganizerEngine.detectFormatTag(for: textEntry) == .plainText)
    #expect(ClipboardOrganizerEngine.detectFormatTag(for: imageEntry) == .image)
  }

  @Test func annotationSanitizationEnforcesValidationAndRejectsModelHallucinatedSecrets() async throws {
    let validEntry = ClipboardEntry(
      id: UUID(), text: "https://example.com/docs", copiedAt: baseDate,
      annotation: ClipboardAnnotation(isFavorite: true))
    let unsafeModelOutputEntry = ClipboardEntry(
      id: UUID(), text: "Temporary scratch note", copiedAt: baseDate)
    let omittedEntry = ClipboardEntry(
      id: UUID(), text: "Pinned reference snippet", copiedAt: baseDate, isPinned: true)

    let mock = RecordingInferenceMock { _, _ in
      """
      ```json
      {
        "items": [
          {
            "id": "\(validEntry.id.uuidString)",
            "group": "  Documentation  ",
            "tags": ["docs", "DOCS", " swift ", "ref", "api", "extra1", "extra2"],
            "note": "Line one\\nLine two",
            "recommendation": "keepForever",
            "reason": "Important API docs."
          },
          {
            "id": "\(unsafeModelOutputEntry.id.uuidString)",
            "group": "Secrets",
            "tags": ["leak"],
            "note": "password=anexamplephrase",
            "recommendation": "temporaryCleanup",
            "reason": "ghp_EXAMPLE1234567890abcdef1234567890"
          }
        ]
      }
      ```
      """
    }

    let engine = ClipboardOrganizerEngine(
      inference: mock,
      configuration: ClipboardOrganizerConfiguration(maxTagsPerEntry: 4)
    )
    let plan = try await engine.organize([validEntry, unsafeModelOutputEntry, omittedEntry])

    #expect(plan.items.count == 3)

    let validItem = try #require(plan.items.first { $0.id == validEntry.id })
    #expect(validItem.usedInference)
    #expect(validItem.formatTag == .url)
    #expect(validItem.recommendation == .keepForever)
    #expect(validItem.proposedAnnotation.isFavorite)
    #expect(validItem.proposedAnnotation.group == "Documentation")
    #expect(validItem.proposedAnnotation.tags == ["docs", "swift", "ref", "api"])
    #expect(validItem.proposedAnnotation.note == "Line one Line two")

    let unsafeItem = try #require(plan.items.first { $0.id == unsafeModelOutputEntry.id })
    #expect(unsafeItem.recommendation == .temporaryCleanup)
    #expect(unsafeItem.proposedAnnotation == ClipboardAnnotation())
    #expect(ClipboardSecretScanner.shared.firstMatch(in: unsafeItem.reason) == nil)

    let omittedItem = try #require(plan.items.first { $0.id == omittedEntry.id })
    #expect(!omittedItem.usedInference)
    #expect(omittedItem.recommendation == .keepForever)
  }

  @Test func batchingRespectsEntryAndByteBudgets() async throws {
    let entries = (0..<5).map { idx in
      ClipboardEntry(
        id: UUID(),
        text: "Entry \(idx): " + String(repeating: "a", count: 180),
        copiedAt: baseDate
      )
    }

    let mock = RecordingInferenceMock { _, userPrompt in
      struct Envelope: Decodable {
        struct Item: Decodable { let id: String }
        let items: [Item]
      }
      let decoded = try JSONDecoder().decode(Envelope.self, from: Data(userPrompt.utf8))
      let responses = decoded.items.map { item in
        """
        {"id":"\(item.id)","group":"Batch","tags":["sample"],"note":"Item note","recommendation":"temporaryCleanup","reason":"Ephemeral text."}
        """
      }.joined(separator: ",")
      return "{\"items\":[\(responses)]}"
    }

    let config = ClipboardOrganizerConfiguration(
      maxEntriesPerBatch: 2,
      maxPromptBytesPerBatch: 700,
      maxSnippetBytesPerEntry: 120
    )
    let engine = ClipboardOrganizerEngine(inference: mock, configuration: config)
    let plan = try await engine.organize(entries)

    let calls = await mock.calls
    #expect(calls.count >= 3)
    #expect(plan.batchCount == calls.count)
    #expect(plan.temporaryCleanupItems.count == 5)
    for call in calls {
      #expect(call.userPrompt.utf8.count <= config.maxPromptBytesPerBatch)
    }
  }

  @Test func l0AnnotationSecretIsolationAndReasonOutputScrubbingPreventLeakage() async throws {
    let syntheticNoteSecret = "sk-proj-SYNTHETIC00001111222233334444"
    let syntheticTagSecret = "ghp_SYNTHETIC9876543210fedcba9876543210"
    let syntheticEchoedReasonSecret = "ghp_ECHOED1234567890abcdef1234567890"
    let syntheticEchoedNoteSecret = "password=anexamplesyntheticpassphrase"

    let noteSecretEntry = ClipboardEntry(
      id: UUID(), text: "benign clipboard text", copiedAt: baseDate,
      annotation: ClipboardAnnotation(note: syntheticNoteSecret))
    let tagSecretEntry = ClipboardEntry(
      id: UUID(), text: "another benign snippet", copiedAt: baseDate,
      annotation: ClipboardAnnotation(tags: [syntheticTagSecret]))
    let cleanEntry = ClipboardEntry(
      id: UUID(), text: "swift test --filter ClipboardOrganizerTests", copiedAt: baseDate)

    let mock = RecordingInferenceMock { _, userPrompt in
      #expect(!userPrompt.contains(syntheticNoteSecret))
      #expect(!userPrompt.contains(syntheticTagSecret))
      #expect(!userPrompt.contains(noteSecretEntry.id.uuidString))
      #expect(!userPrompt.contains(tagSecretEntry.id.uuidString))
      #expect(userPrompt.contains(cleanEntry.id.uuidString))

      return """
        {"items":[{"id":"\(cleanEntry.id.uuidString)","group":"Tests","tags":["swift"],"note":"\(syntheticEchoedNoteSecret)","recommendation":"keepForever","reason":"Contains \(syntheticEchoedReasonSecret)"}]}
        """
    }

    let engine = ClipboardOrganizerEngine(inference: mock)
    let plan = try await engine.organize([noteSecretEntry, tagSecretEntry, cleanEntry])

    #expect(await mock.calls.count == 1)
    #expect(plan.sensitiveItems.map(\.id) == [noteSecretEntry.id, tagSecretEntry.id])
    #expect(plan.sensitiveItems.allSatisfy { !$0.usedInference })

    let cleanItem = try #require(plan.items.first { $0.id == cleanEntry.id })
    #expect(cleanItem.usedInference)
    #expect(!cleanItem.reason.contains(syntheticEchoedReasonSecret))
    #expect(ClipboardSecretScanner.shared.firstMatch(in: cleanItem.reason) == nil)
    #expect(!cleanItem.proposedAnnotation.note.contains(syntheticEchoedNoteSecret))
    #expect(cleanItem.proposedAnnotation == ClipboardAnnotation())
  }
}
