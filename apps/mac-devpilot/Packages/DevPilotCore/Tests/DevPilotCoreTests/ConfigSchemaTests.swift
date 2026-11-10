import DevPilotCore
import Foundation
import Testing

private func dshService(
  id: String = "dsh.web",
  session: String = "devpilot-dsh-web",
  workingDirectory: String = "${HOME}/workspace/dsh",
  healthURL: String = "http://127.0.0.1:3080/"
) -> ServiceDefinition {
  ServiceDefinition(
    id: id,
    name: "dsh Web",
    config: .tmuxProcess(
      TmuxProcessConfiguration(
        tmuxSession: session,
        workingDirectory: workingDirectory,
        executable: "pnpm",
        arguments: ["run", "dev:web", "--", "--patch", "${workingDirectory}/tmp/patch.yml"],
        unsetEnvironment: ["PNPM_HOME"],
        environment: ["npm_config_verify_deps_before_run": "false"],
        logFile: "${workingDirectory}/tmp/dev-web.log",
        expectedPorts: [3080],
        health: HTTPHealthConfiguration(url: healthURL),
        safety: ServiceSafety()
      )
    )
  )
}

private func validConfiguration(services: [ServiceDefinition] = [dshService()])
  -> DevPilotConfiguration
{
  DevPilotConfiguration(
    schemaVersion: 1,
    settings: GlobalSettings(),
    toolPaths: ToolPaths(),
    services: services
  )
}

@Suite("Configuration schema")
struct ConfigSchemaTests {
  @Test("a valid P0 configuration produces an immutable trust snapshot")
  func validatesConfigurationAndCreatesSnapshot() throws {
    let configuration = validConfiguration()

    try ConfigurationValidator.validate(configuration)
    let snapshot = try ConfigSnapshot(configuration: configuration)

    #expect(snapshot.configuration == configuration)
    #expect(snapshot.digest.rawValue.count == 64)
  }

  @Test("strict YAML codec round trips only validated configuration")
  func roundTripsValidatedYAML() throws {
    let configuration = validConfiguration()

    let decoded = try ConfigurationCodec.decode(ConfigurationCodec.encode(configuration))

    #expect(decoded == configuration)
  }

  @Test("strict YAML codec accepts the published v1 tmux service shape")
  func decodesPublishedExampleShape() throws {
    let yaml = """
      schemaVersion: 1
      settings:
        refreshSeconds: 10
        requireConfirmationForTerminate: true
      toolPaths:
        colima: auto
        tmux: auto
        pnpm: auto
      services:
        - id: dsh.web
          kind: tmuxProcess
          name: dsh Web
          enabled: true
          tmuxSession: devpilot-dsh-web
          workingDirectory: ${HOME}/workspace/dsh
          executable: pnpm
          arguments: [run, dev:web, --, --patch, '${workingDirectory}/tmp/patch.yml']
          unsetEnvironment: [PNPM_HOME]
          environment:
            npm_config_verify_deps_before_run: 'false'
          logFile: ${workingDirectory}/tmp/dev-web.log
          expectedPorts: [3080]
          health:
            type: http
            url: http://127.0.0.1:3080/
            allowedStatusRanges: ['200-399']
            startupTimeoutSeconds: 90
            probeIntervalSeconds: 2
          safety:
            requireManagedOwnershipForStop: true
            rejectExternalPortOccupant: true
      """

    let decoded = try ConfigurationCodec.decode(Data(yaml.utf8))

    #expect(decoded.services.count == 1)
    #expect(decoded.services[0].kind == .tmuxProcess)
  }

