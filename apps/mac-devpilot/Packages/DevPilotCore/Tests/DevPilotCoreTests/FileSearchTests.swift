import Darwin
import Foundation
import Testing

@testable import DevPilotCore

@Suite("File search core", .serialized)
struct FileSearchTests {
  private func fixture() throws -> URL {
    // Foundation can shorten /private/var to /var, which is a symlink on macOS.
    let temporaryPath = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
    defer { free(temporaryPath) }
    let directory = URL(fileURLWithPath: String(cString: temporaryPath), isDirectory: true)
    let root = directory.appendingPathComponent(
      "devpilot-file-search-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    return root
  }

  private func write(_ text: String, to url: URL) throws {
    try Data(text.utf8).write(to: url)
    try #require(chmod(url.path, 0o600) == 0)
  }

  @Test func fileCommandRespectsBoundariesAndComposition() {
    let flags = PanelFeatureFlags(fileSearchEnabled: true)
    for prefix in ["find ", "/find ", "find　", "/find\t"] {
      let text = " 企划 👩🏽‍💻.MD "
      let input = prefix + text
      let route = PanelRouter.route(input: input, featureFlags: flags)
      #expect(route.mode == .fileSearch && route.text == text && route.matchedPrefix == prefix)
      #expect(
        PanelRouter.route(input: input, featureFlags: flags, hasMarkedText: true)
          .deferredForMarkedText)
      #expect(
        PanelRouter.route(input: input, featureFlags: flags, clipboardSearchLocked: true).mode
          == .clipboard)
      #expect(PanelRouter.route(input: input).mode == .clipboard)
    }
    for text in ["/finder", "finder ", "please find x", "find", "/find", " find x"] {
      #expect(PanelRouter.route(input: text, featureFlags: flags).mode == .clipboard)
    }
  }

  @MainActor @Test func fileTypesPersistIndependentlyAndPreserveUnknownData() throws {
    let name = "FileSearchTypes-" + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = FileSearchPreferencesStore(preferences: defaults)
    try store.save([])
    let roots = defaults.data(forKey: FileSearchPreferencesStore.storageKey)
    #expect(store.types.fileExtensions.isEmpty)
    let types = try FileSearchTypePreferences(
      groups: [.image, .extensionless], customText: ".MD, md，文稿")
    #expect(types.custom == ["md", "文稿"])
    #expect(types.fileExtensions.isSuperset(of: ["png", "md", ""]))
    try store.saveTypes(types)
    #expect(FileSearchPreferencesStore(preferences: defaults).types == types)
    for invalid in [
      ".", "../x", "*.zip", "a.b", String(repeating: "a", count: 33),
      (0...32).map(String.init).joined(separator: ","),
    ] {
      #expect(throws: FileSearchQueryError.invalidText) {
        _ = try FileSearchTypePreferences(groups: [], customText: invalid)
      }
    }
    let bad = Data("future".utf8)
    defaults.set(bad, forKey: FileSearchPreferencesStore.typesKey)
    store.reload()
    #expect(store.typesRequireRecovery && !store.requiresRecovery)
    #expect(throws: SmartBreakSettingsError.recoveryRequired) { try store.saveTypes(types) }
    #expect(defaults.data(forKey: FileSearchPreferencesStore.typesKey) == bad)
    store.resetTypes()
    #expect(!store.typesRequireRecovery && store.types.fileExtensions.isEmpty)
    #expect(defaults.data(forKey: FileSearchPreferencesStore.storageKey) == roots)
  }

  @Test func typeFilterSurvivesTransportAndKeepsNavigation() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let folder = url.appendingPathComponent("Docs", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    for name in ["README", "plan.MD", "plan.png", "Docs/test.md"] {
      try write("fixture", to: url.appendingPathComponent(name))
    }
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()
    let request = try FileSearchQuery.parse("/", fileExtensions: [".md", ""]).makeDTO(
      rootID: root.id, generation: 42, rootSnapshot: root.snapshot)
    let bytes = try JSONEncoder().encode(request)
    let decoded = try JSONDecoder().decode(FileSearchQueryDTO.self, from: bytes)
    #expect(request == decoded)
    let names = try await index.search(decoded).map(\.displayName)
    #expect(Set(names) == ["Docs", "README", "plan.MD"])
    var old = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    old.removeValue(forKey: "mode")
    old.removeValue(forKey: "fileExtensions")
    let legacy = try JSONDecoder().decode(
      FileSearchQueryDTO.self, from: JSONSerialization.data(withJSONObject: old))
    #expect(legacy.mode == .name && legacy.fileExtensions.isEmpty)
    let plain = try await index.search(
      FileSearchQuery(text: "", fileExtensions: [""]), generation: 43)
    #expect(plain.map(\.dto.displayName) == ["README"])
    let filtered = try await index.search(
      FileSearchQuery(text: "plan", limit: 1, fileExtensions: ["png"]), generation: 44)
    #expect(filtered.map(\.dto.displayName) == ["plan.png"])
    await index.close()
  }

  @Test func parserKeepsVirtualNavigationAndModeCommandsLocal() throws {
    #expect(try FileSearchQuery.parse("/").mode == .navigate)
    #expect(try FileSearchQuery.parse("~").mode == .navigate)
    #expect(try FileSearchQuery.parse("~/Documents").relativePath == "Documents")
    #expect(try FileSearchQuery.parse("/Documents").relativePath == "Documents")
    #expect(try FileSearchQuery.parse("find invoice").mode == .reveal)
    #expect(try FileSearchQuery.parse("open invoice").mode == .open)
    #expect(try FileSearchQuery.parse("*invoice").wildcardPrefix)
    #expect(throws: FileSearchQueryError.pathEscapesRoot) {
      _ = try FileSearchQuery(text: "invoice", relativePath: "../outside")
    }
  }

  @Test func refusesSymlinkRootsAndAncestors() throws {
    let rootURL = try fixture()
    defer { try? FileManager.default.removeItem(at: rootURL) }
    let link = rootURL.appendingPathComponent("alias", isDirectory: true)
    try #require(Darwin.symlink(".", link.path) == 0)
    for url in [link, link.appendingPathComponent("nested", isDirectory: true)] {
      #expect(throws: FileIdentityError.unsafeLink) {
        _ = try FileSearchRoot.authorize(directory: url)
      }
    }
  }

  @Test func indexExcludesSensitiveLinksAndHardLinksAndSortsResults() async throws {
    let rootURL = try fixture()
    defer { try? FileManager.default.removeItem(at: rootURL) }
    let docs = rootURL.appendingPathComponent("Docs", isDirectory: true)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    try write("a", to: docs.appendingPathComponent("invoice.txt"))
    try write("b", to: docs.appendingPathComponent("Invoice.md"))
    try write("secret", to: rootURL.appendingPathComponent("credentials.pem"))
    let ssh = rootURL.appendingPathComponent(".ssh", isDirectory: true)
    try FileManager.default.createDirectory(at: ssh, withIntermediateDirectories: false)
    try write("secret", to: ssh.appendingPathComponent("id_rsa"))

    let hardLinked = rootURL.appendingPathComponent("hard.txt")
    try write("hard", to: hardLinked)
    let secondHardLink = rootURL.appendingPathComponent("hard-copy.txt")
    try #require(link(hardLinked.path, secondHardLink.path) == 0)
    let symlinkURL = rootURL.appendingPathComponent("linked.txt")
    try #require(Darwin.symlink("Docs/invoice.txt", symlinkURL.path) == 0)

    let root = try FileSearchRoot.authorize(directory: rootURL)
    let index = FileSearchIndex(root: root)
    let snapshot = try await index.rebuild(generation: 1)
    #expect(snapshot.status == .incomplete)

    let query = try FileSearchQuery(text: "invoice", relativePath: "Docs", limit: 10)
    let results = try await index.search(query, generation: 1)
    #expect(results.map(\.dto.displayName) == ["Invoice.md", "invoice.txt"])
    #expect(results.allSatisfy { $0.dto.origin == .fileSearch && $0.dto.localOnly })

    let all = try await index.search(
      try FileSearchQuery(text: "", limit: 100), generation: 2)
    #expect(!all.contains { $0.dto.displayName == "credentials.pem" })
    #expect(!all.contains { $0.dto.displayName == "id_rsa" })
    #expect(!all.contains { $0.dto.displayName == "hard.txt" })
    #expect(!all.contains { $0.dto.displayName == "hard-copy.txt" })
    #expect(!all.contains { $0.dto.displayName == "linked.txt" })
  }

  @Test func mandatoryAndCustomExclusionsRespectPathComponents() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let directories = ["Docs/Private", "Docs/Private-more", "Docs/.AWS", "Docs/.ssh-public"]
    for path in directories {
      let child = url.appendingPathComponent(path, isDirectory: true)
      try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
      try write("fixture", to: child.appendingPathComponent("note.txt"))
    }
    for name in [".ENV.local", "demo.KEY", "id_RSA.pub", "file.P12", ".NPMRC", ".netrc"] {
      try write("fixture", to: url.appendingPathComponent(name))
    }
    #expect(throws: FileIdentityError.invalidRoot) {
      _ = try FileSearchRoot.authorize(directory: url.appendingPathComponent("Docs/.AWS"))
    }
    let root = try FileSearchRoot.authorize(directory: url, excludedRelativePaths: ["Docs/Private"])
    let index = FileSearchIndex(root: root)
    let snapshot = try await index.rebuild()
    #expect(snapshot.status == .incomplete)
    let files = try await index.search(FileSearchQuery(text: "", kind: .regularFile))
    #expect(
      files.map(\.dto.relativePath) == ["Docs/.ssh-public/note.txt", "Docs/Private-more/note.txt"])
  }

  @Test func searchDropsStaleGenerationAndRootPathEscapes() async throws {
    let rootURL = try fixture()
    defer { try? FileManager.default.removeItem(at: rootURL) }
    try write("text", to: rootURL.appendingPathComponent("note.txt"))
    let root = try FileSearchRoot.authorize(directory: rootURL)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild(generation: 1)
    let query = try FileSearchQuery(text: "note")
    _ = try await index.search(query, generation: 2)
    await #expect(throws: FileSearchError.staleGeneration) {
      _ = try await index.search(query, generation: 1)
    }
    #expect(throws: FileIdentityError.pathEscapesRoot) {
      _ = try FileSearchPath.normalizeRelativePath("../outside")
    }
  }

  @Test func concurrentSiblingWritesDoNotRevokeTheAuthorizedRoot() async throws {
    let parent = try fixture()
    defer { try? FileManager.default.removeItem(at: parent) }
    let directory = parent.appendingPathComponent("Search", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    let root = try FileSearchRoot.authorize(directory: directory)
    let sibling = parent.appendingPathComponent("sibling.txt")
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask {
        for _ in 0..<500 {
          try Task.checkCancellation()
          try Data("fixture".utf8).write(to: sibling)
          try FileManager.default.removeItem(at: sibling)
        }
      }
      for _ in 0..<500 {
        let held = try root.open()
        try held.checkBinding()
      }
      try await group.waitForAll()
    }
    try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
    defer { _ = chmod(directory.path, 0o700) }
    #expect(throws: FileIdentityError.rootIdentityChanged) { _ = try root.open() }
  }

  @Test func siblingChangesKeepLeafValidButReplacingItsParentRevokesIt() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let docs = url.appendingPathComponent("Docs", isDirectory: true)
    let note = docs.appendingPathComponent("note.txt")
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    try write("fixture", to: note)
    try FileManager.default.setAttributes(
      [.modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: docs.path)
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()
    let results = try await index.search(FileSearchQuery(text: ""))
    let file = try #require(results.first { $0.dto.kind == .regularFile }?.dto)
    let folder = try #require(results.first { $0.dto.kind == .directory }?.dto)
    let executor = FileActionExecutor(copyPath: { $0 == note.path })

    let directoryBeforeChange = try root.open().openChild("Docs", directoryOnly: true)
    try write("sibling", to: docs.appendingPathComponent("second.txt"))
    // Recheck the target after the main actor hop, even if it passed the index check earlier.
    await #expect(throws: FileActionError.targetChanged) {
      _ = try await executor.perform(
        .reveal, url: docs, target: directoryBeforeChange, ticket: FileActionTicket())
    }
    #expect(
      try await index.execute(.copyPath, result: file, using: executor) == .copiedPath(note.path))
    await #expect(throws: FileActionError.targetChanged) {
      _ = try await index.execute(.reveal, result: folder, using: executor)
    }

    // Preserve the leaf inode while replacing only its parent directory.
    let previous = url.appendingPathComponent("Previous", isDirectory: true)
    try FileManager.default.moveItem(at: docs, to: previous)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    try FileManager.default.moveItem(at: previous.appendingPathComponent("note.txt"), to: note)
    await #expect(throws: FileActionError.targetChanged) {
      _ = try await index.execute(.copyPath, result: file, using: executor)
    }
  }

  @Test func cancelAndRebuildRevokeOnlySupersededActions() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let note = url.appendingPathComponent("note.txt")
    try write("fixture", to: note)
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild(generation: 1)
    let query = try FileSearchQuery(text: "note")
    let hits = try await index.search(query, generation: 7)
    let file = try #require(hits.first?.dto)
    let executor = FileActionExecutor(copyPath: { $0 == note.path })
    await index.cancel(generation: 6)
    #expect(
      try await index.execute(.copyPath, result: file, using: executor) == .copiedPath(note.path))
    await index.cancel(generation: 7)
    await #expect(throws: FileActionError.invalidResult) {
      _ = try await index.execute(.copyPath, result: file, using: executor)
    }
    await #expect(throws: FileSearchError.staleGeneration) {
      _ = try await index.search(query, generation: 7)
    }
    let newer = try await index.search(query, generation: 8)
    let selected = try #require(newer.first?.dto)
    _ = try await index.rebuild(generation: 2)
    await #expect(throws: FileActionError.invalidResult) {
      _ = try await index.execute(.copyPath, result: selected, using: executor)
    }
    #expect(try await index.search(query, generation: 9).count == 1)
  }

  @Test func actionsRevalidateIdentityAndRejectExecutableOrUnknownFiles() async throws {
    let rootURL = try fixture()
    defer { try? FileManager.default.removeItem(at: rootURL) }
    let note = rootURL.appendingPathComponent("note.txt")
    try write("text", to: note)
    let executable = rootURL.appendingPathComponent("executable.txt")
    try write("executable", to: executable)
    try #require(chmod(executable.path, 0o700) == 0)
    let binary = rootURL.appendingPathComponent("program.bin")
    try write("binary", to: binary)
    let root = try FileSearchRoot.authorize(directory: rootURL)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild(generation: 1)
    let results = try await index.search(try FileSearchQuery(text: "", limit: 100), generation: 1)
    let noteResult = try #require(results.first { $0.dto.displayName == "note.txt" })
    let binaryResult = try #require(results.first { $0.dto.displayName == "program.bin" })
    let executor = FileActionExecutor(
      openURL: { $0 == note }, revealURL: { $0 == note }, copyPath: { $0 == note.path })
    let outcome = try await index.execute(.copyPath, result: noteResult.dto, using: executor)
    #expect(outcome == .copiedPath(note.path))
    #expect(
      try await index.execute(.open, result: noteResult.dto, using: executor) == .opened(note))
    #expect(
      try await index.execute(.reveal, result: noteResult.dto, using: executor) == .revealed(note))
    await #expect(throws: FileActionError.unsupportedType) {
      _ = try await index.execute(.open, result: binaryResult.dto, using: executor)
    }
    let runnable = try #require(results.first { $0.dto.displayName == "executable.txt" })
    await #expect(throws: FileActionError.executable) {
      _ = try await index.execute(.open, result: runnable.dto, using: executor)
    }
    let forged = try FileSearchResultDTO(
      id: noteResult.dto.id, rootID: root.id, generation: 1, relativePath: "program.bin",
      displayName: "program.bin", kind: .regularFile, snapshot: binaryResult.dto.snapshot)
    await #expect(throws: FileActionError.invalidResult) {
      _ = try await index.execute(.open, result: forged, using: executor)
    }
    try write("different length", to: note)
    await #expect(throws: FileActionError.targetChanged) {
      _ = try await index.execute(.copyPath, result: noteResult.dto, using: executor)
    }
    await index.cancel(generation: 2)
    await #expect(throws: FileActionError.invalidResult) {
      _ = try await index.execute(.reveal, result: binaryResult.dto, using: executor)
    }
  }

  @Test func ranksNamesBeforePathsAndBoundsTheResultSet() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let parent = url.appendingPathComponent("invoices", isDirectory: true)
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
    for name in [
      "invoice", "invoice.txt", "my-invoice.txt", "invoices/quote.pdf", "invoices/omit.tmp",
    ] {
      try write("fixture", to: url.appendingPathComponent(name))
    }
    let root = try FileSearchRoot.authorize(directory: url, excludedRelativePaths: ["*.tmp"])
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()
    let matches = try await index.search(FileSearchQuery(text: "INVOICE", kind: .regularFile))
    #expect(
      matches.map(\.dto.displayName) == ["invoice", "invoice.txt", "my-invoice.txt", "quote.pdf"])
    let capped = try await index.search(
      FileSearchQuery(text: "invoice", limit: 2, kind: .regularFile))
    #expect(capped.map(\.dto.id) == matches.prefix(2).map(\.dto.id))
    let wildcard = try await index.search(FileSearchQuery(text: "*invoice", kind: .regularFile))
    #expect(wildcard.map(\.dto.id) == matches.prefix(3).map(\.dto.id))
    let filtered = try await index.search(
      FileSearchQuery(text: "invoice", sort: .nameDescending, fileExtensions: ["TXT"]))
    #expect(filtered.map(\.dto.displayName) == ["my-invoice.txt", "invoice.txt"])
  }

  @Test func virtualNavigationAndScopedSearchRespectDirectoryBoundaries() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    for path in ["Docs/项目/Archive", "Docs-other"] {
      let child = url.appendingPathComponent(path, isDirectory: true)
      try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
      try write("fixture", to: child.appendingPathComponent("Résumé.TXT"))
    }
    try write("fixture", to: url.appendingPathComponent("a.txt"))
    try write("fixture", to: url.appendingPathComponent("Docs/notes.txt"))
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()
    let top = try await index.search(FileSearchQuery.parse("/"))
    #expect(top.map(\.dto.relativePath) == ["Docs", "Docs-other", "a.txt"])
    let children = try await index.search(FileSearchQuery.parse("~/Docs"))
    #expect(children.map(\.dto.relativePath) == ["Docs/项目", "Docs/notes.txt"])
    #expect(children.map(\.dto.kind) == [.directory, .regularFile])
    let query = try FileSearchQuery(text: "re\u{301}sume\u{301}", relativePath: "Docs")
    let local = try await index.search(query)
    #expect(local.map(\.dto.relativePath) == ["Docs/项目/Archive/Résumé.TXT"])
    let request = try query.makeDTO(rootID: root.id, generation: 4, rootSnapshot: root.snapshot)
    let projected = try await index.search(request)
    #expect(projected.map(\.id) == local.map(\.dto.id))
    #expect(
      projected.allSatisfy { $0.localOnly && $0.sensitiveClass == .strict && $0.generation == 4 })
  }

  @Test func replacedRootInvalidatesCachedResultsAndActionTickets() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let directory = url.appendingPathComponent("authorized", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    try write("fixture", to: directory.appendingPathComponent("item.txt"))
    let root = try FileSearchRoot.authorize(directory: directory)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()
    let query = try FileSearchQuery(text: "item")
    let first = try await index.search(query)
    let result = try #require(first.first?.dto)
    try FileManager.default.moveItem(at: directory, to: url.appendingPathComponent("old"))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    await #expect(throws: FileSearchError.rootIdentityChanged) {
      _ = try await index.search(query)
    }
    #expect(await index.status == .permissionDenied)
    let executor = FileActionExecutor(
      openURL: { _ in false }, revealURL: { _ in false }, copyPath: { _ in false })
    await #expect(throws: FileActionError.invalidResult) {
      _ = try await index.execute(.open, result: result, using: executor)
    }
    await #expect(throws: FileSearchError.rootUnavailable) {
      _ = try await index.search(query)
    }
  }

  @Test func partialResultsRemainQueryableAndClosingRevokesActions() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    for number in 0..<4 {
      try write("fixture", to: url.appendingPathComponent("file-\(number).txt"))
    }
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root, maximumEntries: 2)
    let snapshot = try await index.rebuild()
    #expect(snapshot.status == .incomplete && snapshot.truncated && snapshot.entryCount == 2)
    let query = try FileSearchQuery(text: "file")
    let first = try await index.search(query)
    #expect(first.count == 2)
    let result = try #require(first.first?.dto)
    let executor = FileActionExecutor(
      openURL: { _ in false }, revealURL: { _ in false }, copyPath: { _ in false })
    await #expect(throws: FileActionError.copyFailed) {
      _ = try await index.execute(.copyPath, result: result, using: executor)
    }
    let second = try await index.search(query)
    await #expect(throws: FileActionError.invalidResult) {
      _ = try await index.execute(.copyPath, result: result, using: executor)
    }
    let current = try #require(second.first?.dto)
    await index.close()
    #expect(await index.status == .idle)
    await #expect(throws: FileActionError.invalidResult) {
      _ = try await index.execute(.open, result: current, using: executor)
    }
    let tiny = FileSearchIndex(root: root, maximumBytes: 1)
    let empty = try await tiny.rebuild()
    #expect(empty.truncated && empty.estimatedBytes == 0 && empty.entryCount == 0)
  }

  @Test func refreshAddsUpdatesAndDeletesLeavesAndRevokesOldActions() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let docs = url.appendingPathComponent("Docs", isDirectory: true)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    let first = docs.appendingPathComponent("first.txt")
    try write("one", to: first)
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()
    let old = try await index.search(FileSearchQuery(text: "first"))
    let oldResult = try #require(old.first?.dto)

    try write("updated content", to: first)
    let added = docs.appendingPathComponent("second.txt")
    try write("two", to: added)
    let update = try await index.refresh(changedPaths: ["Docs/first.txt", "Docs/second.txt"])
    #expect(update.generation == 2 && update.entryCount == 3)
    await #expect(throws: FileActionError.invalidResult) {
      _ = try await index.execute(
        .copyPath, result: oldResult, using: FileActionExecutor(copyPath: { _ in true }))
    }
    #expect(try await index.search(FileSearchQuery(text: "second")).count == 1)

    let renamed = docs.appendingPathComponent("renamed.txt")
    try FileManager.default.moveItem(at: added, to: renamed)
    let rename = try await index.refresh(
      changedPaths: ["Docs/second.txt", "Docs/renamed.txt"])
    #expect(rename.entryCount == 3)
    #expect(try await index.search(FileSearchQuery(text: "second")).isEmpty)
    #expect(try await index.search(FileSearchQuery(text: "renamed")).count == 1)
    // Replayed filesystem events stay idempotent.
    let replay = try await index.refresh(changedPaths: ["Docs/renamed.txt"])
    #expect(replay.entryCount == 3)
    #expect(try await index.search(FileSearchQuery(text: "renamed")).count == 1)

    try FileManager.default.removeItem(at: first)
    let deletion = try await index.refresh(changedPaths: ["Docs/first.txt"])
    #expect(deletion.entryCount == 2)
    #expect(try await index.search(FileSearchQuery(text: "first")).isEmpty)
  }

  @Test func refreshFallsBackForDirectoryChangesAndRebasesParentIndexes() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let docs = url.appendingPathComponent("Docs", isDirectory: true)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    try write("one", to: docs.appendingPathComponent("remove.txt"))
    try write("two", to: docs.appendingPathComponent("keep.txt"))
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()

    try FileManager.default.removeItem(at: docs.appendingPathComponent("remove.txt"))
    let nested = url.appendingPathComponent("Created/child", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try write("three", to: nested.appendingPathComponent("new.txt"))
    let snapshot = try await index.refresh(changedPaths: ["Docs/remove.txt", "Created"])
    #expect(snapshot.entryCount == 5)
    let children = try await index.search(FileSearchQuery.parse("~/Docs"))
    #expect(children.map(\.dto.displayName) == ["keep.txt"])
    #expect(try await index.search(FileSearchQuery(text: "new.txt")).count == 1)
  }

  @Test func refreshUpdatesDeepLeavesWithoutRebuildingUnchangedEntries() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let nested = url.appendingPathComponent("Docs/Archive", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try write("keep", to: url.appendingPathComponent("keep.txt"))
    let index = FileSearchIndex(root: try FileSearchRoot.authorize(directory: url))
    _ = try await index.rebuild()
    let query = try FileSearchQuery(text: "keep")
    let previous = try await index.search(query)

    try write("new", to: nested.appendingPathComponent("new.txt"))
    _ = try await index.refresh(changedPaths: ["Docs/Archive/new.txt"])
    let current = try await index.search(query)
    #expect(current.map(\.dto.id) == previous.map(\.dto.id))
    let children = try await index.search(FileSearchQuery.parse("~/Docs/Archive"))
    #expect(children.map(\.dto.displayName) == ["new.txt"])
  }

  @Test func refreshDetectsReplacedParentFromLeafEventAndCaseOnlyRename() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let docs = url.appendingPathComponent("Docs", isDirectory: true)
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    try write("old", to: docs.appendingPathComponent("old.txt"))
    let index = FileSearchIndex(root: try FileSearchRoot.authorize(directory: url))
    _ = try await index.rebuild()

    try FileManager.default.moveItem(at: docs, to: url.appendingPathComponent(".env-backup"))
    try FileManager.default.createDirectory(at: docs, withIntermediateDirectories: false)
    let new = docs.appendingPathComponent("new.txt")
    try write("new", to: new)
    _ = try await index.refresh(changedPaths: ["Docs/new.txt"])
    let query = try FileSearchQuery.parse("~/Docs")
    #expect(try await index.search(query).map(\.dto.displayName) == ["new.txt"])

    try FileManager.default.moveItem(at: new, to: docs.appendingPathComponent("NEW.txt"))
    _ = try await index.refresh(changedPaths: ["Docs/new.txt", "Docs/NEW.txt"])
    #expect(try await index.search(query).map(\.dto.displayName) == ["NEW.txt"])
  }

  @Test func refreshKeepsPreviousCatalogQueryableDuringFullRescan() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    for number in 0..<2_000 {
      try write("fixture", to: url.appendingPathComponent("item-\(number).txt"))
    }
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()
    try write("new", to: url.appendingPathComponent("fresh.txt"))

    let refresh = Task { try await index.refresh(changedPaths: []) }
    await Task.yield()
    let existing = try await index.search(FileSearchQuery(text: "item-0"))
    #expect(existing.count == 1)
    let snapshot = try await refresh.value
    #expect(snapshot.entryCount == 2_001)
    #expect(try await index.search(FileSearchQuery(text: "fresh")).count == 1)
  }

  @Test func interruptedDirectoryScanSkipsOnlyTheMovedChildAndRejectsRootReplacement() async throws
  {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let authorized = url.appendingPathComponent("authorized", isDirectory: true)
    let nested = authorized.appendingPathComponent("nested", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try write("fixture", to: nested.appendingPathComponent("note.txt"))
    try write("fixture", to: authorized.appendingPathComponent("visible.txt"))
    let root = try FileSearchRoot.authorize(directory: authorized)
    let directory = try root.open()
    let child = try directory.openChild("nested", directoryOnly: true)
    let scan = try FileSearchDirectory(root: root, directory: child, path: "nested", parent: 0)
    let rootScan = try FileSearchDirectory(root: root, directory: directory, path: "", parent: nil)

    try FileManager.default.moveItem(at: nested, to: url.appendingPathComponent("moved"))
    let batch = try await scan.next()
    #expect(batch.finished && batch.skipped == 1 && batch.records.isEmpty)
    let visible = try await rootScan.next()
    #expect(visible.records.map(\.name) == ["visible.txt"])

    try FileManager.default.moveItem(at: authorized, to: url.appendingPathComponent("old"))
    try FileManager.default.createDirectory(at: authorized, withIntermediateDirectories: false)
    await #expect(throws: FileIdentityError.self) { _ = try await rootScan.next() }
  }

  @Test func excludedBatchPreservesCurrentTicketButStillVerifiesRoot() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    let authorized = url.appendingPathComponent("authorized", isDirectory: true)
    try FileManager.default.createDirectory(at: authorized, withIntermediateDirectories: false)
    try write("fixture", to: authorized.appendingPathComponent("visible.txt"))
    let root = try FileSearchRoot.authorize(directory: authorized, excludedRelativePaths: ["Cache"])
    let index = FileSearchIndex(root: root)
    let before = try await index.rebuild()
    let hits = try await index.search(FileSearchQuery(text: "visible"))
    let result = try #require(hits.first?.dto)
    let after = try await index.refresh(changedPaths: [".env.local", ".ssh/new.txt", "Cache/tmp"])
    #expect(after == before)
    let executor = FileActionExecutor(copyPath: { _ in true })
    _ = try await index.execute(.copyPath, result: result, using: executor)

    try FileManager.default.moveItem(at: authorized, to: url.appendingPathComponent("old"))
    try FileManager.default.createDirectory(at: authorized, withIntermediateDirectories: false)
    await #expect(throws: FileSearchError.rootIdentityChanged) {
      _ = try await index.refresh(changedPaths: [".env.local"])
    }
    #expect(await index.status == .permissionDenied)
  }

  @Test func incrementalCapacityMatchesRebuildAndRecoversAfterDeletion() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    try write("first", to: url.appendingPathComponent("first.txt"))
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root, maximumEntries: 2)
    let initial = try await index.rebuild()
    #expect(initial.status == .ready)
    let second = url.appendingPathComponent("second.txt")
    try write("second", to: second)
    let full = try await index.refresh(changedPaths: ["second.txt"])
    #expect(full.entryCount == 2 && full.truncated && full.status == .incomplete)
    let matches = try await index.search(FileSearchQuery(text: "second"))
    #expect(matches.map(\.dto.displayName) == ["second.txt"])
    try FileManager.default.removeItem(at: second)
    let recovered = try await index.refresh(changedPaths: ["second.txt"])
    #expect(recovered.status == .ready && recovered.entryCount == 1 && !recovered.truncated)
  }

  @Test func refreshIgnoresSensitiveEventsAndRescansWhenTheIndexIsTruncated() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    try write("visible", to: url.appendingPathComponent("visible.txt"))
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()
    try write("secret", to: url.appendingPathComponent(".env.local"))
    let sensitive = try await index.refresh(changedPaths: [".env.local"])
    #expect(sensitive.entryCount == 1)
    #expect(
      try await index.search(FileSearchQuery(text: "")).map(\.dto.displayName) == ["visible.txt"])

    let bounded = FileSearchIndex(root: root, maximumEntries: 1)
    let partial = try await bounded.rebuild()
    #expect(partial.truncated)
    try write("second", to: url.appendingPathComponent("second.txt"))
    let full = try await bounded.refresh(changedPaths: ["second.txt"])
    #expect(full.truncated && full.entryCount == 1)
    #expect(try await bounded.search(FileSearchQuery(text: "second")).isEmpty)
  }

  @Test func refreshAdvancesQueryGenerationAndRevokesOldResults() async throws {
    let url = try fixture()
    defer { try? FileManager.default.removeItem(at: url) }
    try write("fixture", to: url.appendingPathComponent("note.txt"))
    let root = try FileSearchRoot.authorize(directory: url)
    let index = FileSearchIndex(root: root)
    _ = try await index.rebuild()
    let query = try FileSearchQuery(text: "note")
    let previous = try await index.search(query, generation: 40)
    try write("updated", to: url.appendingPathComponent("note.txt"))
    _ = try await index.refresh(changedPaths: ["note.txt"])
    await #expect(throws: FileSearchError.staleGeneration) {
      _ = try await index.search(query, generation: 40)
    }
    #expect(try await index.search(query, generation: 41).count == 1)
    let executor = FileActionExecutor(copyPath: { _ in true })
    await #expect(throws: FileActionError.invalidResult) {
      _ = try await index.execute(
        .copyPath, result: try #require(previous.first?.dto), using: executor)
    }
  }
}
