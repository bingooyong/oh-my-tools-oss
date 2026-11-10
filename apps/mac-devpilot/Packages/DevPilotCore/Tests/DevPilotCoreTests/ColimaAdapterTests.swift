import Foundation
import Testing

@testable import DevPilotCore

private actor ColimaFakeExecutor: ProcessExecuting {
  private var outputs: [ProcessOutput]
  private(set) var commands: [CommandSpec] = []

  init(outputs: [ProcessOutput]) { self.outputs = outputs }

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    commands.append(command)
    guard !outputs.isEmpty else {
      return ProcessOutput(
        termination: .exited(0), stdout: Data(), stderr: Data(), truncated: false)
    }
    return outputs.removeFirst()
  }
}

private actor OverlapExecutor: ProcessExecuting {
  private(set) var active = 0
  private(set) var maximumActive = 0

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    active += 1
    maximumActive = max(maximumActive, active)
    try? await Task.sleep(for: .milliseconds(20))
    active -= 1
    if command.arguments.first == "list" {
      return processOutput(
        "[{\"name\":\"colima\",\"status\":\"Stopped\"},{\"name\":\"colima-work\",\"status\":\"Stopped\"}]"
      )
    }
    return processOutput("")
  }
}

private func processOutput(_ json: String, termination: ProcessTermination = .exited(0))
  -> ProcessOutput
{
  ProcessOutput(
    termination: termination, stdout: Data(json.utf8), stderr: Data(), truncated: false)
}

private func colimaContext(
  toolPath: String = "/usr/bin/true", profile: String = "colima"
) throws -> (ServiceContext, ServiceDefinition) {
  let service = ServiceDefinition(
    id: "colima", name: "Colima", config: .colima(.init(profile: profile)))
  let configuration = DevPilotConfiguration(
    schemaVersion: 1, settings: GlobalSettings(),
    toolPaths: ToolPaths(colima: toolPath), services: [service])
  let snapshot = try ConfigSnapshot(configuration: configuration)
  return (ServiceContext(snapshot: snapshot), service)
}

@Suite("Colima adapter")
struct ColimaAdapterTests {
  @Test func parsesNDJSONProfilesAndUnknownAdditiveFields() throws {
    let data = Data(
      """
      {"name":"colima","status":"Running","arch":"aarch64","future":true}
      {"name":"colima-work","status":"Stopped","future":{"x":1}}
      """.utf8)
    let records = try ColimaListParser.parse(data)
    #expect(records.map(\.name) == ["colima", "colima-work"])
    #expect(records[0].state == .value(.running))
    #expect(records[1].state == .value(.stopped))
  }

