import CryptoKit
import Darwin
import Foundation

/// Generic managed services use a private tmux socket. Imported configuration is
/// inert: the composition root must obtain local execution trust before start.
/// This controller independently binds each operation to its current snapshot.
public actor ManagedTmuxController {
  private let tmuxURL: URL
  private let runnerURL: URL
  private let runnerStamp: ManagedExecutableStamp
  private let executor: any ProcessExecuting
  private let inventory: any PortInventoryProviding
  private let environment: [String: String]
  private let socketName: String
  private let store: ManagedOwnershipStore
  private let journal: OperationJournal
  private var current: ConfigSnapshot?
  private var generation: UInt64 = 0
  private var busy = Set<String>()
  private var brokers: [UUID: LaunchAuthorizationBroker] = [:]
  private var confirmations: [UUID: PendingStop] = [:]

  public init(
    tmuxURL: URL, runnerURL: URL, stateDirectory: URL,
    inventory: any PortInventoryProviding, environment: [String: String],
    socketName: String = "devpilot-managed", snapshot: ConfigSnapshot? = nil
  ) throws {
    guard Self.safeOperand(tmuxURL.path), Self.safeOperand(runnerURL.path),
      (1...80).contains(socketName.utf8.count),
      socketName.utf8.allSatisfy({
        $0 == 45 || $0 == 95 || (48...57).contains($0) || (65...90).contains($0)
          || (97...122).contains($0)
      })
    else { throw ManagedServiceError.invalidConfiguration }
    self.tmuxURL = try ToolLocator.executable(at: tmuxURL)
    self.runnerURL = try ToolLocator.executable(at: runnerURL)
    runnerStamp = try .read(self.runnerURL)
    self.inventory = inventory
    self.environment = environment
    self.socketName = socketName
    try CommandPolicy.validateEnvironment(environment)
    executor = ProcessExecutor(
      policy: try CommandPolicy(allowedExecutableURLs: [tmuxURL]),
      baseEnvironment: environment)
    store = try ManagedOwnershipStore(directory: stateDirectory)
    journal = try OperationJournal(
      directory: stateDirectory.appendingPathComponent("audit", isDirectory: true))
    current = snapshot
  }

  public func updateConfiguration(_ snapshot: ConfigSnapshot) async {
    guard current?.digest != snapshot.digest else { return }
    current = snapshot
    generation &+= 1
    confirmations.removeAll()
    for broker in brokers.values { try? await broker.updateConfigDigest(snapshot.digest) }
  }

  public func invalidateConfiguration() async {
    current = nil
    generation &+= 1
    confirmations.removeAll()
    for broker in brokers.values { await broker.close() }
  }

  public func cancelStop(_ confirmation: ManagedServiceStopConfirmation) {
    confirmations.removeValue(forKey: confirmation.id)
  }

  public func start(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> ManagedServiceResult
  {
    guard !busy.contains(service.id) else { return failure(.busy) }
    busy.insert(service.id)
    defer { busy.remove(service.id) }
    let revision = generation
    let operationID = UUID()
    var submitted = false
    do {
      let config = try configuration(service, snapshot: snapshot, revision: revision)
      let plan = try ManagedLaunchPlan.make(
        service: service, environment: environment, toolPaths: snapshot.configuration.toolPaths)
      try plan.validate()
      try runnerStamp.validate()
      let existingServer = try await serverForStart(sessionName: config.tmuxSession)
      try await requireFreePorts(config.expectedPorts)
      _ = try configuration(service, snapshot: snapshot, revision: revision)
      let listener = try ManagedSocketListener(requestID: operationID)
      // Multiple fixed Runner arguments keep tmux in direct-exec mode. No configured
      // executable, argument, environment or arbitrary path enters its parser.
      let created = try await tmux(
        [
          "new-session", "-d", "-P", "-F", DshPaneSnapshot.format,
          "-s", config.tmuxSession, runnerURL.path, "--managed-launch",
          operationID.uuidString.lowercased(), "--socket", listener.path,
        ], creating: true)
      try requireSuccess(created)
      let pane = try DshPaneSnapshot.parse(created.stdout, expectedName: config.tmuxSession)
      guard pane.safeLayout, !pane.dead else { throw ManagedServiceError.unsafeSession }
      let connection = try await managedIO { try listener.accept() }
      let peer = try await managedIO { try connection.peer() }
      guard peer.pid == pane.panePID, peer.executable == runnerURL else {
        throw ManagedServiceError.unauthorizedPeer
      }
      try runnerStamp.validate()
      _ = try configuration(service, snapshot: snapshot, revision: revision)
      let broker = LaunchAuthorizationBroker(
        appInstanceID: UUID(), configDigest: snapshot.digest,
        identityProvider: ManagedIdentityProvider())
      brokers[operationID] = broker
      defer { brokers.removeValue(forKey: operationID) }
      let authorization = try await broker.issue(
        operationID: operationID, serviceID: service.id,
        peer: peer.identity, lifetime: 15)
      let envelope = ManagedLaunchEnvelope(
        requestID: operationID,
        configuration: snapshot.configuration, serviceID: service.id, authorization: authorization,
        plan: plan, baseEnvironment: environment)
      try await managedIO { try connection.send(envelope) }
      let ready = try await managedIO { try connection.receive(ManagedHandshake.self) }
      guard ready.requestID == operationID, ready.phase == "ready" else {
        throw ManagedServiceError.invalidRequest
      }
      _ = try configuration(service, snapshot: snapshot, revision: revision)
      try await broker.consume(authorization, peer: peer.identity, configDigest: snapshot.digest)
      try await requireFreePorts(config.expectedPorts)
      let freshPane = try await session(named: config.tmuxSession)
      guard freshPane == pane, try connection.peer() == peer else {
        throw ManagedServiceError.identityChanged
      }
      let server = try ManagedProcessStamp.read(pane.serverPID)
      guard server.executable == tmuxURL, peer.parent == server.pid,
        existingServer.map({ $0 == server }) ?? true
      else {
        throw ManagedServiceError.unauthorizedPeer
      }
      var record = ManagedOwnershipRecord(
        serviceID: service.id,
        executionDigest: try executionDigest(service, snapshot: snapshot), socketName: socketName,
        sessionName: config.tmuxSession, sessionID: pane.sessionID, windowID: pane.windowID,
        paneID: pane.paneID, created: pane.created, server: server, runner: peer,
        runtime: plan.runtime, directory: plan.directory, active: nil)
      try store.save(record)
      try await audit(
        service.id, operationID: operationID, action: .start, stage: .policy, succeeded: true)
      _ = try configuration(service, snapshot: snapshot, revision: revision)
      try plan.validate()
      try runnerStamp.validate()
      guard try connection.peer() == peer, Date() < authorization.expiresAt else {
        throw ManagedServiceError.identityChanged
      }
      try connection.sendImmediate(ManagedHandshake(requestID: operationID, phase: "execute"))
      submitted = true
      // Exec retains the birth stamp but changes the executable. Persist only an
      // observed native runtime, never a predicted PID/executable combination.
      let deadline = ContinuousClock.now.advanced(by: .seconds(3))
      while ContinuousClock.now < deadline {
        if let active = try? ManagedProcessStamp.read(peer.pid), active.sameBirth(peer),
          active.executable == plan.runtime.url, active.directory == plan.directory
        {
          record.active = active
          try store.save(record)
          let observation = await waitForStartup(
            service: service, snapshot: snapshot, configuration: config)
          try await audit(
            service.id, operationID: operationID, action: .start, stage: .probe,
            succeeded: observation.state == .running)
          return ManagedServiceResult(
            submitted: true, observation: observation, error: observation.error)
        }
        try await Task.sleep(for: .milliseconds(50))
      }
      throw ManagedServiceError.identityChanged
    } catch {
      let reason = Self.reason(error)
      try? await audit(
        service.id, operationID: operationID, action: .start, stage: .process, succeeded: false)
      return ManagedServiceResult(
        submitted: submitted,
        observation: .init(state: .unknown, error: reason), error: reason)
    }
  }

  public func probe(service: ServiceDefinition) async -> ManagedServiceObservation {
    guard let snapshot = current else {
      return .init(state: .unknown, error: .configurationChanged)
    }
    return await observe(service: service, snapshot: snapshot)
  }

  private func waitForStartup(
    service: ServiceDefinition, snapshot: ConfigSnapshot,
    configuration: TmuxProcessConfiguration
  ) async -> ManagedServiceObservation {
    let deadline = ContinuousClock.now.advanced(
      by: .seconds(configuration.health.startupTimeoutSeconds))
    var last = ManagedServiceObservation(state: .starting, owned: true)
    while ContinuousClock.now < deadline {
      if Task.isCancelled {
        return .init(
          state: last.state, owned: last.owned, error: .cancelled, processID: last.processID,
          http: last.http)
      }
      last = await observe(service: service, snapshot: snapshot)
      if last.state == .running { return last }
      if !last.owned {
        return .init(
          state: last.state, owned: false, error: last.error ?? .queryFailed,
          processID: last.processID, conflictingPorts: last.conflictingPorts,
          listenerPIDs: last.listenerPIDs, http: last.http)
      }
      let remaining = ContinuousClock.now.duration(to: deadline)
      if remaining <= .zero { break }
      try? await Task.sleep(
        for: min(.seconds(configuration.health.probeIntervalSeconds), remaining))
    }
    return .init(
      state: last.state, owned: last.owned, error: .healthTimedOut,
      processID: last.processID, conflictingPorts: last.conflictingPorts,
      listenerPIDs: last.listenerPIDs, http: last.http)
  }

  private func observe(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> ManagedServiceObservation
  {
    do {
      guard case .tmuxProcess(let config) = service.config else {
        throw ManagedServiceError.invalidConfiguration
      }
      let pane = try await session(named: config.tmuxSession)
      let scan = try await sockets()
      let expected = Set(config.expectedPorts.compactMap(UInt16.init(exactly:)))
      guard let pane else {
        let conflicts = scan.filter { expected.contains($0.port) }
        return .init(
          state: conflicts.isEmpty ? .stopped : .portConflict,
          conflictingPorts: Array(Set(conflicts.map(\.port))).sorted(),
          listenerPIDs: Array(Set(conflicts.map(\.pid))).sorted())
      }
      guard let record = try store.load(serviceID: service.id),
        record.socketName == socketName, record.matches(pane),
        record.executionDigest == (try executionDigest(service, snapshot: snapshot))
      else { return .init(state: .external, error: .externalSession) }
      let root = try verifiedRoot(record, pane: pane)
      let members = try group(root: root)
      let memberIDs = Set(members.map(\.pid))
      let relevant = scan.filter { expected.contains($0.port) }
      guard relevant.allSatisfy({ memberIDs.contains($0.pid) && $0.uid == getuid() }) else {
        let conflicts = relevant.filter { !memberIDs.contains($0.pid) || $0.uid != getuid() }
        return .init(
          state: .portConflict, owned: true, error: .portConflict, processID: root.pid,
          conflictingPorts: Array(Set(conflicts.map(\.port))).sorted(),
          listenerPIDs: Array(Set(conflicts.map(\.pid))).sorted())
      }
      guard Set(relevant.map(\.port)) == expected else {
        return .init(state: .starting, owned: true, processID: root.pid)
      }
      let response = await LoopbackHTTPProbe().probe(url: config.health.url)
      let healthy =
        response.statusCode.map { status in
          config.health.allowedStatusRanges.contains { range in
            let values = range.split(separator: "-").compactMap { Int($0) }
            return values.count == 2 && values[0] <= status && status <= values[1]
          }
        } ?? false
      // Health is only considered after ownership/listener proof and identity is
      // re-read after the asynchronous request before publishing Running.
      let afterHealth = try await sockets().filter { expected.contains($0.port) }
      guard Set(afterHealth) == Set(relevant), try group(root: root) == members,
        try ManagedProcessStamp.read(root.pid) == root
      else {
        throw ManagedServiceError.identityChanged
      }
      return .init(
        state: healthy ? .running : .unhealthy, owned: true, processID: root.pid, http: response)
    } catch {
      return .init(state: .unknown, error: Self.reason(error))
    }
  }

  /// Includes records orphaned by configuration removal/disable. This evidence
  /// only prevents general PID termination; it cannot authorize service Stop.
  public func protectedFootprints() async throws -> [ManagedServiceFootprint] {
    let records = try store.allRecords()
    var verified: [(ManagedOwnershipRecord, ManagedProcessStamp, [ManagedProcessStamp])] = []
    for record in records {
      let birth: NativeProcessReader.BSDStamp
      do { birth = try NativeProcessReader.bsdInfo(record.runner.pid) } catch ProcessDetailsIssue
        .exited
      {
        guard try Self.protectionGroupMembers(record.runner.group).isEmpty else {
          throw ManagedServiceError.identityChanged
        }
        continue
      }
      guard birth.seconds == record.runner.seconds,
        birth.microseconds == record.runner.microseconds,
        birth.uid == record.runner.uid
      else {
        guard try Self.protectionGroupMembers(record.runner.group).isEmpty else {
          throw ManagedServiceError.identityChanged
        }
        continue
      }
      let root = try ManagedProcessStamp.read(record.runner.pid)
      guard root.sameBirth(record.runner), root.executable == record.runtime.url,
        root.directory == record.directory, root.group == record.runner.group
      else {
        throw ManagedServiceError.identityChanged
      }
      let members = try group(root: root, requireTerminal: false)
      verified.append((record, root, members))
    }
    if verified.isEmpty { return [] }
    let observed = try await sockets()
    return try verified.map { record, root, members in
      guard try ManagedProcessStamp.read(root.pid) == root,
        try group(root: root, requireTerminal: false) == members
      else {
        throw ManagedServiceError.identityChanged
      }
      let ids = Set(members.map(\.pid))
      return ManagedServiceFootprint(
        serviceID: record.serviceID, root: root.identity,
        processes: members.map(\.identity), sockets: observed.filter { ids.contains($0.pid) })
    }
  }

  private static func protectionGroupMembers(_ group: Int32) throws -> [Int32] {
    guard group > 1 else { throw ManagedServiceError.identityChanged }
    var pids = [Int32](repeating: 0, count: 257)
    errno = 0
    let bytes = pids.withUnsafeMutableBytes {
      proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), $0.baseAddress, Int32($0.count))
    }
    guard bytes >= 0, bytes % Int32(MemoryLayout<Int32>.size) == 0,
      bytes < pids.count * MemoryLayout<Int32>.size,
      bytes > 0 || errno == 0 || errno == ESRCH
    else { throw ManagedServiceError.queryFailed }
    return Array(pids.prefix(Int(bytes) / MemoryLayout<Int32>.size)).sorted()
  }

  /// Read-only association evidence for Ports; this never creates a stop token.
  public func footprint(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> ManagedServiceFootprint
  {
    let revision = generation
    _ = try configuration(service, snapshot: snapshot, revision: revision)
    let proof = try await stopProof(service: service, snapshot: snapshot)
    _ = try configuration(service, snapshot: snapshot, revision: revision)
    return ManagedServiceFootprint(
      serviceID: service.id, root: proof.root.identity,
      processes: proof.members.map(\.identity), sockets: Array(proof.sockets))
  }

  public func prepareStop(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> ManagedServiceStopConfirmation
  {
    confirmations = confirmations.filter { ContinuousClock.now < $0.value.deadline }
    guard !busy.contains(service.id), confirmations.count < 64 else {
      throw ManagedServiceError.busy
    }
    let revision = generation
    _ = try configuration(service, snapshot: snapshot, revision: revision)
    let proof = try await stopProof(service: service, snapshot: snapshot)
    _ = try configuration(service, snapshot: snapshot, revision: revision)
    let confirmation = ManagedServiceStopConfirmation(
      id: UUID(), serviceID: service.id,
      processID: proof.root.pid, ports: Array(Set(proof.sockets.map(\.port))).sorted(),
      expiresAt: Date().addingTimeInterval(30))
    confirmations[confirmation.id] = PendingStop(
      confirmation: confirmation, proof: proof,
      digest: snapshot.digest, revision: revision, deadline: .now.advanced(by: .seconds(30)))
    return confirmation
  }

  public func stop(
    _ confirmation: ManagedServiceStopConfirmation, service: ServiceDefinition,
    snapshot: ConfigSnapshot
  ) async -> ManagedServiceResult {
    guard let pending = confirmations.removeValue(forKey: confirmation.id),
      pending.confirmation == confirmation, confirmation.serviceID == service.id,
      !busy.contains(service.id)
    else { return failure(.invalidRequest) }
    busy.insert(service.id)
    defer { busy.remove(service.id) }
    var submitted = false
    do {
      try check(pending, service: service, snapshot: snapshot)
      guard try await stopProof(service: service, snapshot: snapshot) == pending.proof else {
        throw ManagedServiceError.identityChanged
      }
      try await audit(
        service.id, operationID: confirmation.id, action: .stop, stage: .policy, succeeded: true,
        proof: pending.proof)
      // Audit can suspend. Renew the entire proof, including all visible sockets,
      // after that boundary and immediately before the single terminal interrupt.
      guard try await stopProof(service: service, snapshot: snapshot) == pending.proof else {
        throw ManagedServiceError.identityChanged
      }
      try check(pending, service: service, snapshot: snapshot)
      let output = try await tmux(["send-keys", "-t", pending.proof.pane.paneID, "C-c"])
      submitted = true
      try requireSuccess(output)
      let deadline = ContinuousClock.now.advanced(by: .seconds(5))
      while ContinuousClock.now < deadline {
        let observation = await probe(service: service)
        if observation.state == .stopped {
          try await audit(
            service.id, operationID: confirmation.id, action: .stop, stage: .process,
            succeeded: true, proof: pending.proof)
          return ManagedServiceResult(submitted: true, observation: observation, error: nil)
        }
        try await Task.sleep(for: .milliseconds(150))
      }
      try await audit(
        service.id, operationID: confirmation.id, action: .stop, stage: .process, succeeded: false,
        proof: pending.proof)
      return ManagedServiceResult(
        submitted: true,
        observation: .init(state: .stopping, owned: true, processID: confirmation.processID),
        error: nil)
    } catch {
      let reason = Self.reason(error)
      try? await audit(
        service.id, operationID: confirmation.id, action: .stop, stage: .process, succeeded: false,
        proof: pending.proof)
      return ManagedServiceResult(
        submitted: submitted,
        observation: .init(state: .unknown, error: reason), error: reason)
    }
  }

  private struct StopProof: Equatable, Sendable {
    let pane: DshPaneSnapshot
    let root: ManagedProcessStamp
    let server: ManagedProcessStamp
    let members: [ManagedProcessStamp]
    let sockets: Set<PortSocketObservation>
  }
  private struct PendingStop: Sendable {
    let confirmation: ManagedServiceStopConfirmation
    let proof: StopProof
    let digest: ConfigurationDigest
    let revision: UInt64
    let deadline: ContinuousClock.Instant
  }

  private func configuration(
    _ service: ServiceDefinition, snapshot: ConfigSnapshot, revision: UInt64
  ) throws
    -> TmuxProcessConfiguration
  {
    try Task.checkCancellation()
    guard current?.digest == snapshot.digest, generation == revision,
      snapshot.configuration.services.contains(service), service.enabled,
      case .tmuxProcess(let config) = service.config
    else { throw ManagedServiceError.configurationChanged }
    return config
  }
  private func executionDigest(_ service: ServiceDefinition, snapshot: ConfigSnapshot) throws
    -> String
  {
    try ServiceExecutionDigest.make(service: service, toolPaths: snapshot.configuration.toolPaths)
      .rawValue
  }
  private func check(_ pending: PendingStop, service: ServiceDefinition, snapshot: ConfigSnapshot)
    throws
  {
    _ = try configuration(service, snapshot: snapshot, revision: pending.revision)
    guard pending.digest == snapshot.digest, ContinuousClock.now < pending.deadline,
      Date() < pending.confirmation.expiresAt
    else { throw ManagedServiceError.expired }
  }
  private func verifiedRoot(_ record: ManagedOwnershipRecord, pane: DshPaneSnapshot) throws
    -> ManagedProcessStamp
  {
    guard record.matches(pane), record.socketName == socketName else {
      throw ManagedServiceError.identityChanged
    }
    let server = try ManagedProcessStamp.read(pane.serverPID)
    guard server == record.server else { throw ManagedServiceError.identityChanged }
    try record.runtime.validate()
    let root = try ManagedProcessStamp.read(pane.panePID)
    guard root.sameBirth(record.runner), root.executable == record.runtime.url,
      root.directory == record.directory, root.parent == record.server.pid,
      root.group == root.pid, root.foreground == root.group, root.terminal != UInt32.max,
      record.active.map({ $0 == root }) ?? true
    else { throw ManagedServiceError.identityChanged }
    // A crash after commit but before observation leaves a pending record. Recover
    // only the exact original birth plus the approved observed runtime and pane.
    if record.active == nil {
      var recovered = record
      recovered.active = root
      try store.save(recovered)
    }
    return root
  }
  private func group(root: ManagedProcessStamp, requireTerminal: Bool = true) throws
    -> [ManagedProcessStamp]
  {
    let pids = try NativeProcessInspector().members(of: root.group)
    let members = try pids.map(ManagedProcessStamp.read)
    let byPID = Dictionary(uniqueKeysWithValues: members.map { ($0.pid, $0) })
    guard byPID[root.pid] == root else { throw ManagedServiceError.identityChanged }
    for member in members {
      guard member.group == root.group,
        !requireTerminal || (member.foreground == root.group && member.terminal == root.terminal)
      else {
        throw ManagedServiceError.unsafeSession
      }
      var ancestor = member
      var seen = Set<Int32>()
      while ancestor.pid != root.pid {
        guard seen.insert(ancestor.pid).inserted, let parent = byPID[ancestor.parent] else {
          throw ManagedServiceError.unsafeSession
        }
        ancestor = parent
      }
    }
    return members.sorted { $0.pid < $1.pid }
  }
  private func stopProof(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> StopProof
  {
    guard case .tmuxProcess(let config) = service.config,
      let record = try store.load(serviceID: service.id),
      record.executionDigest == (try executionDigest(service, snapshot: snapshot)),
      let pane = try await session(named: config.tmuxSession)
    else { throw ManagedServiceError.externalSession }
    let root = try verifiedRoot(record, pane: pane)
    let members = try group(root: root)
    let all = try await sockets()
    let ids = Set(members.map(\.pid))
    let expected = Set(config.expectedPorts.compactMap(UInt16.init(exactly:)))
    guard
      all.filter({ expected.contains($0.port) }).allSatisfy({
        ids.contains($0.pid) && $0.uid == getuid()
      })
    else {
      throw ManagedServiceError.portConflict
    }
    let affected = Set(all.filter { ids.contains($0.pid) })
    guard affected.allSatisfy({ $0.uid == getuid() }), try group(root: root) == members,
      try await session(named: config.tmuxSession) == pane,
      try ManagedProcessStamp.read(record.server.pid) == record.server
    else { throw ManagedServiceError.identityChanged }
    return StopProof(
      pane: pane, root: root, server: record.server, members: members, sockets: affected)
  }
  private func sockets() async throws -> [PortSocketObservation] {
    let scan = await inventory.freshSnapshot(scope: .allVisible)
    guard !scan.isStale, scan.result.scope == .allVisible, scan.result.isReady else {
      throw ManagedServiceError.queryFailed
    }
    return scan.result.sockets
  }
  private func requireFreePorts(_ ports: [Int]) async throws {
    let expected = Set(ports.compactMap(UInt16.init(exactly:)))
    let listeners = try await sockets()
    guard !listeners.contains(where: { expected.contains($0.port) }) else {
      throw ManagedServiceError.portConflict
    }
  }
  private func serverForStart(sessionName: String) async throws -> ManagedProcessStamp? {
    let output = try await tmux(["list-sessions", "-F", "#{session_id}|#{session_name}"])
    if output.termination == .exited(1), output.stdout.isEmpty,
      output.stderr != Data("no sessions\n".utf8), missingServer(output.stderr)
    {
      return nil
    }
    try requireSuccess(output)
    let sessions = try TmuxSessionListParser.parse(output.stdout)
    guard !sessions.contains(where: { $0.sessionName == sessionName }), let first = sessions.first,
      let pane = try await session(named: first.sessionName)
    else {
      throw ManagedServiceError.externalSession
    }
    let server = try ManagedProcessStamp.read(pane.serverPID)
    guard server.executable == tmuxURL,
      try store.allRecords().contains(where: { $0.socketName == socketName && $0.server == server })
    else {
      throw ManagedServiceError.externalSession
    }
    return server
  }

  private func session(named name: String) async throws -> DshPaneSnapshot? {
    let listing = try await listSessions()
    guard let session = listing.first(where: { $0.sessionName == name }) else { return nil }
    let output = try await tmux([
      "list-panes", "-s", "-t", session.sessionID, "-F", DshPaneSnapshot.format,
    ])
    if output.termination == .exited(1), output.stdout.isEmpty,
      output.stderr == Data("can't find session: \(session.sessionID)\n".utf8)
        || missingServer(output.stderr)
    {
      guard
        try await listSessions().allSatisfy({
          $0.sessionID != session.sessionID && $0.sessionName != name
        })
      else {
        throw ManagedServiceError.identityChanged
      }
      return nil
    }
    try requireSuccess(output)
    let pane = try DshPaneSnapshot.parse(output.stdout, expectedName: name)
    guard pane.sessionID == session.sessionID else { throw ManagedServiceError.identityChanged }
    return pane
  }
  private func listSessions() async throws -> [TmuxSessionIdentity] {
    let output = try await tmux(["list-sessions", "-F", "#{session_id}|#{session_name}"])
    if output.termination == .exited(1), output.stdout.isEmpty, missingServer(output.stderr) {
      return []
    }
    try requireSuccess(output)
    return try TmuxSessionListParser.parse(output.stdout)
  }
  private func tmux(_ arguments: [String], creating: Bool = false) async throws -> ProcessOutput {
    let output = try await executor.execute(
      CommandSpec(
        executableURL: tmuxURL,
        arguments: ["-f", "/dev/null", "-L", socketName] + (creating ? [] : ["-N"]) + arguments,
        workingDirectoryURL: URL(fileURLWithPath: "/"), timeout: .seconds(3), outputLimit: 65_536))
    guard !output.truncated, !output.outputIncomplete, !output.cleanupPending else {
      throw ManagedServiceError.queryFailed
    }
    return output
  }
  private func requireSuccess(_ output: ProcessOutput) throws {
    guard output.termination == .exited(0), output.stderr.isEmpty else {
      throw ManagedServiceError.queryFailed
    }
  }
  private func missingServer(_ data: Data) -> Bool {
    guard data.count <= 2_048, let text = String(data: data, encoding: .utf8) else { return false }
    if text == "no sessions\n" { return true }
    for (prefix, suffix) in [
      ("no server running on ", "\n"),
      ("error connecting to ", " (No such file or directory)\n"),
    ] {
      if text.hasPrefix(prefix), text.hasSuffix(suffix) {
        let path = text.dropFirst(prefix.count).dropLast(suffix.count)
        if path.hasPrefix("/"), path.hasSuffix("/\(socketName)"),
          !path.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        {
          return true
        }
      }
    }
    return false
  }
  private func audit(
    _ serviceID: String, operationID: UUID, action: ServiceAction,
    stage: DiagnosticStage, succeeded: Bool, proof: StopProof? = nil
  ) async throws {
    do {
      // These diagnostics are generated only from typed OS proof, never captured
      // stdout/argv/env. Persist the confirmed identity and full affected ports.
      let details: String
      if let proof {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let fingerprint = try encoder.encode(proof.members)
        let digest = SHA256.hash(data: fingerprint).map { String(format: "%02x", $0) }.joined()
        details =
          "pid=\(proof.root.pid) birth=\(proof.root.seconds).\(proof.root.microseconds) "
          + "ports=\(Set(proof.sockets.map(\.port)).sorted()) identity=\(digest)"
      } else {
        details = ""
      }
      try await journal.append(
        OperationDiagnosticEvent(
          operationID: operationID, serviceID: serviceID,
          action: action, stage: stage, timestamp: Date(),
          outcome: succeeded ? .succeeded : .failed,
          exitCode: nil, stdout: details, stderr: "", truncated: false, outputIncomplete: false,
          cleanupPending: false))
    } catch { throw ManagedServiceError.auditFailed }
  }
  private func failure(_ error: ManagedServiceError) -> ManagedServiceResult {
    .init(submitted: false, observation: .init(state: .unknown, error: error), error: error)
  }
  private static func reason(_ error: any Error) -> ManagedServiceError {
    (error as? ManagedServiceError) ?? (error is CancellationError ? .cancelled : .queryFailed)
  }
  private static func safeOperand(_ path: String) -> Bool {
    path.hasPrefix("/") && !path.contains(";") && !path.contains("\n") && !path.contains("\r")
      && !path.contains("${") && !path.utf8.contains(0)
  }
}
