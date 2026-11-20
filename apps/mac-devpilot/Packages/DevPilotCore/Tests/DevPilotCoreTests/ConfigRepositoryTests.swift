import Darwin
import Foundation
import Testing

@testable import DevPilotCore

@Suite("Private service configuration repository")
struct ConfigRepositoryTests {
  private func fixture() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      "devpilot-catalog-" + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(
      at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return root
  }

  private func configuration(
    name: String = "Synthetic service", profile: String = "fixture", tool: String = "auto"
  ) -> DevPilotConfiguration {
    DevPilotConfiguration(
      schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(colima: tool),
      services: [
        ServiceDefinition(id: "fixture", name: name, config: .colima(.init(profile: profile)))
      ])
  }

  private func externalWrite(_ data: Data, to url: URL) throws {
    try data.write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  @Test func missingLoadIsSideEffectFreeAndInitializationNeverOverwrites() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let repository = try ConfigRepository(directory: root)
    let missing = await repository.load()
    #expect(missing.isMissing && missing.activeSnapshot == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    let initial = try await repository.initializeIfMissing(configuration())
    #expect(initial.activeSnapshot?.configuration == configuration())
    #expect(!(await repository.isTrusted(serviceID: "fixture", expectedRevision: initial.revision)))
    let second = try await repository.initializeIfMissing(configuration(profile: "other"))
    #expect(second == initial)
    for name in [ConfigRepository.configurationFileName, ConfigRepository.lastGoodFileName] {
      let attributes = try FileManager.default.attributesOfItem(
        atPath: root.appendingPathComponent(name).path)
      #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }
  }

  @Test func atomicSaveBacksUpExactBytesAndRejectsStaleRevision() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let repository = try ConfigRepository(directory: root)
    let initial = try await repository.initializeIfMissing(configuration())
    let original = try #require(await repository.rawDocument())
    let next = try await repository.save(
      configuration(name: "Renamed"), expectedRevision: initial.revision)
    #expect(next.revision != initial.revision)
    #expect(
      try Data(contentsOf: root.appendingPathComponent(ConfigRepository.backupFileName)) == original
    )
    await #expect(throws: ConfigRepositoryError.conflict) {
      try await repository.save(
        configuration(profile: "changed"), expectedRevision: initial.revision)
    }
    #expect((await repository.load()).snapshot?.configuration.services.first?.name == "Renamed")
  }

  @Test func invalidExternalEditRetainsLastGoodAcrossRestartButNeverAuthorizesIt() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let repository = try ConfigRepository(directory: root)
    let valid = try await repository.initializeIfMissing(configuration())
    try await repository.approve(serviceID: "fixture", expectedRevision: valid.revision)
    #expect(await repository.isTrusted(serviceID: "fixture", expectedRevision: valid.revision))
    let invalid = Data("schemaVersion: [broken".utf8)
    try externalWrite(
      invalid, to: root.appendingPathComponent(ConfigRepository.configurationFileName))
    let reloaded = try ConfigRepository(directory: root)
    let state = await reloaded.load()
    #expect(state.isReadOnly && state.activeSnapshot == nil)
    #expect(state.snapshot == valid.snapshot)
    #expect(await reloaded.rawDocument() == invalid)
    #expect(!(await reloaded.isTrusted(serviceID: "fixture", expectedRevision: valid.revision)))
    await #expect(throws: ConfigRepositoryError.readOnly) {
      try await reloaded.save(configuration(), expectedRevision: state.revision)
    }
    try externalWrite(
      ConfigurationCodec.encode(configuration()),
      to: root.appendingPathComponent(ConfigRepository.configurationFileName))
    let restored = await reloaded.load()
    #expect(!(await reloaded.isTrusted(serviceID: "fixture", expectedRevision: restored.revision)))
  }

  @Test func unsupportedVersionsDriversAndFieldsPreserveRawDocument() async throws {
    for document in [
      "schemaVersion: 99\nservices:\n- id: future\n  name: Future service\n  kind: futureDriver\n",
      "schemaVersion: 1\nservices:\n- id: future\n  name: Future service\n  kind: futureDriver\n",
      "schemaVersion: 1\nunknownField: true\nservices: []\n",
    ] {
      let root = try fixture()
      defer { try? FileManager.default.removeItem(at: root) }
      let original = Data(document.utf8)
      try externalWrite(
        original, to: root.appendingPathComponent(ConfigRepository.configurationFileName))
      let repository = try ConfigRepository(directory: root)
      let state = await repository.load()
      #expect(state.activeSnapshot == nil && state.isReadOnly)
      #expect(await repository.rawDocument() == original)
      if document.contains("futureDriver") {
        #expect(state.unsupportedServices.first?.kind == "futureDriver")
        #expect(state.unsupportedServices.first?.id == "future")
      }
    }
  }

  @Test func strictInspectionRejectsAmbiguousAndComplexDocuments() {
    for source in [
      "schemaVersion: 1\nschemaVersion: 2\nservices: []",
      "schemaVersion: 1\nservices: &items []",
      "schemaVersion: 1\nservices: []\n---\nschemaVersion: 1",
      "schemaVersion: 1\nservices:\n- id: duplicate\n  name: One\n  kind: new\n- id: duplicate\n  name: Two\n  kind: new",
    ] {
      #expect(throws: ConfigurationError.self) {
        try ConfigurationCodec.inspectDocument(Data(source.utf8))
      }
    }
  }

  @Test func externalSaveConflictAndInvalidImportDoNotOverwrite() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let repository = try ConfigRepository(directory: root)
    let initial = try await repository.initializeIfMissing(configuration())
    let externallyChanged = try ConfigurationCodec.encode(configuration(name: "External"))
    try externalWrite(
      externallyChanged, to: root.appendingPathComponent(ConfigRepository.configurationFileName))
    await #expect(throws: ConfigRepositoryError.conflict) {
      try await repository.save(
        configuration(name: "Unsaved draft"), expectedRevision: initial.revision)
    }
    await #expect(throws: ConfigurationError.self) {
      try await repository.importConfiguration(
        Data("not a configuration".utf8), expectedRevision: initial.revision)
    }
    #expect(await repository.rawDocument() == externallyChanged)
  }

  @Test func approvalSurvivesCosmeticsButNotExecutionChangesOrImport() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let repository = try ConfigRepository(directory: root)
    var state = try await repository.initializeIfMissing(configuration())
    try await repository.approve(serviceID: "fixture", expectedRevision: state.revision)
    state = try await repository.save(
      configuration(name: "Renamed"), expectedRevision: state.revision)
    #expect(await repository.isTrusted(serviceID: "fixture", expectedRevision: state.revision))
    state = try await repository.save(
      configuration(profile: "different"), expectedRevision: state.revision)
    #expect(!(await repository.isTrusted(serviceID: "fixture", expectedRevision: state.revision)))
    try await repository.approve(serviceID: "fixture", expectedRevision: state.revision)
    state = try await repository.save(
      configuration(profile: "different", tool: "/tmp/synthetic-colima"),
      expectedRevision: state.revision)
    #expect(!(await repository.isTrusted(serviceID: "fixture", expectedRevision: state.revision)))
    try await repository.approve(serviceID: "fixture", expectedRevision: state.revision)
    let sameDocument = try #require(await repository.rawDocument())
    state = try await repository.importConfiguration(sameDocument, expectedRevision: state.revision)
    #expect(!(await repository.isTrusted(serviceID: "fixture", expectedRevision: state.revision)))
  }

  @Test func corruptTrustIsPreservedAndCannotAuthorize() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let repository = try ConfigRepository(directory: root)
    let state = try await repository.initializeIfMissing(configuration())
    let invalid = Data("{\"schemaVersion\":1,\"schemaVersion\":1,\"approvals\":{}}".utf8)
    let file = root.appendingPathComponent(ConfigRepository.trustFileName)
    try externalWrite(invalid, to: file)
    #expect((await repository.load()).diagnostic == .invalidTrust)
    #expect(!(await repository.isTrusted(serviceID: "fixture", expectedRevision: state.revision)))
    #expect(try Data(contentsOf: file) == invalid)
  }

  @Test func externalTrustRecoveryReplacesARejectedCachedDocument() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let repository = try ConfigRepository(directory: root)
    let state = try await repository.initializeIfMissing(configuration())
    let file = root.appendingPathComponent(ConfigRepository.trustFileName)
    try externalWrite(Data("{\"schemaVersion\":1}".utf8), to: file)
    #expect((await repository.load()).diagnostic == .invalidTrust)
    #expect(!(await repository.isTrusted(serviceID: "fixture", expectedRevision: state.revision)))

    try externalWrite(Data("{\"approvals\":{},\"schemaVersion\":1}".utf8), to: file)
    #expect((await repository.load()).diagnostic == nil)
    #expect(!(await repository.isTrusted(serviceID: "fixture", expectedRevision: state.revision)))
  }

  @Test func externalTrustRevocationInvalidatesCachedTrustedServices() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let repository = try ConfigRepository(directory: root)
    let state = try await repository.initializeIfMissing(configuration())
    try await repository.approve(serviceID: "fixture", expectedRevision: state.revision)
    #expect(await repository.isTrusted(serviceID: "fixture", expectedRevision: state.revision))

    let trust = Data("{\"approvals\":{},\"schemaVersion\":1}".utf8)
    try externalWrite(trust, to: root.appendingPathComponent(ConfigRepository.trustFileName))
    #expect(!(await repository.isTrusted(serviceID: "fixture", expectedRevision: state.revision)))
  }

  @Test func batchTrustUsesCurrentRevisionAndExcludesDisabledOrUnapprovedServices() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let definitions = [
      ServiceDefinition(id: "one", name: "One", config: .colima(.init(profile: "one"))),
      ServiceDefinition(id: "two", name: "Two", config: .colima(.init(profile: "two"))),
      ServiceDefinition(
        id: "disabled", name: "Disabled", enabled: false,
        config: .colima(.init(profile: "disabled"))),
    ]
    let repository = try ConfigRepository(directory: root)
    let state = try await repository.initializeIfMissing(
      DevPilotConfiguration(
        schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(),
        services: definitions))
    try await repository.approve(serviceID: "one", expectedRevision: state.revision)
    try await repository.approve(serviceID: "disabled", expectedRevision: state.revision)
    #expect(await repository.trustedServiceIDs(expectedRevision: state.revision) == ["one"])
    #expect(await repository.trustedServiceIDs(expectedRevision: "stale") == [])
    try await repository.revoke(serviceID: "one", expectedRevision: state.revision)
    #expect(await repository.trustedServiceIDs(expectedRevision: state.revision) == [])
  }

  @Test func exportRedactsAllArgumentAndEnvironmentValuesAndDisablesServices() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let service = ServiceDefinition(
      id: "synthetic", name: "Synthetic",
      config: .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: "synthetic", workingDirectory: "/tmp/synthetic-project", executable: "node",
          arguments: ["server.js", "SYNTHETIC_ARG_SECRET"], unsetEnvironment: ["PNPM_HOME"],
          environment: ["TOKEN": "SYNTHETIC_ENV_SECRET"], logFile: "/tmp/synthetic-log",
          expectedPorts: [49199], health: .init(url: "http://127.0.0.1:49199/"))))
    let configuration = DevPilotConfiguration(
      schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: [service])
    let repository = try ConfigRepository(directory: root)
    let state = try await repository.initializeIfMissing(configuration)
    try await repository.approve(serviceID: service.id, expectedRevision: state.revision)
    let data = try await repository.exportConfiguration()
    let text = String(decoding: data, as: UTF8.self)
    #expect(!text.contains("SYNTHETIC_ARG_SECRET") && !text.contains("SYNTHETIC_ENV_SECRET"))
    #expect(!text.contains("approvals") && !text.contains(state.revision))
    let exported = try ConfigurationCodec.decode(data)
    #expect(exported.services.allSatisfy { !$0.enabled })
    #expect(await repository.isTrusted(serviceID: service.id, expectedRevision: state.revision))
  }

  @Test func symlinksHardlinksAndNonPrivateFilesAreRejectedWithoutChangingThem() async throws {
    for scenario in ["symlink", "hardlink", "permissions"] {
      let root = try fixture()
      defer { try? FileManager.default.removeItem(at: root) }
      let target = root.appendingPathComponent("original")
      let file = root.appendingPathComponent(ConfigRepository.configurationFileName)
      let bytes = try ConfigurationCodec.encode(configuration())
      try externalWrite(bytes, to: target)
      switch scenario {
      case "symlink":
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
      case "hardlink": try FileManager.default.linkItem(at: target, to: file)
      default:
        try externalWrite(bytes, to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
      }
      let repository = try ConfigRepository(directory: root)
      #expect((await repository.load()).diagnostic == .unsafeStorage)
      #expect(await repository.rawDocument() == nil)
      #expect(try Data(contentsOf: target) == bytes)
      if scenario == "permissions" {
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o644)
      }
    }
  }

  @Test func directoryPermissionsAndReplacementAreRefused() async throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let privateDirectory = root.appendingPathComponent("configuration", isDirectory: true)
    let repository = try ConfigRepository(directory: privateDirectory)
    let initial = try await repository.initializeIfMissing(configuration())
    let displaced = root.appendingPathComponent("displaced", isDirectory: true)
    try FileManager.default.moveItem(at: privateDirectory, to: displaced)
    try FileManager.default.createDirectory(
      at: privateDirectory, withIntermediateDirectories: false,
      attributes: [.posixPermissions: 0o700])
    #expect((await repository.load()).diagnostic == .unsafeStorage)
    await #expect(throws: ConfigRepositoryError.conflict) {
      try await repository.save(
        configuration(name: "Never written"), expectedRevision: initial.revision)
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: privateDirectory.path).isEmpty)
    try FileManager.default.setAttributes(
      [.posixPermissions: 0o755], ofItemAtPath: privateDirectory.path)
    #expect(throws: ConfigRepositoryError.unsafeStorage) {
      try ConfigRepository(directory: privateDirectory)
    }
  }

  @Test func exclusivePublicationRefusesAnExistingDestination() throws {
    let root = try fixture()
    defer { try? FileManager.default.removeItem(at: root) }
    let storage = try CatalogPrivateDirectory(directory: root)
    try storage.replace(Data("original".utf8), named: "fixture", expected: nil)
    #expect(throws: ConfigRepositoryError.conflict) {
      try storage.replace(Data("replacement".utf8), named: "fixture", expected: nil)
    }
    #expect(try storage.read("fixture") == Data("original".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["fixture"])
  }
}
