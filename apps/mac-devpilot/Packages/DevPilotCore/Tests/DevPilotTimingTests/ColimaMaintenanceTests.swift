import Foundation
import Testing

@testable import DevPilotCore

private let stoppedList = "{\"name\":\"colima\",\"status\":\"Stopped\"}"
private let runningList = "{\"name\":\"colima\",\"status\":\"Running\"}"
private let runningDetail =
  "{\"display_name\":\"default\",\"driver\":\"QEMU\",\"arch\":\"aarch64\",\"runtime\":\"docker\",\"mount_type\":\"virtiofs\",\"kubernetes\":false,\"cpu\":4,\"memory\":8589934592,\"disk\":64424509440}"

private func maintenanceOutput(
  _ text: String, termination: ProcessTermination = .exited(0)
) -> ProcessOutput {
  ProcessOutput(
    termination: termination, stdout: Data(text.utf8), stderr: Data(), truncated: false)
}

private struct MaintenanceClock: DomainClock {
  func now() -> Date { Date(timeIntervalSince1970: 1_700_000_000) }
}

private actor MaintenanceExecutor: ProcessExecuting {
  private var outputs: [ProcessOutput]
  private let startDelay: Duration
  private(set) var commands: [CommandSpec] = []

  init(_ outputs: [ProcessOutput], startDelay: Duration = .zero) {
    self.outputs = outputs
    self.startDelay = startDelay
  }

  func execute(_ command: CommandSpec) async throws -> ProcessOutput {
    commands.append(command)
    guard !outputs.isEmpty else { throw ProcessExecutionError.ioFailed }
    let output = outputs.removeFirst()
    if ["start", "stop"].contains(command.arguments.first ?? ""), startDelay > .zero {
      try await Task.sleep(for: startDelay)
    }
    return output
  }
}

private func maintenance(_ executor: MaintenanceExecutor) throws -> ColimaMaintenance {
  try ColimaMaintenance(
    executor: executor, locator: ToolLocator(searchDirectories: []), clock: MaintenanceClock(),
    colimaOverride: URL(fileURLWithPath: "/usr/bin/true"))
}

@Suite("Colima maintenance")
struct ColimaMaintenanceTests {
  @Test func refreshIsReadOnlyAndKeepsTheProbeTime() async throws {
    let executor = MaintenanceExecutor([maintenanceOutput(stoppedList)])
    let service = try maintenance(executor)
    let status = await service.refresh()
    #expect(status.status == .stopped)
    #expect(status.checkedAt == MaintenanceClock().now())
    #expect(status.error == nil)
    #expect(await executor.commands.map(\.arguments) == [["list", "--json"]])
  }

  @Test func missingToolIsNotInstalledAndCannotStart() async throws {
    let executor = MaintenanceExecutor([])
    let service = try ColimaMaintenance(
      executor: executor, locator: ToolLocator(searchDirectories: []))
    let status = await service.refresh()
    #expect(status.status == .notInstalled)
    #expect(status.error == .missingTool)
    #expect(await service.start() == .failed(.missingTool))
    #expect(await executor.commands.isEmpty)
  }