  @Test("trust digest changes with executable configuration changes")
  func invalidatesTrustWhenExecutableConfigurationChanges() throws {
    let original = validConfiguration()
    let changed = DevPilotConfiguration(
      schemaVersion: original.schemaVersion,
      settings: original.settings,
      toolPaths: original.toolPaths,
      services: [dshService(workingDirectory: "${HOME}/workspace/other")]
    )

    #expect(
      try ConfigSnapshot(configuration: original).digest
        != ConfigSnapshot(configuration: changed).digest)
  }

  @Test("trust digest binds executable arguments environment and tool paths")
  func invalidatesTrustAcrossAllExecutionInputs() throws {
    let original = validConfiguration()
    let originalDigest = try ConfigSnapshot(configuration: original).digest
    let variants = [
      DevPilotConfiguration(
        schemaVersion: 1,
        settings: original.settings,
        toolPaths: ToolPaths(pnpm: "/opt/homebrew/bin/pnpm"),
        services: original.services
      ),
      DevPilotConfiguration(
        schemaVersion: 1,
        settings: original.settings,
        toolPaths: original.toolPaths,
        services: [
          ServiceDefinition(
            id: "dsh.web",
            name: "dsh Web",
            config: .tmuxProcess(
              TmuxProcessConfiguration(
                tmuxSession: "devpilot-dsh-web",
                workingDirectory: "${HOME}/workspace/dsh",
                executable: "node",
                arguments: ["server.js"],
                unsetEnvironment: [],
                environment: ["NODE_ENV": "development"],
                logFile: "${workingDirectory}/tmp/dev-web.log",
                expectedPorts: [3080],
                health: HTTPHealthConfiguration(url: "http://127.0.0.1:3080/")
              )
            )
          )
        ]
      ),
    ]

    for variant in variants {
      #expect(try ConfigSnapshot(configuration: variant).digest != originalDigest)
    }
  }

  @Test("schema and safety downgrades are rejected")
  func rejectsUnsupportedSchemaAndSafetyDowngrades() {
    let unsupported = DevPilotConfiguration(
      schemaVersion: 2, settings: GlobalSettings(), toolPaths: ToolPaths(), services: [])
    #expect(throws: ConfigurationError.unsupportedSchemaVersion) {
      try ConfigurationValidator.validate(unsupported)
    }

    let unsafeGlobal = DevPilotConfiguration(
      schemaVersion: 1,
      settings: GlobalSettings(requireConfirmationForTerminate: false),
      toolPaths: ToolPaths(),
      services: []
    )
    #expect(throws: ConfigurationError.safetyInvariant) {
      try ConfigurationValidator.validate(unsafeGlobal)
    }

    let unsafeService = ServiceDefinition(
      id: "dsh.web",
      name: "dsh Web",
      config: .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: "devpilot-dsh-web",
          workingDirectory: "${HOME}/workspace/dsh",
          executable: "pnpm",
          arguments: [],
          unsetEnvironment: [],
          environment: [:],
          logFile: "${workingDirectory}/tmp/log",
          expectedPorts: [],
          health: HTTPHealthConfiguration(url: "http://localhost:3080/"),
          safety: ServiceSafety(requireManagedOwnershipForStop: false)
        )
      )
    )
    #expect(throws: ConfigurationError.safetyInvariant) {
      try ConfigurationValidator.validate(validConfiguration(services: [unsafeService]))
    }

    let externalPortAllowed = ServiceDefinition(
      id: "dsh.other",
      name: "dsh Other",
      config: .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: "devpilot-dsh-other",
          workingDirectory: "${HOME}/workspace/dsh",
          executable: "pnpm",
          arguments: [],
          unsetEnvironment: [],
          environment: [:],
          logFile: "${workingDirectory}/tmp/log",
          expectedPorts: [],
          health: HTTPHealthConfiguration(url: "http://localhost:3080/"),
          safety: ServiceSafety(rejectExternalPortOccupant: false)
        )
      )
    )
    #expect(throws: ConfigurationError.safetyInvariant) {
      try ConfigurationValidator.validate(validConfiguration(services: [externalPortAllowed]))
    }
  }

  @Test("schema enforces operational bounds before a snapshot can be used")
  func rejectsOutOfRangeConfiguration() throws {
    for settings in [
      GlobalSettings(refreshSeconds: 4), GlobalSettings(refreshSeconds: 61),
      GlobalSettings(maxOperationOutputBytes: 0),
      GlobalSettings(maxOperationOutputBytes: 16_777_217),
      GlobalSettings(portStopGraceSeconds: 0), GlobalSettings(portStopGraceSeconds: 61),
    ] {
      #expect(throws: ConfigurationError.invalidValue) {
        try ConfigSnapshot(
          configuration: DevPilotConfiguration(
            schemaVersion: 1, settings: settings, toolPaths: ToolPaths(), services: []))
      }
    }
    for (ports, health) in [
      ([0], HTTPHealthConfiguration(url: "http://localhost:3080/")),
      ([65_536], HTTPHealthConfiguration(url: "http://localhost:3080/")),
      ([3080, 3080], HTTPHealthConfiguration(url: "http://localhost:3080/")),
      (
        [3080],
        HTTPHealthConfiguration(url: "http://localhost:3080/", allowedStatusRanges: ["399-200"])
      ),
      ([3080], HTTPHealthConfiguration(url: "http://localhost:3080/", startupTimeoutSeconds: 0)),
      ([3080], HTTPHealthConfiguration(url: "http://localhost:3080/", probeIntervalSeconds: 0)),
    ] {
      let service = ServiceDefinition(
        id: "fixture", name: "Fixture",
        config: .tmuxProcess(
          .init(
            tmuxSession: "fixture", workingDirectory: "/tmp/fixture", executable: "pnpm",
            arguments: [],
            unsetEnvironment: [], environment: [:], logFile: "/tmp/fixture/log",
            expectedPorts: ports, health: health)))
      #expect(throws: ConfigurationError.invalidValue) {
        try ConfigSnapshot(configuration: validConfiguration(services: [service]))
      }
    }
  }

  @Test("configuration rejects duplicate identities and unsafe endpoints")
  func rejectsDuplicateIdentitiesAndUnsafeEndpoints() {
    #expect(throws: ConfigurationError.duplicateServiceID) {
      try ConfigurationValidator.validate(
        validConfiguration(services: [dshService(), dshService()]))
    }
    #expect(throws: ConfigurationError.duplicateServiceIdentity) {
      try ConfigurationValidator.validate(
        validConfiguration(services: [dshService(), dshService(id: "dsh.other")])
      )
    }
    #expect(throws: ConfigurationError.invalidLoopbackURL) {
      try ConfigurationValidator.validate(
        validConfiguration(services: [dshService(healthURL: "https://example.test/")]))
    }
    #expect(throws: ConfigurationError.invalidToken) {
      try ConfigurationValidator.validate(
        validConfiguration(services: [dshService(workingDirectory: "${UNTRUSTED}/workspace")])
      )
    }
  }

  @Test("URL policy permits only canonical loopback HTTP endpoints")
  func acceptsOnlyLoopbackURLs() throws {
    #expect(try LoopbackURLPolicy.validate("https://[::1]:8443/status").host != nil)

    for unsafeURL in [
      "https://example.test/",
      "http://127.0.0.1@evil.test/",
      "http://127.0.0.1/?token=synthetic",
      "http://%31%32%37.0.0.1/",
    ] {
      #expect(throws: ConfigurationError.invalidLoopbackURL) {
        try LoopbackURLPolicy.validate(unsafeURL)
      }
    }
  }

  @Test("validator rejects path token nesting and NUL environment values")
  func rejectsUnsafePathsAndEnvironmentValues() {
    let nestedToken = dshService(workingDirectory: "${HOME}/${workingDirectory}/dsh")
    #expect(throws: ConfigurationError.invalidToken) {
      try ConfigurationValidator.validate(validConfiguration(services: [nestedToken]))
    }

    let nulEnvironment = ServiceDefinition(
      id: "dsh.nul",
      name: "dsh nul",
      config: .tmuxProcess(
        TmuxProcessConfiguration(
          tmuxSession: "devpilot-dsh-nul",
          workingDirectory: "${HOME}/workspace/dsh",
          executable: "pnpm",
          arguments: [],
          unsetEnvironment: [],
          environment: ["SAFE_VALUE": "left\u{0000}right"],
          logFile: "${workingDirectory}/tmp/log",
          expectedPorts: [],
          health: HTTPHealthConfiguration(url: "http://localhost:3080/")
        )
      )
    )
    #expect(throws: ConfigurationError.invalidValue) {
      try ConfigurationValidator.validate(validConfiguration(services: [nulEnvironment]))
    }
  }

  @Test("strict codec rejects duplicate keys aliases and unknown fields before decoding")
  func rejectsUnsafeYAMLStructures() {
    let duplicate = """
      schemaVersion: 1
      schemaVersion: 1
      settings: {}
      toolPaths: {}
      services: []
      """
    #expect(throws: ConfigurationError.duplicateYAMLKey) {
      try ConfigurationCodec.decode(Data(duplicate.utf8))
    }

    let alias = """
      schemaVersion: 1
      settings: &settings {}
      toolPaths: {}
      services: []
      """
    #expect(throws: ConfigurationError.unsupportedYAMLConstruct) {
      try ConfigurationCodec.decode(Data(alias.utf8))
    }

    let unknown = """
      schemaVersion: 1
      settings: {}
      toolPaths: {}
      services: []
      extra: value
      """
    #expect(throws: ConfigurationError.unknownField) {
      try ConfigurationCodec.decode(Data(unknown.utf8))
    }

    let nestedUnknown = """
      schemaVersion: 1
      settings:
        unexpected: true
      toolPaths: {}
      services: []
      """
    #expect(throws: ConfigurationError.unknownField) {
      try ConfigurationCodec.decode(Data(nestedUnknown.utf8))
    }

    let unknownKind = """
      schemaVersion: 1
      services:
        - id: unsupported.service
          kind: command
          name: Unsupported
      """
    #expect(throws: ConfigurationError.decodingFailed) {
      try ConfigurationCodec.decode(Data(unknownKind.utf8))
    }
  }

  @Test("YAML event preflight rejects depth before recursive node construction")
  func rejectsExcessiveYAMLDepth() {
    let nested = String(repeating: "[", count: 40) + "0" + String(repeating: "]", count: 40)
    #expect(throws: ConfigurationError.inputTooComplex) {
      try ConfigurationCodec.decode(Data(nested.utf8))
    }
  }

  @Test("YAML event preflight rejects malformed and dangerous structures")
  func rejectsDangerousYAMLStructures() {
    let fixtures: [(String, ConfigurationError)] = [
      ("schemaVersion: 1\n---\nschemaVersion: 1\n", .unsupportedYAMLConstruct),
      ("schemaVersion: &value 1\n", .unsupportedYAMLConstruct),
      ("schemaVersion: !secret 1\n", .unsupportedYAMLConstruct),
      ("[non-string]: value\n", .unsupportedYAMLConstruct),
    ]

    for (yaml, expected) in fixtures {
      #expect(throws: expected) {
        try ConfigurationCodec.decode(Data(yaml.utf8))
      }
    }
    #expect(throws: ConfigurationError.inputTooLarge) {
      try ConfigurationCodec.decode(Data(repeating: 0, count: 1_048_577))
    }
    #expect(throws: ConfigurationError.inputTooComplex) {
      try ConfigurationCodec.decode(Data(String(repeating: "- 1\n", count: 50_000).utf8))
    }
    #expect(throws: ConfigurationError.decodingFailed) {
      try ConfigurationCodec.decode(Data([0xFF, 0xFE, 0x00]))
    }
    let extremeDepth =
      String(repeating: "[", count: 10_000) + "0" + String(repeating: "]", count: 10_000)
    #expect(throws: ConfigurationError.decodingFailed) {
      try ConfigurationCodec.decode(Data(extremeDepth.utf8))
    }
  }
}
