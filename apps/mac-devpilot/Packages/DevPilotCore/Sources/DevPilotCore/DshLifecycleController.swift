import CryptoKit
import Darwin
import Foundation

struct DshLifecycleOptions: Sendable {
  var socketName = "default"
  var sessionName = "dshweb"
  var port: UInt16 = 3080
  var tmuxURL: URL?
  var pnpmURL: URL?
  var nodeURL: URL?
  var startTimeout: Duration = .seconds(60)
  var stopTimeout: Duration = .seconds(20)
  var pollInterval: Duration = .milliseconds(250)
}

/// A finite, known-service template. This does not enable the generic Runner or claim ownership.
public actor DshLifecycleController: DshLifecycleManaging, DshAssociationVerifying {
  private let executor: any ProcessExecuting
  private let locator: ToolLocator
  private let environment: [String: String]
  private let clock: any DomainClock
  private let inspector: any DshProcessInspecting
  private let options: DshLifecycleOptions
  private let userID: UInt32
  private let inventory: (any PortInventoryProviding)?
  private var lifecycleRevision = UUID()
  private var activeStart: (UUID, DshLaunchConfiguration, Task<DshOperationResult, Never>)?
  private var busy = false
  private var pending: StopProof?
  private(set) var lastStartFailureDiagnostic: DshStartFailureDiagnostic?

  public init(
    executor: any ProcessExecuting, locator: ToolLocator,
    environment: [String: String], clock: any DomainClock = SystemDomainClock(),
    inventory: (any PortInventoryProviding)? = nil
  ) {
    self.init(
      executor: executor, locator: locator, environment: environment, clock: clock,
      inspector: NativeProcessInspector(), options: DshLifecycleOptions(), userID: getuid(),
      inventory: inventory)
  }

  init(
    executor: any ProcessExecuting, locator: ToolLocator, environment: [String: String],
    clock: any DomainClock = SystemDomainClock(), inspector: any DshProcessInspecting,
    options: DshLifecycleOptions, userID: UInt32 = getuid(),
    inventory: (any PortInventoryProviding)? = nil
  ) {
    self.executor = executor
    self.locator = locator
    self.environment = environment
    self.clock = clock
    self.inspector = inspector
    self.options = options
    self.userID = userID
    if let inventory {
      self.inventory = inventory
    } else if let scanner = try? LsofListenerScanner(executor: executor, clock: clock) {
      self.inventory = PortInventoryService(scanner: scanner, clock: clock)
    } else {
      self.inventory = nil
    }
  }

  public func verifyAssociation(configuration: DshLaunchConfiguration) async throws
    -> DshVerifiedAssociation
  {
    guard !busy, activeStart == nil else { throw DshLifecycleError.busy }
    let revision = lifecycleRevision
    let tools = try locateTools()
    let directory = try validateDirectory(configuration)
    let snapshot = try await verifiedSnapshot(
      directory: directory, tools: tools, allowExternalPnpmRoot: true)
    try Task.checkCancellation()
    guard revision == lifecycleRevision, !busy, activeStart == nil else {
      throw DshLifecycleError.busy
    }
    // Deliberately never reads or replaces pending: refresh cannot consume a user's Stop proof.
    let affectedProcesses = snapshot.processes.filter { $0.pid != snapshot.server.pid }
    let affectedIdentities = Dictionary(
      uniqueKeysWithValues: affectedProcesses.map { record in
        (
          record.pid,
          NativeIdentityStamp(
            pid: record.pid, realUID: record.uid, effectiveUID: record.uid,
            startSeconds: record.startSeconds, startMicroseconds: record.startMicroseconds,
            executableURL: record.executable
          ).identity(workingDirectoryURL: record.workingDirectory)
        )
      })
    return DshVerifiedAssociation(
      sessionName: options.sessionName, workingDirectory: directory, sockets: snapshot.sockets,
      signature: try associationSignature(snapshot, configuration: configuration),
      affectedPIDs: Set(snapshot.groupMembers + snapshot.processes.map(\.pid))
        .subtracting([snapshot.server.pid]), affectedIdentities: affectedIdentities)
  }

  public func start(configuration: DshLaunchConfiguration) async -> DshOperationResult {
    if let activeStart {
      guard activeStart.1 == configuration else { return .failed(.busy) }
      return await activeStart.2.value
    }
    guard !busy else { return .failed(.busy) }
    lifecycleRevision = UUID()
    let id = UUID()
    pending = nil
    let task = Task { await self.performStart(configuration) }
    activeStart = (id, configuration, task)
    let result = await task.value
    if activeStart?.0 == id { activeStart = nil }
    return result
  }

  public func prepareStop(configuration: DshLaunchConfiguration) async throws -> DshStopConfirmation
  {
    guard !busy, activeStart == nil else { throw DshLifecycleError.busy }
    lifecycleRevision = UUID()
    busy = true
    pending = nil
    defer { busy = false }
    let tools = try locateTools()
    let directory = try validateDirectory(configuration)
    let snapshot = try await verifiedSnapshot(
      directory: directory, tools: tools, allowExternalPnpmRoot: true)
    let confirmation = DshStopConfirmation(
      sessionName: options.sessionName, workingDirectory: directory.path,
      listenerPIDs: snapshot.listeners, expiresAt: clock.now().addingTimeInterval(30))
    pending = StopProof(
      confirmation: confirmation, configuration: configuration, snapshot: snapshot)
    return confirmation
  }

  public func stop(
    _ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration
  ) async -> DshOperationResult {
    await performStop(confirmation, configuration: configuration, beforeSubmit: nil).result
  }

  public func stopForPorts(
    _ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration,
    beforeSubmit: @escaping @Sendable () async throws -> Void
  ) async -> DshStopSubmissionResult {
    await performStop(confirmation, configuration: configuration, beforeSubmit: beforeSubmit)
  }

  private func performStop(
    _ confirmation: DshStopConfirmation, configuration: DshLaunchConfiguration,
    beforeSubmit: (@Sendable () async throws -> Void)?
  ) async -> DshStopSubmissionResult {
    guard !busy, activeStart == nil else {
      return DshStopSubmissionResult(result: .failed(.busy), didSubmit: false)
    }
    guard let proof = pending, proof.confirmation == confirmation,
      clock.now() < confirmation.expiresAt
    else {
      pending = nil
      return DshStopSubmissionResult(result: .failed(.confirmationExpired), didSubmit: false)
    }
    lifecycleRevision = UUID()
    // Consume before the first await: cancellation, failure and replay cannot reuse this proof.
    pending = nil
    guard proof.configuration == configuration else {
      return DshStopSubmissionResult(result: .failed(.identityChanged), didSubmit: false)
    }
    busy = true
    defer { busy = false }
    var didSubmit = false
    do {
      let tools = try locateTools()
      let directory = try validateDirectory(configuration)
      let fresh = try await verifiedSnapshot(
        directory: directory, tools: tools, allowExternalPnpmRoot: true)
      guard fresh == proof.snapshot, clock.now() < confirmation.expiresAt else {
        throw DshLifecycleError.identityChanged
      }
      if let beforeSubmit {
        // The inner terminal query is the final expensive await. Ports policy,
        // configuration, expiry and explicit cancellation must be checked after it.
        try await beforeSubmit()
        // The guard itself suspended. Re-read native terminal identities and
        // group membership synchronously before handing C-c to the executor.
        for record in fresh.processes {
          guard try inspector.record(for: record.pid) == record else {
            throw DshLifecycleError.identityChanged
          }
        }
        guard let root = fresh.processes.first(where: { $0.pid == fresh.pane.panePID }),
          try inspector.record(for: fresh.server.pid) == fresh.server,
          try inspector.members(of: root.foregroundGroup) == fresh.groupMembers,
          clock.now() < confirmation.expiresAt
        else { throw DshLifecycleError.identityChanged }
        if let externalRoot = fresh.externalRoot {
          guard try externalPnpmRootProof(root.executable) == externalRoot else {
            throw DshLifecycleError.identityChanged
          }
        }
        guard clock.now() < confirmation.expiresAt else {
          throw DshLifecycleError.confirmationExpired
        }
      }
      try Task.checkCancellation()
      // This means submitted, not successfully delivered. A throwing executor
      // may have started the command, so it must not be reported as zero action.
      didSubmit = true
      let output = try await executeTmux(
        tools, ["send-keys", "-t", fresh.pane.paneID, "C-c"])
      try requireSuccess(output)
      return DshStopSubmissionResult(
        result: try await waitForStop(snapshot: fresh, tools: tools), didSubmit: true)
    } catch {
      return DshStopSubmissionResult(
        result: .failed(Self.lifecycleError(error)), didSubmit: didSubmit)
    }
  }

  private func performStart(_ configuration: DshLaunchConfiguration) async -> DshOperationResult {
    lastStartFailureDiagnostic = nil
    do {
      let tools = try locateTools()
      let directory = try validateDirectory(configuration)
      try validateLaunchFiles(directory)
      if try await querySession(tools) != nil { return .failed(.sessionAlreadyExists) }
      guard try await listenerPIDs().isEmpty else { return .failed(.portInUse) }
      let command = try launchCommand(
        configuration: configuration, directory: directory, tools: tools)
      try Task.checkCancellation()
      let output = try await executor.execute(command)
      try requireSuccess(output)
      let created = try DshPaneSnapshot.parse(output.stdout, expectedName: options.sessionName)
      guard created.safeLayout, !created.dead else { throw DshLifecycleError.startFailed }
      let deadline = ContinuousClock.now.advanced(by: options.startTimeout)
      let server = try inspector.record(for: created.serverPID)
      guard server.uid == userID, server.executable == tools.tmux.executableURL else {
        throw DshLifecycleError.unsafeSession
      }
      let root = try await readStartRootRecord(
        pid: created.panePID, server: server, pane: created, deadline: deadline)
      guard root.uid == userID, root.parentPID == server.pid else {
        throw DshLifecycleError.unsafeSession
      }
      // Exec may change the root executable during launch, but not its birth identity.
      let anchor = StartAnchor(pane: created, server: server, root: root)
      repeat {
        try Task.checkCancellation()
        try await validateStartAnchor(anchor, tools: tools, deadline: deadline)
        if !(try await listenerPIDs()).isEmpty {
          do {
            let verified = try await verifiedSnapshot(
              directory: directory, tools: tools, startAnchor: anchor)
            let observedRoot = try inspector.recordForStart(for: created.panePID)
            guard
              anchor.matches(
                pane: verified.pane, server: verified.server, root: observedRoot)
            else {
              recordStartFailure(
                stage: "performStart.postVerifyAnchorMismatch", error: .identityChanged,
                expectedPane: anchor.pane, observedPane: verified.pane,
                expectedServer: anchor.server, observedServer: verified.server,
                expectedProcess: anchor.root, observedProcess: observedRoot)
              throw DshLifecycleError.identityChanged
            }
            try await validateStartAnchor(anchor, tools: tools, deadline: deadline)
            guard ContinuousClock.now < deadline else { return .failed(.timedOut) }
            return .succeeded
          } catch StartReadinessError.observationChanged {
            // Discard the entire candidate. Only a later complete proof can succeed.
            try await validateStartAnchor(anchor, tools: tools, deadline: deadline)
          } catch is DshTransientProcessTransition {
            // A same-birth execve/terminal transition occurred mid-read; discard and re-verify.
            try await validateStartAnchor(anchor, tools: tools, deadline: deadline)
          }
        }
        try await Task.sleep(for: options.pollInterval)
      } while ContinuousClock.now < deadline
      return .failed(.timedOut)
    } catch {
      let failure = Self.lifecycleError(error)
      if lastStartFailureDiagnostic == nil {
        lastStartFailureDiagnostic = DshStartFailureDiagnostic(
          stage: "performStart", error: failure, detail: "error=\(failure.rawValue)")
      }
      return .failed(failure)
    }
  }

  private func readStartRootRecord(
    pid: Int32, server: DshProcessRecord, pane: DshPaneSnapshot,
    deadline: ContinuousClock.Instant
  ) async throws -> DshProcessRecord {
    while true {
      try Task.checkCancellation()
      do {
        return try inspector.recordForStart(for: pid)
      } catch let transition as DshTransientProcessTransition {
        let currentServer = try inspector.record(for: server.pid)
        guard currentServer == server,
          transition.pid == pid, transition.uid == userID, transition.parentPID == server.pid
        else {
          recordStartFailure(
            stage: "readStartRootRecord.transitionMismatch(\(transition.reason))",
            error: .identityChanged,
            expectedPane: pane, observedPane: pane,
            expectedServer: server, observedServer: currentServer,
            note: "transition=\(Self.describeTransition(transition))")
          throw DshLifecycleError.identityChanged
        }
        guard ContinuousClock.now < deadline else {
          recordStartFailure(
            stage: "readStartRootRecord.timedOut(\(transition.reason))",
            error: .timedOut,
            expectedPane: pane, observedPane: pane,
            expectedServer: server, observedServer: currentServer,
            note: "transition=\(Self.describeTransition(transition))")
          throw DshLifecycleError.timedOut
        }
        try await Task.sleep(for: min(options.pollInterval, .milliseconds(10)))
      }
    }
  }

  private func validateStartAnchor(
    _ anchor: StartAnchor, tools: LifecycleTools, deadline: ContinuousClock.Instant
  ) async throws {
    while true {
      try Task.checkCancellation()
      guard let pane = try await querySession(tools) else {
        recordStartFailure(
          stage: "validateStartAnchor.missingPane", error: .identityChanged,
          expectedPane: anchor.pane, observedPane: nil,
          expectedServer: anchor.server, observedServer: nil,
          expectedProcess: anchor.root, observedProcess: nil)
        throw DshLifecycleError.identityChanged
      }
      let server = try inspector.record(for: anchor.server.pid)
      do {
        let root = try inspector.recordForStart(for: anchor.root.pid)
        guard anchor.matches(pane: pane, server: server, root: root) else {
          recordStartFailure(
            stage: "validateStartAnchor.mismatch", error: .identityChanged,
            expectedPane: anchor.pane, observedPane: pane,
            expectedServer: anchor.server, observedServer: server,
            expectedProcess: anchor.root, observedProcess: root)
          throw DshLifecycleError.identityChanged
        }
        return
      } catch let transition as DshTransientProcessTransition {
        guard pane.samePane(as: anchor.pane), pane.safeLayout, !pane.dead,
          server == anchor.server,
          transition.pid == anchor.root.pid,
          transition.parentPID == anchor.root.parentPID,
          transition.uid == anchor.root.uid,
          transition.startSeconds == anchor.root.startSeconds,
          transition.startMicroseconds == anchor.root.startMicroseconds
        else {
          recordStartFailure(
            stage: "validateStartAnchor.transitionMismatch(\(transition.reason))",
            error: .identityChanged,
            expectedPane: anchor.pane, observedPane: pane,
            expectedServer: anchor.server, observedServer: server,
            expectedProcess: anchor.root, observedProcess: nil,
            note: "transition=\(Self.describeTransition(transition))")
          throw DshLifecycleError.identityChanged
        }
        guard ContinuousClock.now < deadline else {
          recordStartFailure(
            stage: "validateStartAnchor.timedOut(\(transition.reason))",
            error: .timedOut,
            expectedPane: anchor.pane, observedPane: pane,
            expectedServer: anchor.server, observedServer: server,
            expectedProcess: anchor.root, observedProcess: nil,
            note: "transition=\(Self.describeTransition(transition))")
          throw DshLifecycleError.timedOut
        }
        try await Task.sleep(for: min(options.pollInterval, .milliseconds(10)))
      }
    }
  }

  private func waitForStop(snapshot: SessionProof, tools: LifecycleTools) async throws
    -> DshOperationResult
  {
    let deadline = ContinuousClock.now.advanced(by: options.stopTimeout)
    repeat {
      try Task.checkCancellation()
      let session = try await querySession(tools)
      let listeners = try await listenerPIDs()
      if session == nil, listeners.isEmpty { return .succeeded }
      if let session {
        guard session.samePane(as: snapshot.pane), session.safeLayout,
          try inspector.record(for: session.serverPID) == snapshot.server
        else { throw DshLifecycleError.identityChanged }
        if session.dead, listeners.isEmpty {
          // remain-on-exit can retain a dead pane. Recheck immediately before exact cleanup.
          guard try await querySession(tools) == session,
            try await listenerPIDs().isEmpty,
            try inspector.record(for: session.serverPID) == snapshot.server
          else { throw DshLifecycleError.identityChanged }
          try requireSuccess(
            try await executeTmux(tools, ["kill-session", "-t", session.sessionID]))
        }
      }
      try await Task.sleep(for: options.pollInterval)
    } while ContinuousClock.now < deadline
    return .failed(.stopIncomplete)
  }

  private func verifiedSnapshot(
    directory: URL, tools: LifecycleTools, allowExternalPnpmRoot: Bool = false,
    startAnchor: StartAnchor? = nil
  ) async throws -> SessionProof {
    do {
      guard let pane = try await querySession(tools) else { throw DshLifecycleError.notRunning }
      guard pane.safeLayout, !pane.dead else { throw DshLifecycleError.unsafeSession }
      let server = try inspector.record(for: pane.serverPID)
      let root = try readProcessRecord(for: pane.panePID, startAnchor: startAnchor)
      if let startAnchor, !startAnchor.matches(pane: pane, server: server, root: root) {
        recordStartFailure(
          stage: "verifiedSnapshot.anchorMismatch", error: .identityChanged,
          expectedPane: startAnchor.pane, observedPane: pane,
          expectedServer: startAnchor.server, observedServer: server,
          expectedProcess: startAnchor.root, observedProcess: root)
        throw DshLifecycleError.identityChanged
      }
      let externalRoot =
        !tools.rootExecutables.contains(root.executable) && allowExternalPnpmRoot
        ? try externalPnpmRootProof(root.executable) : nil
      guard server.uid == userID, server.executable == tools.tmux.executableURL,
        root.uid == userID, root.parentPID == server.pid,
        root.workingDirectory.path == directory.path,
        root.foregroundGroup > 1, root.terminal != UInt32.max,
        tools.rootExecutables.contains(root.executable) || externalRoot != nil
      else { throw DshLifecycleError.unsafeSession }
      let sockets = try await listenerSockets()
      let listeners = Set(sockets.map(\.pid)).sorted()
      guard !listeners.isEmpty, listeners.count <= 256 else {
        throw DshLifecycleError.unsafeSession
      }
      var records: [Int32: DshProcessRecord] = [root.pid: root]
      for pid in listeners {
        let listener = try ancestry(
          pid: pid, root: root, records: &records, startAnchor: startAnchor)
        guard listener.workingDirectory.path == directory.path,
          tools.runtimeExecutables.contains(listener.executable),
          listener.processGroup == root.foregroundGroup,
          listener.foregroundGroup == root.foregroundGroup, listener.terminal == root.terminal
        else { throw DshLifecycleError.unsafeSession }
      }
      for socket in sockets {
        guard let record = records[socket.pid], socket.uid == record.uid else {
          if let startAnchor {
            recordStartFailure(
              stage: "verifiedSnapshot.socketRecordMismatch", error: .identityChanged,
              expectedPane: startAnchor.pane, observedPane: pane,
              expectedServer: startAnchor.server, observedServer: server,
              expectedProcess: records[socket.pid], observedProcess: nil,
              note: "socketPID=\(socket.pid) socketUID=\(socket.uid)")
          }
          throw DshLifecycleError.identityChanged
        }
        guard let identity = socket.identity else { continue }
        let expectedStart = Date(
          timeIntervalSince1970: Double(record.startSeconds)
            + Double(record.startMicroseconds) / 1_000_000)
        guard identity.pid == record.pid, identity.uid == record.uid,
          identity.startedAt == expectedStart
        else {
          if let startAnchor {
            recordStartFailure(
              stage: "verifiedSnapshot.socketBirthMismatch", error: .identityChanged,
              expectedPane: startAnchor.pane, observedPane: pane,
              expectedServer: startAnchor.server, observedServer: server,
              expectedProcess: record, observedProcess: nil,
              note: "socketIdentityPID=\(identity.pid) uid=\(identity.uid)")
          }
          throw DshLifecycleError.identityChanged
        }
        let metadataMatches =
          identity.executableURL == record.executable
          && (identity.workingDirectoryURL == nil
            || identity.workingDirectoryURL?.path == record.workingDirectory.path)
        guard metadataMatches else {
          if startAnchor != nil { throw StartReadinessError.observationChanged }
          throw DshLifecycleError.identityChanged
        }
      }
      let groupMembers = try inspector.members(of: root.foregroundGroup)
      guard !groupMembers.isEmpty, Set(listeners).isSubset(of: Set(groupMembers)) else {
        throw DshLifecycleError.unsafeSession
      }
      for pid in groupMembers {
        let member = try ancestry(
          pid: pid, root: root, records: &records, startAnchor: startAnchor)
        guard member.processGroup == root.foregroundGroup,
          member.foregroundGroup == root.foregroundGroup, member.terminal == root.terminal
        else { throw DshLifecycleError.unsafeSession }
      }
      // Queries and OS reads are not atomic. Stop still requires exact equality.
      try recheckProcesses(records, root: root, listeners: listeners, startAnchor: startAnchor)
      let firstServerRecheck = try inspector.record(for: server.pid)
      guard firstServerRecheck == server else {
        if let startAnchor {
          recordStartFailure(
            stage: "verifiedSnapshot.serverRecheck1", error: .identityChanged,
            expectedPane: startAnchor.pane, observedPane: pane,
            expectedServer: server, observedServer: firstServerRecheck)
        }
        throw DshLifecycleError.identityChanged
      }
      try requireFinalObservation(
        try inspector.members(of: root.foregroundGroup) == groupMembers, startAnchor: startAnchor)
      let paneRecheck = try await querySession(tools)
      guard paneRecheck == pane else {
        if startAnchor != nil {
          recordStartFailure(
            stage: "verifiedSnapshot.paneRecheck", error: .identityChanged,
            expectedPane: pane, observedPane: paneRecheck,
            expectedServer: server, observedServer: firstServerRecheck)
        }
        throw DshLifecycleError.identityChanged
      }
      try requireFinalObservation(try await listenerSockets() == sockets, startAnchor: startAnchor)
      if let externalRoot {
        guard try externalPnpmRootProof(root.executable) == externalRoot else {
          throw DshLifecycleError.identityChanged
        }
      }
      try recheckProcesses(records, root: root, listeners: listeners, startAnchor: startAnchor)
      let secondServerRecheck = try inspector.record(for: server.pid)
      guard secondServerRecheck == server else {
        if let startAnchor {
          recordStartFailure(
            stage: "verifiedSnapshot.serverRecheck2", error: .identityChanged,
            expectedPane: startAnchor.pane, observedPane: paneRecheck,
            expectedServer: server, observedServer: secondServerRecheck)
        }
        throw DshLifecycleError.identityChanged
      }
      try requireFinalObservation(
        try inspector.members(of: root.foregroundGroup) == groupMembers, startAnchor: startAnchor)
      return SessionProof(
        pane: pane, server: server, processes: records.values.sorted { $0.pid < $1.pid },
        groupMembers: groupMembers, listeners: listeners, sockets: sockets,
        externalRoot: externalRoot
      )
    } catch is DshNativeInspectionFailure {
      throw DshLifecycleError.unsafeSession
    }
  }

  private func readProcessRecord(for pid: Int32, startAnchor: StartAnchor?) throws
    -> DshProcessRecord
  {
    if startAnchor != nil {
      return try inspector.recordForStart(for: pid)
    }
    return try inspector.record(for: pid)
  }

  private func recheckProcesses(
    _ records: [Int32: DshProcessRecord], root: DshProcessRecord, listeners: [Int32],
    startAnchor: StartAnchor?
  ) throws {
    for record in records.values {
      let fresh: DshProcessRecord
      do {
        fresh = try readProcessRecord(for: record.pid, startAnchor: startAnchor)
      } catch let failure as DshNativeInspectionFailure {
        if startAnchor != nil, record.pid != root.pid, !listeners.contains(record.pid),
          failure.kind != .permissionDenied, inspector.hasExited(record)
        {
          throw StartReadinessError.observationChanged
        }
        throw failure
      }
      guard fresh != record else { continue }
      if startAnchor != nil, Self.sameBirth(fresh, record) {
        throw StartReadinessError.observationChanged
      }
      if let startAnchor {
        recordStartFailure(
          stage: "recheckProcesses.identityMismatch", error: .identityChanged,
          expectedPane: startAnchor.pane, observedPane: nil,
          expectedServer: startAnchor.server, observedServer: nil,
          expectedProcess: record, observedProcess: fresh)
      }
      throw DshLifecycleError.identityChanged
    }
  }

  private func requireFinalObservation(_ unchanged: Bool, startAnchor: StartAnchor?) throws {
    guard !unchanged else { return }
    if startAnchor != nil { throw StartReadinessError.observationChanged }
    throw DshLifecycleError.identityChanged
  }

  private static func sameBirth(_ lhs: DshProcessRecord, _ rhs: DshProcessRecord) -> Bool {
    lhs.pid == rhs.pid && lhs.uid == rhs.uid && lhs.parentPID == rhs.parentPID
      && lhs.startSeconds == rhs.startSeconds && lhs.startMicroseconds == rhs.startMicroseconds
  }

  /// Compatibility for the user's existing standalone pnpm terminal. This grants
  /// no launch capability and is considered only after resolving an exact Stop target.
  private func externalPnpmRootProof(_ executable: URL) throws -> ExternalPnpmRootProof {
    guard let home = environment["HOME"], home.hasPrefix("/"),
      DshLaunchConfiguration.safeOperand(home),
      executable.path == executable.resolvingSymlinksInPath().standardizedFileURL.path
    else { throw DshLifecycleError.unsafeSession }
    let homeURL = URL(fileURLWithPath: home).resolvingSymlinksInPath().standardizedFileURL
    let roots = [".local/share/pnpm", "Library/pnpm"].map {
      homeURL.appendingPathComponent($0 + "/store/v11/links/@pnpm/exe").path + "/"
    }
    guard let prefix = roots.first(where: { executable.path.hasPrefix($0) }) else {
      throw DshLifecycleError.unsafeSession
    }
    let parts = executable.path.dropFirst(prefix.count).split(separator: "/").map(String.init)
    guard parts.count == 6,
      Array(parts.suffix(4)) == ["node_modules", "@pnpm", "exe", "pnpm"],
      parts[1].count == 64,
      parts[1].utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
    else { throw DshLifecycleError.unsafeSession }
    let version = parts[0].split(separator: ".", omittingEmptySubsequences: false)
    guard version.count == 3,
      version.allSatisfy({ value in UInt32(value).map { String($0) == value } ?? false }),
      version[0] != "0"
    else { throw DshLifecycleError.unsafeSession }
    let binary = try Self.readProofFile(executable, byteLimit: 4, executable: true)
    let nativeHeaders: Set<Data> = [
      Data([0xCE, 0xFA, 0xED, 0xFE]), Data([0xCF, 0xFA, 0xED, 0xFE]),
      Data([0xFE, 0xED, 0xFA, 0xCE]), Data([0xFE, 0xED, 0xFA, 0xCF]),
      Data([0xCA, 0xFE, 0xBA, 0xBE]), Data([0xBE, 0xBA, 0xFE, 0xCA]),
      Data([0xCA, 0xFE, 0xBA, 0xBF]), Data([0xBF, 0xBA, 0xFE, 0xCA]),
    ]
    guard nativeHeaders.contains(binary.data) else { throw DshLifecycleError.unsafeSession }
    let metadataURL = executable.deletingLastPathComponent().appendingPathComponent("package.json")
    let metadata = try Self.readProofFile(metadataURL, byteLimit: 65_536, executable: false)
    guard let package = try? JSONSerialization.jsonObject(with: metadata.data) as? [String: Any],
      package["name"] as? String == "@pnpm/exe", package["version"] as? String == parts[0]
    else { throw DshLifecycleError.unsafeSession }
    return ExternalPnpmRootProof(binary: binary.stamp, metadata: metadata.stamp)
  }

  private static func readProofFile(_ url: URL, byteLimit: Int, executable: Bool) throws
    -> (data: Data, stamp: ProofFileStamp)
  {
    let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard descriptor >= 0 else { throw DshLifecycleError.unsafeSession }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    defer { try? handle.close() }
    var before = stat()
    guard fstat(descriptor, &before) == 0, (before.st_mode & S_IFMT) == S_IFREG,
      before.st_size > 0,
      executable
        ? before.st_size >= 32 && FileManager.default.isExecutableFile(atPath: url.path)
        : before.st_size <= byteLimit
    else { throw DshLifecycleError.unsafeSession }
    guard let data = try? handle.read(upToCount: byteLimit) else {
      throw DshLifecycleError.unsafeSession
    }
    var after = stat()
    guard fstat(descriptor, &after) == 0, ProofFileStamp(before) == ProofFileStamp(after) else {
      throw DshLifecycleError.identityChanged
    }
    return (data, ProofFileStamp(after))
  }

  private func ancestry(
    pid: Int32, root: DshProcessRecord, records: inout [Int32: DshProcessRecord],
    startAnchor: StartAnchor?
  ) throws -> DshProcessRecord {
    var visited = Set<Int32>()
    var current = pid
    var first: DshProcessRecord?
    for _ in 0..<64 {
      guard current > 1, visited.insert(current).inserted else {
        throw DshLifecycleError.unsafeSession
      }
      let record = try readProcessRecord(for: current, startAnchor: startAnchor)
      guard record.uid == userID else { throw DshLifecycleError.unsafeSession }
      if let previous = records[current], previous != record {
        if startAnchor != nil, Self.sameBirth(previous, record) {
          throw StartReadinessError.observationChanged
        }
        if let startAnchor {
          recordStartFailure(
            stage: "ancestry.cachedMismatch", error: .identityChanged,
            expectedPane: startAnchor.pane, observedPane: nil,
            expectedServer: startAnchor.server, observedServer: nil,
            expectedProcess: previous, observedProcess: record)
        }
        throw DshLifecycleError.identityChanged
      }
      records[current] = record
      if first == nil { first = record }
      if current == root.pid {
        guard record == root, let first else {
          if startAnchor != nil, Self.sameBirth(record, root) {
            throw StartReadinessError.observationChanged
          }
          if let startAnchor {
            recordStartFailure(
              stage: "ancestry.rootMismatch", error: .identityChanged,
              expectedPane: startAnchor.pane, observedPane: nil,
              expectedServer: startAnchor.server, observedServer: nil,
              expectedProcess: root, observedProcess: record)
          }
          throw DshLifecycleError.identityChanged
        }
        return first
      }
      current = record.parentPID
    }
    throw DshLifecycleError.unsafeSession
  }

  private func querySession(_ tools: LifecycleTools) async throws -> DshPaneSnapshot? {
    let sessions = try await querySessions(tools)
    guard let session = sessions.first(where: { $0.sessionName == options.sessionName }) else {
      return nil
    }
    let panes = try await executeTmux(
      tools, ["list-panes", "-s", "-t", session.sessionID, "-F", DshPaneSnapshot.format])
    try requireComplete(panes)
    if panes.termination == .exited(1), panes.stdout.isEmpty,
      panes.stderr == Data("can't find session: \(session.sessionID)\n".utf8)
        || Self.knownMissingServer(panes.stderr, socket: options.socketName)
    {
      // A graceful exit can remove this session between the two queries. The
      // error alone is not absence: verify this same socket once more, refusing
      // a reused name or ID rather than adopting a replacement session.
      try Task.checkCancellation()
      let remaining = try await querySessions(tools)
      try Task.checkCancellation()
      guard
        remaining.allSatisfy({
          $0.sessionID != session.sessionID && $0.sessionName != options.sessionName
        })
      else { throw DshLifecycleError.identityChanged }
      return nil
    }
    try requireSuccess(panes)
    let pane = try DshPaneSnapshot.parse(panes.stdout, expectedName: options.sessionName)
    guard pane.sessionID == session.sessionID else { throw DshLifecycleError.identityChanged }
    return pane
  }

  private func querySessions(_ tools: LifecycleTools) async throws -> [TmuxSessionIdentity] {
    let listing = try await executor.execute(
      TmuxCommandBuilder.list(executable: tools.tmux.executableURL, socket: options.socketName))
    try requireComplete(listing)
    if listing.termination == .exited(1), listing.stdout.isEmpty,
      Self.knownMissingServer(listing.stderr, socket: options.socketName)
    {
      return []
    }
    try requireSuccess(listing)
    return try TmuxSessionListParser.parse(listing.stdout)
  }

  private func listenerPIDs() async throws -> [Int32] {
    let sockets = try await listenerSockets()
    return Set(sockets.map(\.pid)).sorted()
  }

  private func associationSignature(
    _ snapshot: SessionProof, configuration: DshLaunchConfiguration
  ) throws -> String {
    let pane = snapshot.pane
    var rows: [[String]] = [
      [
        options.socketName, String(options.port), configuration.workingDirectory.path,
        String(configuration.skipBuild),
      ],
      [
        String(pane.serverPID), pane.sessionID, pane.sessionName, String(pane.created),
        String(pane.attached), String(pane.windows), String(pane.grouped), pane.windowID,
        String(pane.linked), String(pane.linkedSessions), String(pane.panes), pane.paneID,
        String(pane.panePID), String(pane.dead), String(pane.inMode),
      ],
      Self.associationFields(snapshot.server),
      snapshot.groupMembers.map(String.init),
    ]
    rows += snapshot.processes.map(Self.associationFields)
    let sockets = snapshot.sockets.sorted {
      if $0.pid != $1.pid { return $0.pid < $1.pid }
      return $0.fileDescriptor < $1.fileDescriptor
    }
    for socket in sockets {
      var fields: [String] = [
        String(socket.pid), String(socket.uid), socket.processName, socket.fileDescriptor,
        socket.address, String(socket.port), socket.family.rawValue,
        socket.transportProtocol.rawValue, socket.tcpState.rawValue,
      ]
      let identity = socket.identity
      fields.append(identity.map { String($0.pid) } ?? "nil")
      fields.append(identity.map { String($0.uid) } ?? "nil")
      fields.append(
        identity.map { String($0.startedAt.timeIntervalSinceReferenceDate.bitPattern) } ?? "nil")
      fields.append(identity?.executableURL.absoluteString ?? "nil")
      fields.append(identity?.workingDirectoryURL?.absoluteString ?? "nil")
      rows.append(fields)
    }
    if let external = snapshot.externalRoot {
      rows += [external.binary.signatureFields, external.metadata.signatureFields]
    }
    let data = try JSONEncoder().encode(rows)
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private static func associationFields(_ process: DshProcessRecord) -> [String] {
    [
      String(process.pid), String(process.parentPID), String(process.uid),
      String(process.startSeconds), String(process.startMicroseconds),
      String(process.processGroup), String(process.foregroundGroup), String(process.terminal),
      process.executable.path, process.workingDirectory.path,
    ]
  }

  private func listenerSockets() async throws -> Set<PortSocketObservation> {
    guard let inventory else { throw DshLifecycleError.queryFailed }
    let snapshot = await inventory.snapshot(refresh: true, scope: .port(options.port))
    try Task.checkCancellation()
    guard !snapshot.isStale, snapshot.result.scope == .port(options.port),
      snapshot.result.isReady,
      snapshot.result.sockets.allSatisfy({ $0.port == options.port && $0.pid > 1 })
    else {
      if snapshot.result.issues.contains(.toolUnavailable) { throw DshLifecycleError.missingTool }
      if snapshot.result.issues.contains(.timedOut) { throw DshLifecycleError.timedOut }
      throw DshLifecycleError.queryFailed
    }
    return Set(snapshot.result.sockets)
  }

  private func executeTmux(_ tools: LifecycleTools, _ arguments: [String]) async throws
    -> ProcessOutput
  {
    try await executor.execute(
      CommandSpec(
        executableURL: tools.tmux.executableURL,
        arguments: ["-f", "/dev/null", "-L", options.socketName, "-N"] + arguments,
        workingDirectoryURL: URL(fileURLWithPath: "/"), timeout: .seconds(3), outputLimit: 65_536))
  }

  private func locateTools() throws -> LifecycleTools {
    guard (1...128).contains(options.sessionName.utf8.count),
      options.sessionName.utf8.allSatisfy({
        $0 == 45 || $0 == 95 || (48...57).contains($0)
          || (65...90).contains($0) || (97...122).contains($0)
      }),
      options.port != 0, options.startTimeout > .zero, options.startTimeout <= .seconds(120),
      options.stopTimeout > .zero, options.stopTimeout <= .seconds(20),
      options.pollInterval > .zero, options.pollInterval <= .seconds(1)
    else { throw DshLifecycleError.invalidConfiguration }
    do {
      let tmux = try locator.locate("tmux", override: options.tmuxURL)
      _ = try TmuxCommandBuilder.list(executable: tmux.executableURL, socket: options.socketName)
      let pnpm = try locator.locate("pnpm", override: options.pnpmURL)
      let node = try locator.locate("node", override: options.nodeURL)
      let env = try locator.locate("env", override: URL(fileURLWithPath: "/usr/bin/env"))
      guard env.executableURL == URL(fileURLWithPath: "/usr/bin/env") else {
        throw DshLifecycleError.missingTool
      }
      return try LifecycleTools(tmux: tmux, pnpm: pnpm, node: node)
    } catch let error as DshLifecycleError { throw error } catch {
      throw DshLifecycleError.missingTool
    }
  }

  private func validateDirectory(_ configuration: DshLaunchConfiguration) throws -> URL {
    let directory = configuration.workingDirectory.resolvingSymlinksInPath().standardizedFileURL
    guard DshLaunchConfiguration.safeOperand(directory.path),
      let values = try? directory.resourceValues(forKeys: [.isDirectoryKey]),
      values.isDirectory == true,
      FileManager.default.isReadableFile(atPath: directory.path),
      FileManager.default.isExecutableFile(atPath: directory.path)
    else { throw DshLifecycleError.missingWorkingDirectory }
    return directory
  }

  private func validateLaunchFiles(_ directory: URL) throws {
    let patch = directory.appendingPathComponent("tmp/fix-connection.patch.yml")
    let patchValues = try? patch.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard patchValues?.isRegularFile == true, patchValues?.isSymbolicLink != true,
      FileManager.default.isReadableFile(atPath: patch.path)
    else { throw DshLifecycleError.missingPatch }
    let package = directory.appendingPathComponent("package.json")
    let packageValues = try? package.resourceValues(
      forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
    guard packageValues?.isRegularFile == true, packageValues?.isSymbolicLink != true,
      let packageSize = packageValues?.fileSize, (1...1_048_576).contains(packageSize),
      let handle = try? FileHandle(forReadingFrom: package)
    else {
      throw DshLifecycleError.invalidConfiguration
    }
    defer { try? handle.close() }
    guard let data = try? handle.read(upToCount: 1_048_577), data.count <= 1_048_576,
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let scripts = object["scripts"] as? [String: Any],
      let script = scripts["dev:web"] as? String, !script.isEmpty
    else { throw DshLifecycleError.invalidConfiguration }
  }

  private func launchCommand(
    configuration: DshLaunchConfiguration, directory: URL, tools: LifecycleTools
  ) throws -> CommandSpec {
    let keys = ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG", "PATH"]
    var clean: [String: String] = [:]
    for key in keys {
      guard let value = environment[key], DshLaunchConfiguration.safeOperand(value) else {
        throw DshLifecycleError.invalidConfiguration
      }
      clean[key] = value
    }
    clean["npm_config_verify_deps_before_run"] = "false"
    clean["COREPACK_ENABLE_NETWORK"] = "0"
    clean["COREPACK_ENABLE_DOWNLOAD_PROMPT"] = "0"
    try CommandPolicy.validateEnvironment(clean)
    let arguments =
      ["run", "dev:web"] + (configuration.skipBuild ? ["--skip-build"] : [])
      + ["--", "--patch", directory.appendingPathComponent("tmp/fix-connection.patch.yml").path]
    let pnpmCommand = CommandSpec(
      executableURL: tools.pnpm.executableURL, arguments: arguments, workingDirectoryURL: directory)
    _ = try tools.nestedPolicy.validate(pnpmCommand)
    try tools.nestedPolicy.validateRuntime(for: pnpmCommand, environment: clean)
    _ = try tools.nestedPolicy.validate(
      CommandSpec(
        executableURL: tools.node.executableURL, arguments: [], workingDirectoryURL: directory))
    let environmentArguments = clean.keys.sorted().map { "\($0)=\(clean[$0]!)" }
    let dynamic =
      environmentArguments + [tools.pnpm.executableURL.path, directory.path] + arguments
    guard dynamic.allSatisfy(DshLaunchConfiguration.safeOperand) else {
      throw DshLifecycleError.invalidConfiguration
    }
    return CommandSpec(
      executableURL: tools.tmux.executableURL,
      arguments: [
        "-f", "/dev/null", "-L", options.socketName, "new-session", "-d", "-s",
        options.sessionName, "-c", directory.path, "-P", "-F", DshPaneSnapshot.format, "--",
        "/usr/bin/env", "-i",
      ] + environmentArguments + [tools.pnpm.executableURL.path] + arguments,
      workingDirectoryURL: directory, timeout: .seconds(10), outputLimit: 65_536)
  }

  private func requireComplete(_ output: ProcessOutput) throws {
    guard !output.truncated, !output.outputIncomplete, !output.cleanupPending else {
      throw DshLifecycleError.queryFailed
    }
    if output.termination == .timedOut { throw DshLifecycleError.timedOut }
    if output.termination == .cancelled { throw DshLifecycleError.cancelled }
  }

  private func requireSuccess(_ output: ProcessOutput) throws {
    try requireComplete(output)
    guard output.termination == .exited(0), output.stderr.isEmpty else {
      throw DshLifecycleError.queryFailed
    }
  }

  private static func lifecycleError(_ error: any Error) -> DshLifecycleError {
    if let error = error as? DshLifecycleError { return error }
    if error is DshTransientProcessTransition { return .identityChanged }
    if error is DshNativeInspectionFailure { return .unsafeSession }
    return error is CancellationError ? .cancelled : .queryFailed
  }

  private func recordStartFailure(
    stage: String, error: DshLifecycleError,
    expectedPane: DshPaneSnapshot? = nil, observedPane: DshPaneSnapshot? = nil,
    expectedServer: DshProcessRecord? = nil, observedServer: DshProcessRecord? = nil,
    expectedProcess: DshProcessRecord? = nil, observedProcess: DshProcessRecord? = nil,
    note: String? = nil
  ) {
    var parts: [String] = []
    if let expectedPane { parts.append("expectedPane=\(Self.describePane(expectedPane))") }
    if let observedPane {
      parts.append("observedPane=\(Self.describePane(observedPane))")
    } else if expectedPane != nil {
      parts.append("observedPane=nil")
    }
    if let expectedServer { parts.append("expectedServer=\(Self.describeProcess(expectedServer))") }
    if let observedServer {
      parts.append("observedServer=\(Self.describeProcess(observedServer))")
    } else if expectedServer != nil {
      parts.append("observedServer=nil")
    }
    if let expectedProcess {
      parts.append("expectedProcess=\(Self.describeProcess(expectedProcess))")
    }
    if let observedProcess {
      parts.append("observedProcess=\(Self.describeProcess(observedProcess))")
    } else if expectedProcess != nil {
      parts.append("observedProcess=nil")
    }
    if let note { parts.append(note) }
    lastStartFailureDiagnostic = DshStartFailureDiagnostic(
      stage: stage, error: error, detail: parts.joined(separator: " "))
  }

  private static func describePane(_ pane: DshPaneSnapshot) -> String {
    "{serverPID:\(pane.serverPID),session:\(pane.sessionID),pane:\(pane.paneID),panePID:\(pane.panePID),dead:\(pane.dead),safeLayout:\(pane.safeLayout)}"
  }

  private static func describeProcess(_ process: DshProcessRecord) -> String {
    "{pid:\(process.pid),ppid:\(process.parentPID),uid:\(process.uid),start:\(process.startSeconds).\(process.startMicroseconds),pgid:\(process.processGroup),fgid:\(process.foregroundGroup),tty:\(process.terminal),exec:\(process.executable.lastPathComponent)}"
  }

  private static func describeTransition(_ transition: DshTransientProcessTransition) -> String {
    "{pid:\(transition.pid),ppid:\(transition.parentPID),uid:\(transition.uid),start:\(transition.startSeconds).\(transition.startMicroseconds),reason:\(transition.reason)}"
  }

  private static func knownMissingServer(_ data: Data, socket: String) -> Bool {
    guard data.count <= 2_048, let text = String(data: data, encoding: .utf8) else { return false }
    if text == "no sessions\n" { return true }
    for (prefix, suffix) in [
      ("no server running on ", "\n"),
      ("error connecting to ", " (No such file or directory)\n"),
    ] {
      guard text.hasPrefix(prefix), text.hasSuffix(suffix) else { continue }
      let path = text.dropFirst(prefix.count).dropLast(suffix.count)
      if path.hasPrefix("/"), path.hasSuffix("/\(socket)"),
        !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
      {
        return true
      }
    }
    return false
  }

  private struct LifecycleTools: Sendable {
    let tmux: LocatedTool
    let pnpm: LocatedTool
    let node: LocatedTool
    let nestedPolicy: CommandPolicy
    let runtimeExecutables: Set<URL>
    let rootExecutables: Set<URL>

    init(tmux: LocatedTool, pnpm: LocatedTool, node: LocatedTool) throws {
      self.tmux = tmux
      self.pnpm = pnpm
      self.node = node
      nestedPolicy = try CommandPolicy(allowedExecutableURLs: [
        pnpm.executableURL, node.executableURL,
      ])
      runtimeExecutables = [pnpm.executableURL, node.executableURL]
      rootExecutables = runtimeExecutables.union(
        ["/bin/sh", "/bin/bash", "/bin/zsh"].map {
          URL(fileURLWithPath: $0).resolvingSymlinksInPath().standardizedFileURL
        })
    }
  }

  private enum StartReadinessError: Error { case observationChanged }

  private struct StartAnchor {
    let pane: DshPaneSnapshot
    let server: DshProcessRecord
    let root: DshProcessRecord

    func matches(pane: DshPaneSnapshot, server: DshProcessRecord, root: DshProcessRecord) -> Bool {
      pane.samePane(as: self.pane) && pane.safeLayout && !pane.dead
        && server == self.server && DshLifecycleController.sameBirth(root, self.root)
    }
  }

  private struct SessionProof: Equatable, Sendable {
    let pane: DshPaneSnapshot
    let server: DshProcessRecord
    let processes: [DshProcessRecord]
    let groupMembers: [Int32]
    let listeners: [Int32]
    let sockets: Set<PortSocketObservation>
    let externalRoot: ExternalPnpmRootProof?
  }

  private struct ExternalPnpmRootProof: Equatable, Sendable {
    let binary: ProofFileStamp
    let metadata: ProofFileStamp
  }

  private struct ProofFileStamp: Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let mode: UInt16
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    var signatureFields: [String] {
      [
        String(device), String(inode), String(size), String(mode), String(modifiedSeconds),
        String(modifiedNanoseconds), String(changedSeconds), String(changedNanoseconds),
      ]
    }

    init(_ value: stat) {
      device = value.st_dev
      inode = value.st_ino
      size = value.st_size
      mode = value.st_mode
      modifiedSeconds = value.st_mtimespec.tv_sec
      modifiedNanoseconds = value.st_mtimespec.tv_nsec
      changedSeconds = value.st_ctimespec.tv_sec
      changedNanoseconds = value.st_ctimespec.tv_nsec
    }
  }

  private struct StopProof: Sendable {
    let confirmation: DshStopConfirmation
    let configuration: DshLaunchConfiguration
    let snapshot: SessionProof
  }
}

struct DshPaneSnapshot: Equatable, Sendable {
  static let format = [
    "pid", "session_id", "session_name", "session_created", "session_attached", "session_windows",
    "session_grouped", "window_id", "window_linked", "window_linked_sessions", "window_panes",
    "pane_id", "pane_pid", "pane_dead", "pane_in_mode",
  ].map { "#{\($0)}" }.joined(separator: "|")

  let serverPID: Int32
  let sessionID: String
  let sessionName: String
  let created: UInt64
  let attached: UInt64
  let windows: UInt64
  let grouped: Bool
  let windowID: String
  let linked: Bool
  let linkedSessions: UInt64
  let panes: UInt64
  let paneID: String
  let panePID: Int32
  let dead: Bool
  let inMode: Bool

  var safeLayout: Bool {
    attached == 0 && windows == 1 && !grouped && !linked && linkedSessions == 1 && panes == 1
      && !inMode
  }

  func samePane(as other: Self) -> Bool {
    serverPID == other.serverPID && sessionID == other.sessionID && sessionName == other.sessionName
      && created == other.created && windowID == other.windowID && paneID == other.paneID
      && panePID == other.panePID
  }

  static func parse(_ data: Data, expectedName: String) throws -> Self {
    guard !data.isEmpty, data.count <= 8_192, let text = String(data: data, encoding: .utf8),
      text.last == "\n", !text.dropLast().contains("\n")
    else { throw DshLifecycleError.unsafeSession }
    let fields = text.dropLast().split(separator: "|", omittingEmptySubsequences: false).map(
      String.init)
    guard fields.count == 15, fields[2] == expectedName,
      let pid = Int32(fields[0]), pid > 1, String(pid) == fields[0],
      id(fields[1], prefix: "$"), id(fields[7], prefix: "@"), id(fields[11], prefix: "%"),
      let created = number(fields[3]), created > 0,
      let attached = number(fields[4]), let windows = number(fields[5]),
      let grouped = flag(fields[6]), let linked = flag(fields[8]),
      let linkedSessions = number(fields[9]), let panes = number(fields[10]),
      let panePID = Int32(fields[12]), panePID > 1, String(panePID) == fields[12],
      let dead = flag(fields[13]), let inMode = flag(fields[14])
    else { throw DshLifecycleError.unsafeSession }
    return Self(
      serverPID: pid, sessionID: fields[1], sessionName: fields[2], created: created,
      attached: attached, windows: windows, grouped: grouped, windowID: fields[7], linked: linked,
      linkedSessions: linkedSessions, panes: panes, paneID: fields[11], panePID: panePID,
      dead: dead, inMode: inMode)
  }

  private static func id(_ value: String, prefix: Character) -> Bool {
    value.first == prefix && number(String(value.dropFirst())) != nil
  }
  private static func number(_ value: String) -> UInt64? {
    guard let number = UInt64(value), String(number) == value else { return nil }
    return number
  }
  private static func flag(_ value: String) -> Bool? {
    value == "0" ? false : value == "1" ? true : nil
  }
}

/// Structured startup failure diagnostics with process/pane metadata only (no command output or env).
struct DshStartFailureDiagnostic: Equatable, Sendable, CustomStringConvertible {
  let stage: String
  let error: DshLifecycleError
  let detail: String

  var description: String {
    "[\(error.rawValue)] stage=\(stage) \(detail)"
  }
}