  @Test func refreshRunningRequiresSuccessfulDetails() async throws {
    let executor = MaintenanceExecutor([
      maintenanceOutput(runningList), maintenanceOutput(runningDetail),
    ])
    let service = try maintenance(executor)
    #expect(await service.refresh().status == .running)
    #expect(
      await executor.commands.map(\.arguments) == [
        ["list", "--json"], ["status", "--profile", "colima", "--json"],
      ])
  }

  @Test func alreadyRunningStartDoesNotInvokeStartAgain() async throws {
    let executor = MaintenanceExecutor([
      maintenanceOutput(runningList), maintenanceOutput(runningDetail),
    ])
    let service = try maintenance(executor)
    #expect(await service.start() == .succeeded(exitCode: nil))
    #expect(await executor.commands.count == 2)
    #expect(await executor.commands.allSatisfy { $0.arguments.first != "start" })
  }

  @Test func stoppedAndUncreatedDefaultStartThenReprobe() async throws {
    for list in [stoppedList, "", "[]"] {
      let executor = MaintenanceExecutor([
        maintenanceOutput(list), maintenanceOutput(""), maintenanceOutput(runningList),
        maintenanceOutput(runningDetail),
      ])
      let service = try maintenance(executor)
      #expect(await service.start() == .succeeded(exitCode: 0))
      let commands = await executor.commands
      #expect(
        commands.map(\.arguments) == [
          ["list", "--json"], ["start", "--profile", "colima"], ["list", "--json"],
          ["status", "--profile", "colima", "--json"],
        ])
      #expect(commands.allSatisfy { $0.executableURL == URL(fileURLWithPath: "/usr/bin/true") })
      #expect(commands.allSatisfy { $0.timeout <= .seconds(120) })
    }
  }

  @Test func malformedOrFailedPreflightNeverStarts() async throws {
    let cases: [(ProcessOutput, DomainError)] = [
      (maintenanceOutput("not-json"), .malformedOutput),
      (maintenanceOutput("", termination: .exited(1)), .queryFailed),
      (maintenanceOutput("", termination: .timedOut), .timedOut),
      (maintenanceOutput("", termination: .cancelled), .cancelled),
      (maintenanceOutput("{\"name\":\"colima\",\"status\":\"unexpected\"}"), .malformedOutput),
    ]
    for (output, error) in cases {
      let executor = MaintenanceExecutor([output, output])
      let service = try maintenance(executor)
      let status = await service.refresh()
      #expect(status.status == .unknown)
      #expect(status.error == error)
      #expect(await service.start() == .failed(error))
      #expect(await executor.commands.allSatisfy { $0.arguments == ["list", "--json"] })
    }
  }

  @Test func transitionsAndBrokenStateCannotStart() async throws {
    for state in ["Starting", "Stopping", "Broken"] {
      let executor = MaintenanceExecutor([
        maintenanceOutput("{\"name\":\"colima\",\"status\":\"\(state)\"}")
      ])
      let service = try maintenance(executor)
      #expect(await service.start() == .failed(.unsupportedAction))
      #expect(await executor.commands.count == 1)
    }
  }

  @Test func exitZeroWithoutRunningEvidenceDoesNotSucceed() async throws {
    let executor = MaintenanceExecutor([
      maintenanceOutput(stoppedList), maintenanceOutput(""), maintenanceOutput(stoppedList),
    ])
    let service = try maintenance(executor)
    #expect(await service.start() == .failed(.contradictoryEvidence))
    #expect(await executor.commands.count == 3)
  }

  @Test func timeoutPreservesFailureAndReprobes() async throws {
    let executor = MaintenanceExecutor([
      maintenanceOutput(stoppedList), maintenanceOutput("", termination: .timedOut),
      maintenanceOutput(stoppedList),
    ])
    let service = try maintenance(executor)
    #expect(await service.start() == .failed(.timedOut))
    #expect(await executor.commands.last?.arguments == ["list", "--json"])
  }

  @Test func concurrentStartsShareOnePreflightAndCommand() async throws {
    let executor = MaintenanceExecutor(
      [
        maintenanceOutput(stoppedList), maintenanceOutput(""), maintenanceOutput(runningList),
        maintenanceOutput(runningDetail),
      ], startDelay: .milliseconds(200))
    let service = try maintenance(executor)
    async let first = service.start()
    async let second = service.start()
    async let third = service.start()
    let outcomes = await [first, second, third]
    #expect(outcomes == Array(repeating: .succeeded(exitCode: 0), count: 3))
    #expect(await executor.commands.filter { $0.arguments.first == "start" }.count == 1)
    #expect(await executor.commands.count == 4)
  }

  @Test func runningStopUsesStructuredCommandAndRequiresStoppedReprobe() async throws {
    let executor = MaintenanceExecutor([
      maintenanceOutput(runningList), maintenanceOutput(runningDetail), maintenanceOutput(""),
      maintenanceOutput(stoppedList),
    ])
    let service = try maintenance(executor)
    #expect(await service.stop() == .succeeded(exitCode: 0))
    #expect(
      await executor.commands.map(\.arguments) == [
        ["list", "--json"], ["status", "--profile", "colima", "--json"],
        ["stop", "--profile", "colima"], ["list", "--json"],
      ])
  }

  @Test func alreadyStoppedStopDoesNotExecuteStop() async throws {
    let executor = MaintenanceExecutor([maintenanceOutput(stoppedList)])
    let service = try maintenance(executor)
    #expect(await service.stop() == .succeeded(exitCode: nil))
    #expect(await executor.commands.map(\.arguments) == [["list", "--json"]])
  }

  @Test func unknownStopPreflightNeverExecutesStop() async throws {
    let executor = MaintenanceExecutor([maintenanceOutput("", termination: .timedOut)])
    let service = try maintenance(executor)
    #expect(await service.stop() == .failed(.timedOut))
    #expect(await executor.commands.map(\.arguments) == [["list", "--json"]])
  }

  @Test func stopExitZeroWithStillRunningProbeFails() async throws {
    let executor = MaintenanceExecutor([
      maintenanceOutput(runningList), maintenanceOutput(runningDetail), maintenanceOutput(""),
      maintenanceOutput(runningList), maintenanceOutput(runningDetail),
    ])
    let service = try maintenance(executor)
    #expect(await service.stop() == .failed(.contradictoryEvidence))
  }

  @Test func concurrentStopIsJoinedAndConflictingStartRejected() async throws {
    let executor = MaintenanceExecutor(
      [
        maintenanceOutput(runningList), maintenanceOutput(runningDetail), maintenanceOutput(""),
        maintenanceOutput(stoppedList),
      ], startDelay: .milliseconds(100))
    let service = try maintenance(executor)
    let first = Task { await service.stop() }
    while await executor.commands.filter({ $0.arguments.first == "stop" }).isEmpty {
      await Task.yield()
    }
    async let second = service.stop()
    #expect(await service.start() == .failed(.unsupportedAction))
    #expect(await first.value == .succeeded(exitCode: 0))
    #expect(await second == .succeeded(exitCode: 0))
    #expect(await executor.commands.filter { $0.arguments.first == "stop" }.count == 1)
  }

}
