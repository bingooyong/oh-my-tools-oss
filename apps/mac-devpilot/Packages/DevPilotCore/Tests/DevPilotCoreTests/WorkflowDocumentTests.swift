import Foundation
import Testing

@testable import DevPilotCore

struct WorkflowDocumentTests {
  @Test func scriptChainRequiresExactApprovalAndPreservesData() async throws {
    var document = WorkflowDocument(
      name: "Script",
      nodes: [
        .init(id: "trigger", kind: .keyword, keyword: "example", argument: .required),
        .init(
          id: "python", kind: .runScript,
          script: .init(source: "import sys; sys.stdout.write(sys.argv[1])")),
        .init(
          id: "shell", kind: .runScript,
          script: .init(language: .zsh, input: .stdin, source: "/bin/cat")),
        .init(id: "result", kind: .result),
      ],
      edges: [
        .init(source: "trigger", destination: "python"),
        .init(source: "python", destination: "shell"),
        .init(source: "shell", destination: "result"),
      ])
    let original = try #require(document.compiledEntries().first)
    let manifest = try #require(original.manifest)
    #expect(original.hasScript && !original.sendsNotification)
    #expect(manifest.permissions == [.executeScript])
    let encoded = try JSONEncoder().encode(manifest)
    let decoded = try WorkflowManifest.decode(encoded)
    #expect(decoded.stableDigest == manifest.stableDigest)
    let unapproved = String(decoding: encoded, as: UTF8.self).replacingOccurrences(
      of: "executeScript", with: "localReadOnly")
    #expect(throws: WorkflowManifestError.unsupportedAction) {
      try WorkflowManifest.decode(Data(unapproved.utf8))
    }
    let exported = try WorkflowDocumentStore.exportNative(document)
    let imported = try WorkflowDocumentStore.importNative(exported)
    #expect(imported.nodes == document.nodes && !imported.isEnabled)
    let runtime = WorkflowRuntime()
    let input = "  两行 '$HOME' \"quoted\"\nsecond\n"
    await #expect(throws: WorkflowRuntimeError.unauthorized) {
      try await runtime.run(manifest, input: input)
    }
    try await approve(manifest, in: runtime)
    #expect(try await runtime.run(manifest, input: input).output == input)
    document.nodes[1].x += 10
    #expect(document.compiledEntries().first?.behaviorSignature == original.behaviorSignature)
    document.nodes[1].script?.source += "\n# change"
    let edited = try #require(document.compiledEntries().first?.manifest)
    await #expect(throws: WorkflowRuntimeError.unauthorized) {
      try await runtime.run(edited, input: input)
    }
    document.nodes[1].script?.source = "import sys; sys.stderr.write('fixture-detail'); sys.exit(7)"
    let failing = try #require(document.compiledEntries().first?.manifest)
    try await approve(failing, in: runtime)
    do {
      _ = try await runtime.run(failing, input: input)
      Issue.record("Expected failure")
    } catch WorkflowRuntimeError.scriptFailed(let detail) {
      #expect(detail.contains("fixture-detail") && detail.contains("7"))
    }
    #expect(await runtime.recentRuns().last?.error == .scriptFailed(""))
    document.nodes[0].hotKey = .init(keyCode: 122, modifiers: 0x900)
    #expect(document.compiledEntries().first?.manifest?.stableDigest != failing.stableDigest)
    document.nodes[0].hotKey = .init(keyCode: 122, modifiers: 0)
    #expect(document.compiledEntries().first?.isRunnable == false)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["DEVPILOT_ALFRED_FIXTURE_DIR"] != nil))
  func base64PackageRestoresEditableActions() async throws {
    let directory = try #require(ProcessInfo.processInfo.environment["DEVPILOT_ALFRED_FIXTURE_DIR"])
    let file = URL(fileURLWithPath: directory).appendingPathComponent(
      "macdevpilot-alfred-base64-8a63.alfredworkflow")
    let archive = try AlfredWorkflowArchive.read(Data(contentsOf: file))
    let document = try WorkflowDocument.importAlfred(archive)
    let entries = document.compiledEntries()
    #expect(entries.filter(\.hasScript).count == 2)
    #expect(entries.allSatisfy { $0.isRunnable })
    let input = "  中文 $HOME\nsecond line  \n"
    let encoded = Data(input.utf8).base64EncodedString()
    let runtime = WorkflowRuntime()
    for (keyword, value, expected) in [("encode", input, encoded), ("decode", encoded, input)] {
      let entry = try #require(entries.first { $0.trigger.keyword == keyword })
      #expect(entry.sendsNotification && entry.outputKind == .clipboard)
      let manifest = try #require(entry.manifest)
      try await approve(manifest, in: runtime)
      #expect(try await runtime.run(manifest, input: value).output == expected)
    }
    var old = try #require(
      JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
    old.removeValue(forKey: "scriptActionsReviewed")
    var nodes = try #require(old["nodes"] as? [[String: Any]])
    for index in nodes.indices where nodes[index]["kind"] as? String == "runScript" {
      nodes[index]["kind"] =
        nodes[index]["id"] as? String == "22486A2E-E6B1-40A7-BD5C-57631EC9C919"
        ? "base64Encode" : "base64Decode"
      nodes[index].removeValue(forKey: "script")
      nodes[index].removeValue(forKey: "importedScriptSource")
    }
    old["nodes"] = nodes
    let legacy = try JSONDecoder().decode(
      WorkflowDocument.self, from: JSONSerialization.data(withJSONObject: old))
    let restored = legacy.resolvingLegacyBase64Actions()
    #expect(restored.compiledEntries().map(\.behaviorSignature) == entries.map(\.behaviorSignature))
    #expect(restored.resolvingLegacyBase64Actions() == restored)
  }

  @MainActor
  @Test func legacyBase64RepairRespectsEditsAndSourceIdentity() throws {
    let suite = "WorkflowDocumentTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = WorkflowDocumentStore(defaults: defaults)
    let trigger = WorkflowDocument.Node(
      id: "19FFAE67-F890-4D4F-8EEE-313D984731E9", kind: .keyword, x: 138,
      keyword: "decode custom", title: "自定义标题", sourceType: "alfred.workflow.input.keyword")
    let step = WorkflowDocument.Node(
      id: "CE3B7F7A-D7C7-44A8-9579-7573120FAEF0", kind: .unsupported, y: 97,
      sourceType: "alfred.workflow.action.terminalcommand")
    let original = WorkflowDocument(
      name: "Base64", isEnabled: true, nodes: [trigger, step],
      edges: [.init(source: trigger.id, destination: step.id)],
      sourceDigest: "7e320bffdba58acd8bb2166fbb0330827b4ce15d4e78ab76f27a69ab65f72fa3")
    try store.save([original])
    let bytes = defaults.data(forKey: WorkflowDocumentStore.storageKey)
    let expected = try #require(store.load().first)
    var decoded = step
    decoded.kind = .base64Decode
    #expect(expected.nodes == [trigger, decoded])
    #expect(expected.id == original.id && expected.isEnabled)
    #expect(defaults.data(forKey: WorkflowDocumentStore.storageKey) == bytes)
    try store.save([expected])
    #expect(try store.load() == [expected])
    let imported = try WorkflowDocumentStore.importNative(
      WorkflowDocumentStore.exportNative(original))
    #expect(imported.nodes == expected.nodes)
    #expect(!imported.isEnabled && imported.id != original.id)

    var manual = expected.duplicated()
    manual.nodes[1].kind = .unsupported
    try store.save([manual])
    #expect(try store.load() == [manual])

    var changed = original
    changed.nodes[1].kind = .trim
    #expect(changed.resolvingLegacyBase64Actions() == changed)
    changed = original
    changed.sourceDigest = String(repeating: "0", count: 64)
    #expect(changed.resolvingLegacyBase64Actions() == changed)
    changed = original
    changed.nodes[1].sourceType = "alfred.workflow.action.script"
    #expect(changed.resolvingLegacyBase64Actions() == changed)
    changed = original
    changed.edges.removeAll()
    #expect(changed.resolvingLegacyBase64Actions() == changed)
  }

  @Test func importKeepsUnsupportedStepsButCompilesIndependentEntry() async throws {
    let archive = AlfredWorkflowArchive(
      digest: String(repeating: "a", count: 64), name: "Synthetic Base64",
      bundleID: "test.base64", version: "1",
      nodes: [
        object("encode", "input.keyword", keyword: "encode", argumentType: 0),
        object("terminal", "input.keyword", keyword: "encode term"),
        object("script", "action.script"),
        object("shell", "action.terminalcommand"),
        object("copy", "output.clipboard"),
        object("notice", "output.notification"),
      ],
      edges: [
        connection("encode", "script"), connection("script", "copy"),
        connection("script", "notice"), connection("terminal", "shell"),
      ], variables: [:])
    var document = try WorkflowDocument.importAlfred(archive)
    #expect(document.sourceDigest == archive.digest)
    #expect(document.sourceBundleID == archive.bundleID)
    #expect(!document.isEnabled)
    #expect(document.compiledEntries().allSatisfy { !$0.isRunnable })

    let scriptIndex = try #require(document.nodes.firstIndex { $0.id == "script" })
    document.nodes[scriptIndex].kind = .base64Encode
    let entries = document.compiledEntries()
    let encode = try #require(entries.first { $0.trigger.keyword == "encode" })
    let terminal = try #require(entries.first { $0.trigger.keyword == "encode term" })
    #expect(encode.outputKind == .clipboard)
    #expect(encode.diagnostic?.contains("通知") == true)
    #expect(!terminal.isRunnable)
    #expect(terminal.diagnostic?.contains("terminalcommand") == true)
    #expect(
      WorkflowDocument.longestKeywordMatch(
        "encode term ls", keywords: entries.map(\.trigger.keyword))?.keyword == "encode term")

    let input = "  line 1\nline 2  \n"
    let match = try #require(
      WorkflowDocument.longestKeywordMatch(
        "ENCODE " + input, keywords: entries.map(\.trigger.keyword)))
    #expect(match.kind == .exact)
    #expect(match.input == input)
    let manifest = try #require(encode.manifest)
    let runtime = WorkflowRuntime()
    await #expect(throws: WorkflowRuntimeError.unauthorized) {
      try await runtime.run(manifest, input: match.input)
    }
    try await approve(manifest, in: runtime)
    #expect(
      try await runtime.run(manifest, input: match.input).output
        == Data(input.utf8).base64EncodedString())
  }

  @Test func scriptFilterReplacementRetainsOriginalTriggerAndPasswordConfiguration() throws {
    let archive = AlfredWorkflowArchive(
      digest: "synthetic", name: "Synthetic Filter", bundleID: "test.filter", version: "1",
      nodes: [
        object("filter", "input.scriptfilter", keyword: "pw", argumentType: 2, withSpace: false),
        object("copy", "output.clipboard"), object("notice", "output.notification"),
      ],
      edges: [connection("filter", "copy"), connection("copy", "notice")],
      variables: [
        "defaultLength": "12", "letters": "false", "digits": "1", "punctuation": "no",
        "unrelated": "Synthetic metadata",
      ])
    var document = try WorkflowDocument.importAlfred(archive)
    let before = try #require(document.compiledEntries().first)
    #expect(before.trigger.id == "filter")
    #expect(before.trigger.argument == .none)
    #expect(!before.trigger.withSpace)
    #expect(!before.isRunnable)
    let step = try #require(document.nodes.firstIndex { $0.kind == .unsupported })
    let stepID = document.nodes[step].id
    #expect(document.edges.contains { $0.source == "filter" && $0.destination == stepID })
    #expect(document.edges.contains { $0.source == stepID && $0.destination == "copy" })
    #expect(document.edges.contains { $0.source == "copy" && $0.destination == "notice" })

    let options = WorkflowDocument.PasswordOptions(
      length: 12, letters: false, digits: true, punctuation: false)
    document.nodes[step].kind = .password
    let password = try #require(document.compiledEntries().first)
    #expect(password.id == before.id)
    #expect(password.nativeCandidate == .password(options))
    #expect(password.outputKind == .candidate)
    #expect(password.manifest == nil)
    #expect(password.diagnostic?.contains("通知") == true)
    try password.validateInput("")
    #expect(throws: WorkflowRuntimeError.invalidInput) { try password.validateInput("12") }

    document.nodes[step].password.digits = false
    #expect(document.compiledEntries().first?.isRunnable == false)
    document.nodes[step].kind = .uuid
    let uuid = try #require(document.compiledEntries().first)
    #expect(uuid.nativeCandidate == .uuid)
    #expect(uuid.behaviorSignature != password.behaviorSignature)
  }

  @Test(.enabled(if: ProcessInfo.processInfo.environment["DEVPILOT_ALFRED_FIXTURE_DIR"] != nil))
  func publishedPasswordGeneratorPreservesNotificationAfterClipboard() throws {
    let directory = try #require(ProcessInfo.processInfo.environment["DEVPILOT_ALFRED_FIXTURE_DIR"])
    let file = URL(fileURLWithPath: directory, isDirectory: true)
      .appendingPathComponent("macdevpilot-alfred-password-8a63.alfredworkflow")
    let archive = try AlfredWorkflowArchive.read(Data(contentsOf: file))
    #expect(archive.digest == "2a09f74ed21b1334c1a5ba987b38bf32c07383ad83b0b37a12880c4358a0a359")
    var document = try WorkflowDocument.importAlfred(archive)
    let clipboard = try #require(document.nodes.first { $0.kind == .clipboard })
    let notification = try #require(document.nodes.first { $0.kind == .notification })
    let edge = try #require(document.edges.first { $0.source == clipboard.id })
    #expect(edge.destination == notification.id)
    #expect(edge.closesAlfred == false)
    let step = try #require(document.nodes.firstIndex { $0.kind == .unsupported })
    document.nodes[step].kind = .password
    let entry = try #require(document.compiledEntries().first)
    #expect(entry.trigger.keyword == "pw")
    #expect(entry.nativeCandidate == .password(document.nodes[step].password))
    #expect(entry.diagnostic?.contains("通知") == true)
  }

  @Test func alfredDisplayMetadataSurvivesTransferAndKeepsBehaviorSignature() throws {
    let archive = AlfredWorkflowArchive(
      digest: "synthetic", name: "Metadata Workflow", bundleID: "test.metadata", version: "2.1",
      nodes: [
        object("key", "input.keyword", keyword: "test meta"), object("copy", "output.clipboard"),
      ],
      edges: [
        AlfredWorkflowConnection(
          source: "key", destination: "copy", modifiers: 0, conditional: false,
          modifierSubtext: "Copy the result", closesAlfred: false)
      ], variables: [:], createdBy: "Example author", website: "https://example.invalid")
    var document = try WorkflowDocument.importAlfred(archive)
    #expect(document.sourceVersion == "2.1")
    #expect(document.sourceCreator == "Example author")
    #expect(document.sourceWebsite == "https://example.invalid")
    #expect(document.nodes.allSatisfy { $0.sourceVersion == 1 })
    #expect(document.edges[0].modifierSubtext == "Copy the result")
    #expect(document.edges[0].closesAlfred == false)
    let data = try WorkflowDocumentStore.exportNative(document)
    let imported = try WorkflowDocumentStore.importNative(data)
    #expect(imported.sourceVersion == document.sourceVersion)
    #expect(imported.sourceCreator == document.sourceCreator)
    #expect(imported.sourceWebsite == document.sourceWebsite)
    #expect(imported.nodes == document.nodes)
    #expect(imported.edges == document.edges)

    let entry = try #require(document.compiledEntries().first)
    let manifest = try #require(entry.manifest)
    let edgeID = document.edges[0].id
    document.sourceVersion = "3"
    document.sourceCreator = nil
    document.sourceWebsite = nil
    document.nodes[0].sourceVersion = 2
    document.edges[0].modifierSubtext = "Updated label"
    document.edges[0].closesAlfred = true
    let edited = try #require(document.compiledEntries().first)
    #expect(document.edges[0].id == edgeID)
    #expect(edited.behaviorSignature == entry.behaviorSignature)
    #expect(edited.manifest?.stableDigest == manifest.stableDigest)
  }

  @Test func behaviorSignatureAndRuntimeGrantTrackBehaviorButIgnorePresentation() async throws {
    let trigger = WorkflowDocument.Node(
      id: "keyword", kind: .keyword, keyword: "record", argument: .required)
    let step = WorkflowDocument.Node(id: "step", kind: .base64Encode)
    var document = WorkflowDocument(
      name: "Initial", nodes: [trigger, step],
      edges: [.init(source: trigger.id, destination: step.id)])
    let original = try #require(document.compiledEntries().first)
    let originalManifest = try #require(original.manifest)
    let runtime = WorkflowRuntime()
    try await approve(originalManifest, in: runtime)
    #expect(throws: WorkflowRuntimeError.invalidInput) { try original.validateInput("") }
    try original.validateInput("  ")

    document.name = "Renamed"
    document.nodes[0].x = 100.25
    document.nodes[0].title = "Title"
    document.nodes[0].subtitle = "Subtitle"
    document.nodes.reverse()
    let changedLayout = try #require(document.compiledEntries().first)
    let changedLayoutManifest = try #require(changedLayout.manifest)
    #expect(changedLayout.id == original.id)
    #expect(changedLayout.behaviorSignature == original.behaviorSignature)
    #expect(changedLayoutManifest.stableDigest == originalManifest.stableDigest)
    #expect(try await runtime.run(changedLayoutManifest, input: "a").output == "YQ==")

    document.nodes[1].keyword = "record new"
    let changedKeyword = try #require(document.compiledEntries().first)
    let changedManifest = try #require(changedKeyword.manifest)
    #expect(changedKeyword.id == original.id)
    #expect(changedKeyword.behaviorSignature != original.behaviorSignature)
    #expect(changedManifest.nodes.map(\.id) == originalManifest.nodes.map(\.id))
    await #expect(throws: WorkflowRuntimeError.unauthorized) {
      try await runtime.run(changedManifest, input: "a")
    }
    let copy = try #require(document.duplicated().compiledEntries().first)
    #expect(copy.id != original.id)
    #expect(copy.behaviorSignature != changedKeyword.behaviorSignature)
  }

  @Test func compilerRejectsConditionalCyclesAndMergesWhileAllowingFanOut() throws {
    let trigger = WorkflowDocument.Node(id: "key", kind: .keyword, keyword: "fan out")
    let left = WorkflowDocument.Node(id: "left", kind: .base64Encode)
    let right = WorkflowDocument.Node(id: "right", kind: .trim)
    let common = WorkflowDocument.Node(id: "common", kind: .parseJSON)
    let leftEdge = WorkflowDocument.Edge(source: trigger.id, destination: left.id)
    let rightEdge = WorkflowDocument.Edge(source: trigger.id, destination: right.id)
    var document = WorkflowDocument(
      name: "Fan Out", nodes: [trigger, left, right, common],
      edges: [leftEdge, rightEdge])
    let valid = try #require(document.compiledEntries().first)
    #expect(valid.isRunnable)
    #expect(valid.manifest?.nodes.count == 3)
    #expect(valid.outputKind == .text)

    document.edges[1].conditional = true
    #expect(document.compiledEntries().first?.isRunnable == false)
    document.edges = [leftEdge, .init(source: left.id, destination: trigger.id)]
    #expect(document.compiledEntries().first?.diagnostic?.contains("循环") == true)
    document.edges = [
      leftEdge, rightEdge, .init(source: left.id, destination: common.id),
      .init(source: right.id, destination: common.id),
    ]
    #expect(document.compiledEntries().first?.diagnostic?.contains("合并") == true)
  }

  @Test func keywordMatchingRequiresAWholeAliasAndKeepsRawSuffix() throws {
    let keywords = ["encode", "encode term", "decode"]
    #expect(WorkflowDocument.longestKeywordMatch("ENCODE TERM", keywords: keywords)?.kind == .exact)
    #expect(WorkflowDocument.longestKeywordMatch("ENCODE TERM ", keywords: keywords)?.input == "")
    #expect(
      WorkflowDocument.longestKeywordMatch("encode terminals", keywords: keywords)?.keyword
        == "encode")
    #expect(WorkflowDocument.longestKeywordMatch(" encoded", keywords: keywords) == nil)
    #expect(WorkflowDocument.longestKeywordMatch("dec", keywords: keywords)?.kind == .prefix)
    #expect(WorkflowDocument.longestKeywordMatch("unknown", keywords: keywords) == nil)
    let rawSuffix = " \n  row\r\n"
    let multiline = try #require(
      WorkflowDocument.longestKeywordMatch("   encode term\t" + rawSuffix, keywords: keywords))
    #expect(multiline.keyword == "encode term")
    #expect(multiline.input == rawSuffix)
    #expect(multiline.separator == "\t")
    #expect(
      WorkflowDocument.longestKeywordMatch("encode term", keywords: keywords)?.separator == nil)
    #expect(
      WorkflowDocument.longestKeywordMatch("encode term ", keywords: keywords)?.separator == " ")
    #expect(
      WorkflowDocument.longestKeywordMatch("encode term\r\nvalue", keywords: keywords)?.separator
        == "\r\n")
  }

  @Test func legacyBundleIdentitySurvivesRepackingAndCopiesDetachFromUpdates() throws {
    let node = object("keyword", "input.keyword", keyword: "legacy")
    let first = AlfredWorkflowArchive(
      digest: "first", name: "Legacy", bundleID: "", version: "1",
      nodes: [node], edges: [], variables: [:], createdBy: "Author")
    let updated = AlfredWorkflowArchive(
      digest: "second", name: "Legacy", bundleID: " ", version: "2",
      nodes: [node], edges: [], variables: [:], createdBy: "Author")
    let another = AlfredWorkflowArchive(
      digest: "another", name: "Legacy", bundleID: "", version: "1",
      nodes: [node], edges: [], variables: [:], createdBy: "Different Author")
    let original = try WorkflowDocument.importAlfred(first)
    #expect(original.sourceBundleID?.hasPrefix("alfred.legacy.") == true)
    #expect(try WorkflowDocument.importAlfred(updated).sourceBundleID == original.sourceBundleID)
    #expect(try WorkflowDocument.importAlfred(another).sourceBundleID != original.sourceBundleID)

    let duplicate = original.duplicated()
    #expect(duplicate.id != original.id)
    #expect(duplicate.sourceBundleID == nil)
    #expect(duplicate.sourceDigest == original.sourceDigest)
  }

  @Test func publishingChecksBuiltInAndEnabledAliases() throws {
    var document = WorkflowDocument.makeBlank()
    #expect(throws: WorkflowDocument.ValidationError.invalidKeyword("")) {
      try document.validateForPublish(against: [])
    }
    document.nodes[0].keyword = "JSON"
    #expect(throws: WorkflowDocument.ValidationError.keywordConflict("JSON")) {
      try document.validateForPublish(against: [])
    }
    document.nodes[0].keyword = "new workflow"
    var copy = document.duplicated()
    try copy.validateForPublish(against: [document])
    document.isEnabled = true
    copy.nodes[0].keyword = "NEW Workflow"
    #expect(throws: WorkflowDocument.ValidationError.keywordConflict("NEW Workflow")) {
      try copy.validateForPublish(against: [document])
    }
    copy.nodes[0].keyword = "new workflow extended"
    try copy.validateForPublish(against: [document])
    copy.nodes.append(.init(kind: .keyword, keyword: "NEW WORKFLOW EXTENDED"))
    #expect(throws: WorkflowDocument.ValidationError.keywordConflict("NEW WORKFLOW EXTENDED")) {
      try copy.validateForPublish(against: [document])
    }
  }

  @Test func builtInCopiesKeepEveryPresetActionAndRequireReview() throws {
    for preset in BuiltInWorkflowCatalog.deterministicPresets() {
      let clone = WorkflowDocument.cloneBuiltIn(preset)
      #expect(!clone.isEnabled)
      try clone.validateForPublish(against: [])
      let entry = try #require(clone.compiledEntries().first)
      let manifest = try #require(entry.manifest)
      #expect(manifest.id != preset.manifest.id)
      #expect(manifest.permissions == [.localReadOnly])
      #expect(manifest.executionOrder.map(\.action) == preset.manifest.executionOrder.map(\.action))
    }
  }

  @MainActor
  @Test func storeRoundTripsLayoutAndPreservesDataOnRejectedWrites() throws {
    let suiteName = "WorkflowDocumentTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = WorkflowDocumentStore(defaults: defaults)
    #expect(try store.load().isEmpty)

    var document = WorkflowDocument.makeBlank()
    document.isEnabled = true
    document.nodes[0].keyword = "draft route"
    document.nodes[0].x = -42.125
    document.nodes[0].y = 845.228
    try store.save([document])
    #expect(try WorkflowDocumentStore(defaults: defaults).load() == [document])

    var conflicting = document.duplicated()
    conflicting.isEnabled = true
    #expect(throws: WorkflowDocument.ValidationError.keywordConflict("draft route")) {
      try store.save([document, conflicting])
    }
    #expect(try store.load() == [document])

    let broken = Data("{\"version\":1,\"documents\":false}".utf8)
    defaults.set(broken, forKey: WorkflowDocumentStore.storageKey)
    #expect(throws: WorkflowDocumentStore.StoreError.invalidCatalog) { _ = try store.load() }
    #expect(throws: WorkflowDocumentStore.StoreError.invalidCatalog) { try store.save([]) }
    #expect(defaults.data(forKey: WorkflowDocumentStore.storageKey) == broken)
  }

  @Test func nativeTransferIsVersionedBoundedAndAssignsIndependentDraftIdentity() throws {
    var document = WorkflowDocument.makeBlank()
    document.isEnabled = true
    document.nodes[0].keyword = "local duplicate"
    document.nodes[0].x = 0.125
    let data = try WorkflowDocumentStore.exportNative(document)
    let imported = try WorkflowDocumentStore.importNative(data)
    #expect(imported.id != document.id)
    #expect(!imported.isEnabled)
    #expect(imported.nodes == document.nodes)
    #expect(imported.edges == document.edges)

    let tooLarge = Data(repeating: 0, count: WorkflowDocumentStore.maxNativeBytes + 1)
    #expect(throws: WorkflowDocumentStore.StoreError.tooLarge) {
      _ = try WorkflowDocumentStore.importNative(tooLarge)
    }
    #expect(throws: WorkflowDocumentStore.StoreError.unsupportedVersion(2)) {
      _ = try WorkflowDocumentStore.importNative(Data("{\"version\":2}".utf8))
    }
    document.nodes[0].x = .infinity
    #expect(throws: WorkflowDocument.ValidationError.invalidDocument) {
      _ = try WorkflowDocumentStore.exportNative(document)
    }
  }

  @MainActor
  @Test func catalogRejectsDuplicateSourceBundleIDsAndKeepsDetachedCopies() throws {
    let suiteName = "WorkflowDocumentTests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }
    let store = WorkflowDocumentStore(defaults: defaults)
    let original = WorkflowDocument(name: "Original", sourceBundleID: "test.original")
    var duplicate = original.duplicated()
    let copy = original.duplicated()
    try store.save([original, duplicate, copy])
    let saved = try #require(defaults.data(forKey: WorkflowDocumentStore.storageKey))
    duplicate.sourceBundleID = " test.original "
    #expect(throws: WorkflowDocumentStore.StoreError.duplicateSourceBundleID) {
      try store.save([original, duplicate])
    }
    #expect(defaults.data(forKey: WorkflowDocumentStore.storageKey) == saved)
    #expect(try store.load().count == 3)

    let duplicateCatalog = try JSONSerialization.data(withJSONObject: [
      "version": 1,
      "documents": try JSONSerialization.jsonObject(
        with: JSONEncoder().encode([original, duplicate])),
    ])
    defaults.set(duplicateCatalog, forKey: WorkflowDocumentStore.storageKey)
    #expect(throws: WorkflowDocumentStore.StoreError.duplicateSourceBundleID) {
      _ = try store.load()
    }
  }

  @Test func nativeVersionOneDecodesWithoutDisplayMetadata() throws {
    let data = Data(
      """
      {
        "format": "devpilot.workflow.document", "version": 1,
        "document": {
          "id": "0C89D7C2-7484-44D1-8C66-CB4558ACEE21", "name": "Legacy", "isEnabled": false,
          "nodes": [{
            "id": "key", "kind": "keyword", "x": 0, "y": 0, "keyword": "run legacy",
            "title": "", "subtitle": "", "argument": "optional", "withSpace": true,
            "password": { "length": 20, "letters": true, "digits": true, "punctuation": true }
          }, {
            "id": "copy", "kind": "clipboard", "x": 160, "y": 0, "keyword": "",
            "title": "", "subtitle": "", "argument": "optional", "withSpace": true,
            "password": { "length": 20, "letters": true, "digits": true, "punctuation": true }
          }],
          "edges": [{ "source": "key", "destination": "copy", "modifiers": 0, "conditional": false }]
        }
      }
      """.utf8)
    let document = try WorkflowDocumentStore.importNative(data)
    #expect(document.sourceVersion == nil)
    #expect(document.sourceCreator == nil)
    #expect(document.sourceWebsite == nil)
    #expect(document.nodes.allSatisfy { $0.sourceVersion == nil })
    #expect(document.edges[0].modifierSubtext == nil)
    #expect(document.edges[0].closesAlfred == nil)
    #expect(document.compiledEntries().first?.isRunnable == true)
  }

  private func object(
    _ id: String, _ type: String, keyword: String? = nil, argumentType: Int = 1,
    withSpace: Bool = true
  ) -> AlfredWorkflowObject {
    AlfredWorkflowObject(
      id: id, type: "alfred.workflow." + type, version: 1, x: 25.5, y: 30,
      keyword: keyword, title: "", subtitle: "", argumentType: argumentType, withSpace: withSpace)
  }

  private func connection(_ source: String, _ destination: String) -> AlfredWorkflowConnection {
    AlfredWorkflowConnection(
      source: source, destination: destination, modifiers: 0, conditional: false)
  }

  private func approve(_ manifest: WorkflowManifest, in runtime: WorkflowRuntime) async throws {
    try await runtime.approve(
      manifest, reviewedDigest: manifest.stableDigest,
      approvedNodeIDs: Set(manifest.nodes.map(\.id)), permissions: manifest.permissions)
  }
}
