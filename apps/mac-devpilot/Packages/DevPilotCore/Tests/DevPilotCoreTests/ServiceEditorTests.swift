import DevPilotCore
import Foundation
import Testing

private func editorConfiguration(_ services: [ServiceDefinition]) -> DevPilotConfiguration {
  DevPilotConfiguration(
    schemaVersion: 1, settings: GlobalSettings(), toolPaths: ToolPaths(), services: services)
}

@Suite("Service editor")
struct ServiceEditorTests {
  @Test("built-in definitions round trip through editable fields without losing execution values")
  func roundTripsEveryDriverWithoutChangingDefinition() throws {
    let definitions = [
      ServiceCatalogRecipes.colima(),
      ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/catalog-fixture"),
      ServiceCatalogRecipes.tmux(
        id: "python.web", workingDirectory: "${HOME}/workspace/python", executable: "python3"),
    ]
    let configuration = editorConfiguration(definitions)
    for definition in definitions {
      let draft = ServiceEditorDraft(service: definition)
      #expect(try draft.definition(in: configuration) == definition)
    }
  }

  @Test("renaming a service preserves stable ID and execution definition")
  func renameDoesNotReplaceIdentityOrCommand() throws {
    let original = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/catalog-fixture")
    var draft = ServiceEditorDraft(service: original)
    try draft.setValue(.text("我的本地 Web"), for: .name)
    let changed = try draft.definition(in: editorConfiguration([original]))
    #expect(changed.id == original.id)
    #expect(changed.config == original.config)
    #expect(changed.name == "我的本地 Web")
    #expect(throws: ServiceEditorError.readOnlyField(.id)) {
      try draft.setValue(.text("different.id"), for: .id)
    }
  }

  @Test(
    "dsh convenience toggle changes one literal token and does not require a special service ID")
  func skipBuildIsComputedFromRecipeArguments() throws {
    let recipe = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/catalog-fixture")
    let instance = ServiceDefinition(id: "my.second-web", name: "Second web", config: recipe.config)
    var draft = ServiceEditorDraft(service: instance)
    #expect(draft.descriptor.fields.contains(where: { $0.id == .skipBuild }))
    try draft.setValue(.boolean(false), for: .skipBuild)
    let result = try draft.definition(in: editorConfiguration([instance]))
    guard case .tmuxProcess(let config) = result.config else {
      Issue.record("Expected tmux service")
      return
    }
    #expect(
      config.arguments == [
        "run", "dev:web", "--", "--patch", "${workingDirectory}/tmp/fix-connection.patch.yml",
      ])
    #expect(draft.value(for: .skipBuild) == .boolean(false))
    try draft.setValue(.boolean(true), for: .skipBuild)
    #expect(try draft.definition(in: editorConfiguration([instance])) == instance)
  }

  @Test("arbitrary arguments remain literal and do not gain recipe-specific controls")
  func argumentsAreNeverShellParsedOrSilentlyRewritten() throws {
    let original = ServiceCatalogRecipes.tmux(
      id: "custom.web", workingDirectory: "/tmp/catalog-fixture", executable: "node")
    var draft = ServiceEditorDraft(service: original)
    let arguments = [
      "server file.js", "", "--message", "'quoted value'", "$(literal)", "--skip-build",
    ]
    try draft.setValue(.stringList(arguments), for: .arguments)
    #expect(!draft.descriptor.fields.contains(where: { $0.id == .skipBuild }))
    #expect(throws: ServiceEditorError.invalidField(.skipBuild)) {
      try draft.setValue(.boolean(false), for: .skipBuild)
    }
    guard
      case .tmuxProcess(let config) = try draft.definition(
        in: editorConfiguration([original])
      ).config
    else {
      Issue.record("Expected tmux service")
      return
    }
    #expect(config.arguments == arguments)
  }

  @Test("copying assigns distinct service and runtime IDs and defaults to disabled")
  func duplicateAvoidsBothIdentityCollisions() throws {
    let original = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/catalog-fixture")
    let identifier = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    let first = try ServiceEditorDraft(service: original).duplicated(
      existingServices: [original], identifier: identifier)
    let firstDefinition = try first.definition(in: editorConfiguration([original]))
    let second = try ServiceEditorDraft(service: original).duplicated(
      existingServices: [original, firstDefinition], identifier: identifier)
    let secondDefinition = try second.definition(
      in: editorConfiguration([original, firstDefinition]))
    #expect(first.id != original.id)
    #expect(second.id != first.id)
    #expect(!firstDefinition.enabled && !secondDefinition.enabled)
    guard case .tmuxProcess(let firstConfig) = firstDefinition.config,
      case .tmuxProcess(let secondConfig) = secondDefinition.config
    else {
      Issue.record("Expected tmux definitions")
      return
    }
    #expect(firstConfig.tmuxSession != secondConfig.tmuxSession)
    #expect(firstConfig.logFile != secondConfig.logFile)
    #expect(firstConfig.arguments == secondConfig.arguments)
  }

  @Test("copying Colima chooses another profile identity instead of duplicating default")
  func duplicateColimaProfileRemainsValid() throws {
    let original = ServiceCatalogRecipes.colima()
    let copied = try ServiceEditorDraft(service: original).duplicated(existingServices: [original])
    let definition = try copied.definition(in: editorConfiguration([original]))
    #expect(definition.id != original.id)
    #expect(definition.config != original.config)
    #expect(!definition.enabled)
  }

  @Test("full-document validation detects another configured service using the requested session")
  func rejectsDuplicateRuntimeIdentityDuringSave() throws {
    let first = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/catalog-fixture")
    let second = ServiceCatalogRecipes.tmux(
      id: "second.web", workingDirectory: "/tmp/catalog-fixture")
    var draft = ServiceEditorDraft(service: second)
    try draft.setValue(.text("dshweb"), for: .tmuxSession)
    #expect(throws: ConfigurationError.duplicateServiceIdentity) {
      try draft.definition(in: editorConfiguration([first, second]))
    }
  }

  @Test("environment duplicate names are rejected before dictionary conversion loses a row")
  func duplicateEnvironmentRowsAreNotSilentlyCollapsed() throws {
    let original = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/catalog-fixture")
    var draft = ServiceEditorDraft(service: original)
    try draft.setValue(
      .keyValueList([
        .init(key: "SYNTHETIC_KEY", value: "test-one"),
        .init(key: "SYNTHETIC_KEY", value: "test-two"),
      ]), for: .environment)
    #expect(throws: ServiceEditorError.duplicateEnvironmentKey) {
      try draft.definition(in: editorConfiguration([original]))
    }
  }

  @Test("field type mismatches and missing data refuse conversion")
  func invalidDraftCannotProducePartialDefinition() throws {
    let original = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/catalog-fixture")
    var draft = ServiceEditorDraft(service: original)
    #expect(throws: ServiceEditorError.invalidField(.workingDirectory)) {
      try draft.setValue(.boolean(true), for: .workingDirectory)
    }
    draft.values.removeValue(forKey: .healthURL)
    #expect(throws: ServiceEditorError.invalidField(.healthURL)) {
      try draft.definition(in: editorConfiguration([original]))
    }
    draft.values[.healthURL] = .text("http://127.0.0.1:3080/")
    draft.values[.profile] = .text("unexpected")
    #expect(throws: ServiceEditorError.invalidField(.profile)) {
      try draft.definition(in: editorConfiguration([original]))
    }
  }

  @Test(
    "read-only security controls cannot be changed and validator also rejects forged draft values")
  func safetyRequirementsSurviveEditingAndTampering() throws {
    let original = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/catalog-fixture")
    var draft = ServiceEditorDraft(service: original)
    #expect(throws: ServiceEditorError.readOnlyField(.requireManagedOwnershipForStop)) {
      try draft.setValue(.boolean(false), for: .requireManagedOwnershipForStop)
    }
    draft.values[.requireManagedOwnershipForStop] = .boolean(false)
    #expect(throws: ConfigurationError.safetyInvariant) {
      try draft.definition(in: editorConfiguration([original]))
    }
  }

  @Test("health controls use the same bounds and loopback policy as configuration files")
  func healthEditingCannotBypassConfigurationValidation() throws {
    let original = ServiceCatalogRecipes.dsh(workingDirectory: "/tmp/catalog-fixture")
    var draft = ServiceEditorDraft(service: original)
    try draft.setValue(.integer(601), for: .startupTimeoutSeconds)
    #expect(throws: ConfigurationError.invalidValue) {
      try draft.definition(in: editorConfiguration([original]))
    }
    try draft.setValue(.integer(90), for: .startupTimeoutSeconds)
    try draft.setValue(.text("https://example.invalid/"), for: .healthURL)
    #expect(throws: ConfigurationError.invalidLoopbackURL) {
      try draft.definition(in: editorConfiguration([original]))
    }
  }
}