  @Test func parsesArrayAndRejectsMalformedOrDuplicateProfiles() throws {
    let array = Data("[{\"name\":\"colima\",\"status\":\"Stopped\"}]".utf8)
    #expect(try ColimaListParser.parse(array).count == 1)
    #expect(throws: ColimaAdapterError.malformedList) {
      try ColimaListParser.parse(Data("not-json".utf8))
    }
    #expect(throws: ColimaAdapterError.duplicateProfile) {
      try ColimaListParser.parse(
        Data(
          "{\"name\":\"colima\",\"status\":\"Stopped\"}\n{\"name\":\"default\",\"status\":\"Stopped\"}"
            .utf8))
    }
    #expect(throws: ColimaAdapterError.invalidProfile) {
      try ColimaListParser.parse(Data("[{\"name\":\"foreign\",\"status\":\"Stopped\"}]".utf8))
    }
  }

  @Test func profileAliasesUseOneCanonicalActionArgumentAndLockKey() throws {
    let defaultProfile = try ColimaProfileName(rawValue: "default")
    let colimaProfile = try ColimaProfileName(rawValue: "colima")
    let custom = try ColimaProfileName(rawValue: "worker")
    let prefixed = try ColimaProfileName(rawValue: "colima-worker")
    #expect(defaultProfile.argument == "colima")
    #expect(defaultProfile.key == colimaProfile.key)
    #expect(custom.argument == "colima-worker")
    #expect(custom.key == prefixed.key)
    #expect(throws: ColimaAdapterError.invalidProfile) {
      try ColimaProfileName(rawValue: "bad profile")
    }
  }

  @Test func missingColimaIsNotInstalled() async throws {
    let (context, service) = try colimaContext(toolPath: "auto")
    let adapter = try ColimaAdapter(
      executor: ColimaFakeExecutor(outputs: []), locator: try ToolLocator(searchDirectories: []))
    let evidence = await adapter.probe(service: service, context: context)
    #expect(evidence.tool == .value(.missing))
    #expect(
      StateReducer.reduce(kind: .colima, evidence: evidence, now: Date()).status == .notInstalled)
  }

  @Test func discoverCreatesIndependentProfileDefinitions() async throws {
    let list =
      "{\"name\":\"colima\",\"status\":\"Running\"}\n{\"name\":\"colima-work\",\"status\":\"Stopped\"}"
    let executor = ColimaFakeExecutor(outputs: [processOutput(list)])
    let (context, _) = try colimaContext()
    let adapter = try ColimaAdapter(executor: executor)
    let services = try await adapter.discover(context: context)
    #expect(services.map(\.id) == ["colima", "colima-work"])
    #expect(services[1].name == "Colima (work)")
  }

  @Test func discoverNonzeroCommandFailsClosed() async throws {
    let executor = ColimaFakeExecutor(outputs: [processOutput("", termination: .signaled(1))])
    let (context, _) = try colimaContext()
    let adapter = try ColimaAdapter(executor: executor)
    await #expect(throws: ColimaAdapterError.commandFailed) {
      try await adapter.discover(context: context)
    }
  }

  @Test func differentProfilesCanProgressWithoutSharingALock() async throws {
    let executor = OverlapExecutor()
    let adapter = try ColimaAdapter(executor: executor)
    let (context, firstService) = try colimaContext(profile: "colima")
    let secondService = ServiceDefinition(
      id: "colima-work", name: "Colima (work)", config: .colima(.init(profile: "colima-work")))
    async let first = adapter.perform(.start, on: firstService, context: context)
    async let second = adapter.perform(.start, on: secondService, context: context)
    _ = await (first, second)
    #expect(await executor.maximumActive > 1)
  }

  @Test func zeroExitDoesNotClaimRunningWhenProbeRemainsStopped() async throws {
    let list = "[{\"name\":\"colima\",\"status\":\"Stopped\"}]"
    let executor = ColimaFakeExecutor(outputs: [processOutput(""), processOutput(list)])
    let (context, service) = try colimaContext()
    let adapter = try ColimaAdapter(executor: executor)
    let outcome = await adapter.perform(.start, on: service, context: context)
    #expect(outcome == .failed(.contradictoryEvidence))
    let commands = await executor.commands
    #expect(commands.last?.arguments == ["list", "--json"])
  }

  @Test func runningProfileRequiresStatusDetails() async throws {
    let list = "[{\"name\":\"colima\",\"status\":\"Running\"}]"
    let detail =
      "{\"display_name\":\"default\",\"driver\":\"qemu\",\"arch\":\"aarch64\",\"runtime\":\"docker\",\"mount_type\":\"sshfs\",\"kubernetes\":false,\"cpu\":4,\"memory\":8,\"disk\":60}"
    let executor = ColimaFakeExecutor(outputs: [processOutput(list), processOutput(detail)])
    let (context, service) = try colimaContext()
    let adapter = try ColimaAdapter(executor: executor)
    let evidence = await adapter.probe(service: service, context: context)
    #expect(evidence.colima == .value(.running))
    let commands = await executor.commands
    #expect(
      commands.map(\.arguments) == [
        ["list", "--json"], ["status", "--profile", "colima", "--json"],
      ])
  }

  @Test func timeoutReturnsTimedOutAndStillReprobes() async throws {
    let list = "[{\"name\":\"colima\",\"status\":\"Stopped\"}]"
    let executor = ColimaFakeExecutor(outputs: [
      processOutput("", termination: .timedOut), processOutput(list),
    ])
    let (context, service) = try colimaContext()
    let adapter = try ColimaAdapter(executor: executor)
    let outcome = await adapter.perform(.start, on: service, context: context)
    #expect(outcome == .failed(.timedOut))
    #expect(await executor.commands.count == 2)
  }

  @Test func malformedStatusMakesRunningProbeUnknown() async throws {
    let list = "[{\"name\":\"colima\",\"status\":\"Running\"}]"
    let executor = ColimaFakeExecutor(outputs: [
      processOutput(list), processOutput("{\"display_name\":\"default\"}"),
    ])
    let (context, service) = try colimaContext()
    let adapter = try ColimaAdapter(executor: executor)
    let evidence = await adapter.probe(service: service, context: context)
    #expect(evidence.colima == .unavailable(.malformedOutput))
  }

  @Test func malformedListProducesUnknownProbe() async throws {
    let executor = ColimaFakeExecutor(outputs: [processOutput("not-json")])
    let (context, service) = try colimaContext()
    let adapter = try ColimaAdapter(executor: executor)
    let evidence = await adapter.probe(service: service, context: context)
    #expect(evidence.colima == .unavailable(.malformedOutput))
  }

  @Test func completeEmptyListAllowsFirstDefaultStart() async throws {
    #expect(try ColimaListParser.parse(Data()).isEmpty)
    #expect(try ColimaListParser.parse(Data("[]".utf8)).isEmpty)
    let executor = ColimaFakeExecutor(outputs: [processOutput(""), processOutput("[]")])
    let (context, service) = try colimaContext()
    let adapter = try ColimaAdapter(executor: executor)
    #expect(try await adapter.discover(context: context).isEmpty)
    let evidence = await adapter.probe(service: service, context: context)
    #expect(evidence.colima == .value(.stopped))
  }

  @Test func invalidEncodingAndBlankNonemptyListFailClosed() throws {
    for data in [Data([0xFF]), Data(" \n\t".utf8), Data("[".utf8)] {
      #expect(throws: ColimaAdapterError.malformedList) {
        try ColimaListParser.parse(data)
      }
    }
  }

  @Test func statusRejectsNullAndWrongTypesForEveryRequiredField() throws {
    let complete: [String: Any] = [
      "display_name": "default", "driver": "QEMU", "arch": "aarch64", "runtime": "docker",
      "mount_type": "virtiofs", "kubernetes": false, "cpu": 4, "memory": 8_589_934_592,
      "disk": 64_424_509_440,
    ]
    try ColimaStatusParser.validate(JSONSerialization.data(withJSONObject: complete))
    let invalidFields: [Any] = [NSNull(), ["unexpected": "object"]]
    for key in complete.keys {
      for invalid in invalidFields {
        var malformed = complete
        malformed[key] = invalid
        #expect(throws: ColimaAdapterError.malformedStatus) {
          try ColimaStatusParser.validate(JSONSerialization.data(withJSONObject: malformed))
        }
      }
    }
    let invalidResources: [Any] = [true, -1, 0.5, "4"]
    for key in ["cpu", "memory", "disk"] {
      for invalid in invalidResources {
        var malformed = complete
        malformed[key] = invalid
        #expect(throws: ColimaAdapterError.malformedStatus) {
          try ColimaStatusParser.validate(JSONSerialization.data(withJSONObject: malformed))
        }
      }
    }
  }

  @Test func incompleteListOrStatusCannotEstablishState() async throws {
    let list = "{\"name\":\"colima\",\"status\":\"Running\"}"
    let complete =
      "{\"display_name\":\"default\",\"driver\":\"qemu\",\"arch\":\"aarch64\",\"runtime\":\"docker\",\"mount_type\":\"sshfs\",\"kubernetes\":false,\"cpu\":4,\"memory\":8,\"disk\":60}"
    for partialList in [true, false] {
      for flag in 0..<3 {
        let partial = ProcessOutput(
          termination: .exited(0), stdout: Data((partialList ? "" : complete).utf8),
          stderr: Data(), truncated: flag == 0, cleanupPending: flag == 1,
          outputIncomplete: flag == 2)
        let executor = ColimaFakeExecutor(
          outputs: partialList ? [partial] : [processOutput(list), partial])
        let (context, service) = try colimaContext()
        let adapter = try ColimaAdapter(executor: executor)
        let evidence = await adapter.probe(service: service, context: context)
        #expect(evidence.colima == .unavailable(.malformedOutput))
      }
    }
  }

  @Test func pendingCommandCleanupFailsEvenWhenReprobeRuns() async throws {
    let pending = ProcessOutput(
      termination: .exited(0), stdout: Data(), stderr: Data(), truncated: false,
      cleanupPending: true)
    let executor = ColimaFakeExecutor(outputs: [pending, processOutput("")])
    let (context, service) = try colimaContext()
    let adapter = try ColimaAdapter(executor: executor)
    #expect(await adapter.perform(.start, on: service, context: context) == .failed(.queryFailed))
    #expect(await executor.commands.count == 2)
  }
}
