import Foundation

/// Compiled drivers supply behavior; YAML supplies only typed instances of these drivers.
public actor LocalServiceCatalogRuntime: ServiceCatalogControlling {
  private let dashboard: ServiceDashboardModel
  private let inventory: any PortInventoryProviding
  private let runnerURL: URL
  private let stateDirectory: URL
  private let locator: ToolLocator
  private let environment: [String: String]
  private var current: ConfigSnapshot?
  private var readyDigest: ConfigurationDigest?
  private var configurationGeneration: UInt64 = 0
  private var managed: ManagedTmuxController?
  private var managedTool: String?
  private var colimaAdapters: [String: ColimaAdapter] = [:]
  private var pending: [UUID: Pending] = [:]
  private var busy: Set<String> = []

  private enum StopTarget: Sendable {
    case colima
    case legacy(DshStopConfirmation, DshLaunchConfiguration, UUID)
    case managed(ManagedServiceStopConfirmation, ManagedTmuxController)
  }
  private struct Pending: Sendable {
    let proposal: CatalogStopProposal
    let digest: ConfigurationDigest
    let target: StopTarget
  }

  public init(
    dashboard: ServiceDashboardModel, inventory: any PortInventoryProviding,
    runnerURL: URL, stateDirectory: URL,
    searchDirectories: [URL] = LocalMaintenanceRuntime.searchDirectories
  ) throws {
    self.dashboard = dashboard
    self.inventory = inventory
    self.runnerURL = runnerURL
    self.stateDirectory = stateDirectory
    locator = try ToolLocator(searchDirectories: searchDirectories)
    environment = try ControlledEnvironment.make(
      homeDirectory: FileManager.default.homeDirectoryForCurrentUser,
      temporaryDirectory: FileManager.default.temporaryDirectory,
      userName: NSUserName(), searchDirectories: searchDirectories)
  }

  public func updateConfiguration(_ snapshot: ConfigSnapshot?) async {
    guard current?.digest != snapshot?.digest else { return }
    configurationGeneration &+= 1
    let generation = configurationGeneration
    current = snapshot
    readyDigest = nil
    let previous = Array(pending.values)
    pending = [:]
    for item in previous { busy.remove(item.proposal.serviceID) }
    // Revoke the captured controller before yielding to another configuration update.
    // Never let an older continuation invalidate or overwrite the newer controller.
    let previousController = managed
    await previousController?.invalidateConfiguration()
    for item in previous {
      await release(item.target)
    }
    guard configurationGeneration == generation, let snapshot else { return }
    let tool = snapshot.configuration.toolPaths.tmux
    if managedTool != tool || managed == nil {
      let override = tool == "auto" ? nil : URL(fileURLWithPath: tool)
      managed = try? ManagedTmuxController(
        tmuxURL: locator.locate("tmux", override: override).executableURL,
        runnerURL: runnerURL, stateDirectory: stateDirectory,
        inventory: inventory, environment: environment)
      managedTool = tool
    }
    let controller = managed
    await controller?.updateConfiguration(snapshot)
    guard configurationGeneration == generation else { return }
    readyDigest = snapshot.digest
  }

  public func protectedFootprints() async throws -> [ManagedServiceFootprint] {
    guard let managed else { throw ManagedServiceError.queryFailed }
    return try await managed.protectedFootprints()
  }

  /// Only the exact legacy recipe on the default tool discovery path is compatible.
  /// All edited/copied recipes go through the generic owned Runner driver.
  public nonisolated static func legacyConfiguration(in snapshot: ConfigSnapshot?)
    -> DshLaunchConfiguration?
  {
    guard let snapshot, snapshot.configuration.toolPaths == ToolPaths(),
      let service = snapshot.configuration.services.first(where: { $0.id == "dsh.web" }),
      service.enabled, case .tmuxProcess(let config) = service.config
    else { return nil }
    for skipBuild in [true, false] {
      let recipe = ServiceCatalogRecipes.dsh(
        workingDirectory: config.workingDirectory, skipBuild: skipBuild)
      if recipe.config == service.config {
        return try? DshLaunchConfiguration(
          workingDirectory: config.workingDirectory, skipBuild: skipBuild)
      }
    }
    return nil
  }

  public func observe(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogServiceObservation
  {
    guard valid(service, snapshot) else { return .init(status: .unknown, message: "配置已变化") }
    if service.kind == .colima {
      do {
        let adapter = try colima(snapshot)
        let evidence = await adapter.probe(service: service, context: .init(snapshot: snapshot))
        let result = StateReducer.reduce(kind: .colima, evidence: evidence, now: Date())
        return .init(
          status: result.status, message: result.error == nil ? "" : "无法完整读取服务状态",
          canStart: result.status == .stopped, canStop: result.status == .running)
      } catch { return .init(status: .notInstalled, message: "找不到可用的 Colima 工具") }
    }
    if service.id == "dsh.web", Self.legacyConfiguration(in: snapshot) != nil {
      await dashboard.refreshDsh()
      return await legacyObservation()
    }
    guard let managed else { return .init(status: .notInstalled, message: "tmux 或运行助手不可用") }
    let result = await managed.probe(service: service)
    return .init(
      status: result.state, message: result.error.map(Self.message) ?? "",
      canStart: result.state == .stopped,
      canStop: result.owned && [.running, .unhealthy, .starting].contains(result.state),
      listenerPIDs: result.listenerPIDs, conflictingPorts: result.conflictingPorts,
      http: result.http)
  }

  public func start(service: ServiceDefinition, snapshot: ConfigSnapshot) async
    -> CatalogOperationOutcome
  {
    guard valid(service, snapshot), busy.insert(service.id).inserted else {
      return .init(succeeded: false, message: "配置已变化或已有操作进行中")
    }
    defer { busy.remove(service.id) }
    if service.kind == .colima {
      do {
        let adapter = try colima(snapshot)
        let observation = await observe(service: service, snapshot: snapshot)
        if observation.status == .running { return .init(succeeded: true, message: "服务已运行") }
        guard observation.canStart, valid(service, snapshot) else {
          return .init(succeeded: false, message: "无法确认服务已停止，请刷新状态")
        }
        return Self.outcome(
          await adapter.perform(.start, on: service, context: .init(snapshot: snapshot)))
      } catch { return .init(succeeded: false, message: "找不到可用的 Colima 工具") }
    }
    if service.id == "dsh.web", let configuration = Self.legacyConfiguration(in: snapshot) {
      await dashboard.refreshDsh()
      guard valid(service, snapshot) else { return .init(succeeded: false, message: "配置已变化") }
      guard let task = await dashboard.startDsh(configuration: configuration) else {
        return .init(succeeded: false, message: "服务已运行、端口被占用或正在进行其他操作")
      }
      await task.value
      let error = await dashboard.dshOperationError
      return .init(succeeded: error == nil, message: error?.message ?? "服务已启动")
    }
    guard let managed else { return .init(succeeded: false, message: "tmux 或运行助手不可用") }
    let result = await managed.start(service: service, snapshot: snapshot)
    return .init(
      succeeded: result.error == nil && result.observation.state == .running,
      message: result.error.map(Self.message)
        ?? (result.observation.state == .running ? "服务已启动" : "进程已启动，等待健康检查通过"))
  }

  public func prepareStop(service: ServiceDefinition, snapshot: ConfigSnapshot) async throws
    -> CatalogStopProposal
  {
    guard valid(service, snapshot), busy.insert(service.id).inserted else {
      throw DomainError.invalidRequest
    }
    var keepReservation = false
    defer { if !keepReservation { busy.remove(service.id) } }
    let target: StopTarget
    let proposal: CatalogStopProposal
    if service.kind == .colima {
      guard await observe(service: service, snapshot: snapshot).canStop else {
        throw DomainError.unsupportedAction
      }
      target = .colima
      proposal = .init(
        serviceID: service.id, message: "将停止此配置对应的 Colima 虚拟机。确认在 30 秒后失效。",
        expiresAt: Date().addingTimeInterval(30))
    } else if service.id == "dsh.web", let configuration = Self.legacyConfiguration(in: snapshot) {
      guard let reservation = await dashboard.reserveDshForPorts() else {
        throw DomainError.unsupportedAction
      }
      do {
        let confirmation = try await dashboard.prepareDshStopForPorts(
          reservation: reservation, configuration: configuration)
        target = .legacy(confirmation, configuration, reservation)
        proposal = .init(
          serviceID: service.id,
          message:
            "会话：\(confirmation.sessionName)\n目录：\(confirmation.workingDirectory)\n监听 PID：\(confirmation.listenerPIDs.map(String.init).joined(separator: ", "))\n\n将向已核验的会话发送 Ctrl-C。确认在 30 秒后失效。",
          expiresAt: confirmation.expiresAt)
      } catch {
        await dashboard.releaseDshForPorts(reservation)
        throw error
      }
    } else {
      guard let managed else { throw DomainError.missingTool }
      let confirmation = try await managed.prepareStop(service: service, snapshot: snapshot)
      target = .managed(confirmation, managed)
      proposal = .init(
        serviceID: service.id,
        message:
          "进程 PID：\(confirmation.processID)\n端口：\(confirmation.ports.map(String.init).joined(separator: ", "))\n\n将向本应用创建并核验的会话发送 Ctrl-C。确认在 30 秒后失效。",
        expiresAt: confirmation.expiresAt)
    }
    guard valid(service, snapshot) else {
      await release(target)
      throw DomainError.invalidRequest
    }
    pending[proposal.id] = Pending(proposal: proposal, digest: snapshot.digest, target: target)
    keepReservation = true
    return proposal
  }

  public func stop(
    _ proposal: CatalogStopProposal, service: ServiceDefinition, snapshot: ConfigSnapshot
  )
    async -> CatalogOperationOutcome
  {
    guard let item = pending.removeValue(forKey: proposal.id), item.proposal == proposal else {
      return .init(succeeded: false, message: "确认已失效")
    }
    defer { busy.remove(service.id) }
    guard valid(service, snapshot), item.digest == snapshot.digest,
      proposal.serviceID == service.id, proposal.expiresAt > Date()
    else {
      await release(item.target)
      return .init(succeeded: false, message: "配置或确认已变化，请重新核验")
    }
    let result: CatalogOperationOutcome
    switch item.target {
    case .colima:
      if let adapter = try? colima(snapshot) {
        result = Self.outcome(
          await adapter.perform(.stop, on: service, context: .init(snapshot: snapshot)))
      } else {
        result = .init(succeeded: false, message: "Colima 工具不可用")
      }
    case .legacy(let confirmation, let configuration, let reservation):
      let outcome = await dashboard.stopDshForPorts(
        reservation: reservation, confirmation: confirmation, configuration: configuration,
        beforeSubmit: { try await self.requireCurrent(snapshot) })
      switch outcome.result {
      case .succeeded: result = .init(succeeded: true, message: "服务已停止")
      case .failed(let error): result = .init(succeeded: false, message: error.message)
      }
    case .managed(let confirmation, let controller):
      let outcome = await controller.stop(confirmation, service: service, snapshot: snapshot)
      result = .init(
        succeeded: outcome.error == nil && outcome.observation.state == .stopped,
        message: outcome.error.map(Self.message)
          ?? (outcome.observation.state == .stopped ? "服务已停止" : "服务尚未退出，请刷新查看状态"))
    }
    await release(item.target)
    return result
  }

  public func cancelStop(_ proposal: CatalogStopProposal) async {
    guard let item = pending.removeValue(forKey: proposal.id), item.proposal == proposal else {
      return
    }
    busy.remove(proposal.serviceID)
    await release(item.target)
  }

  private func release(_ target: StopTarget) async {
    switch target {
    case .colima: break
    case .legacy(_, _, let reservation): await dashboard.releaseDshForPorts(reservation)
    case .managed(let confirmation, let controller): await controller.cancelStop(confirmation)
    }
  }

  private func requireCurrent(_ snapshot: ConfigSnapshot) throws {
    guard current?.digest == snapshot.digest, readyDigest == snapshot.digest else {
      throw DomainError.invalidRequest
    }
  }

  private func valid(_ service: ServiceDefinition, _ snapshot: ConfigSnapshot) -> Bool {
    service.enabled && current?.digest == snapshot.digest && readyDigest == snapshot.digest
      && snapshot.configuration.services.contains(service)
  }

  private func colima(_ snapshot: ConfigSnapshot) throws -> ColimaAdapter {
    let name = snapshot.configuration.toolPaths.colima
    if let adapter = colimaAdapters[name] { return adapter }
    let tool = try locator.locate(
      "colima", override: name == "auto" ? nil : URL(fileURLWithPath: name))
    let executor = ProcessExecutor(
      policy: try CommandPolicy(allowedExecutableURLs: [tool.executableURL]),
      baseEnvironment: environment)
    let adapter = try ColimaAdapter(executor: executor, locator: locator)
    colimaAdapters[name] = adapter
    return adapter
  }

  @MainActor private func legacyObservation() -> CatalogServiceObservation {
    guard let result = dashboard.dshStatus else { return .init(status: .unknown) }
    let status: ServiceStatus
    if result.session == .absent && result.port == .absent {
      status = .stopped
    } else if result.session == .present && result.port == .present {
      status =
        result.httpStatus.map { (200...399).contains($0) ? .running : .unhealthy } ?? .unhealthy
    } else if result.port == .present {
      status = .portConflict
    } else {
      status = .unknown
    }
    return .init(
      status: status, message: "", canStart: dashboard.canStartDsh,
      canStop: dashboard.canStopDsh, checkedAt: result.checkedAt, listenerPIDs: result.listenerPIDs,
      conflictingPorts: status == .portConflict ? [3080] : [],
      http: .init(statusCode: result.httpStatus, error: result.httpError))
  }

  private static func outcome(_ result: OperationOutcome) -> CatalogOperationOutcome {
    if case .succeeded = result { return .init(succeeded: true, message: "操作已完成") }
    return .init(succeeded: false, message: "操作未完成，请刷新查看服务状态")
  }

  private static func message(_ error: ManagedServiceError) -> String {
    switch error {
    case .portConflict: "配置端口已被占用，未启动服务"
    case .externalSession: "会话已存在，未确认属于本应用"
    case .configurationChanged: "配置已变化，请重新操作"
    case .busy: "已有操作进行中"
    case .expired: "停止确认已过期"
    case .unsafeStorage: "状态或日志路径权限不安全"
    case .identityChanged, .unsafeSession, .unauthorizedPeer: "无法核验服务归属，操作已拒绝"
    case .executableChanged: "可执行文件已变化，请重新检查"
    case .auditFailed: "无法写入操作记录，未执行停止"
    case .healthTimedOut: "进程已启动，但健康检查超时；可以刷新状态或停止服务"
    default: "服务操作未完成，请检查配置、依赖与健康检查地址"
    }
  }
}
