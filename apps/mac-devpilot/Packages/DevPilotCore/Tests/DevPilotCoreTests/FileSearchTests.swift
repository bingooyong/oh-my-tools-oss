import Darwin
import Foundation
import Testing

@testable import DevPilotCore

@Suite("File search core")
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
}
