import AppKit
import DevPilotPetCore
import DevPilotPetUI
import Foundation
import SwiftUI

// MARK: - Fail-Closed Market Fetcher (App Layer Only — keeps DevPilotPetKit 0-network)

enum PetMarketFetchError: Error, Equatable, Sendable {
  case policyViolation(PetMarketURLError)
  case httpStatus(Int)
  case byteLimitExceeded
  case missingPeerMetrics
  case nonPublicPeerAddress
  case networkUnavailable
  case cancelled
}

protocol PetMarketFetching: Sendable {
  func fetchData(
    from url: URL,
    allowedHosts: [String],
    maxBytes: Int
  ) async throws -> Data
}

/// Zero-network fetcher used by isolated tests and previews (`PET-MKT-H2` / `PET-MKT-H3`).
struct NoNetworkPetMarketFetcher: PetMarketFetching {
  func fetchData(from url: URL, allowedHosts: [String], maxBytes: Int) async throws -> Data {
    throw PetMarketFetchError.networkUnavailable
  }
}

/// Ephemeral, SSRF-hardened, proxy-aware HTTPS downloader (`PET-MKT-C1` + `PET-MKT-H4`).
///
/// - Preserves macOS system proxy (so developer proxies like `127.0.0.1:7890` work out of the box)
///   while disabling cookies, credentials, and URLCache.
/// - Validates the initial URL and EVERY redirect hop against `PetMarketURLPolicy` (max 2 hops).
/// - Streams response bytes with a hard ceiling (`maxBytes`) so oversized payloads abort immediately.
/// - On direct connections (`!isProxyConnection`), fails closed unless `remoteAddress` is present
///   and verified public by `PetMarketURLPolicy.isPublicIPAddress`.
final class URLSessionPetMarketFetcher: PetMarketFetching, @unchecked Sendable {
  private let timeoutSeconds: TimeInterval

  init(timeoutSeconds: TimeInterval = 25) {
    self.timeoutSeconds = timeoutSeconds
  }

  func fetchData(
    from url: URL,
    allowedHosts: [String],
    maxBytes: Int
  ) async throws -> Data {
    let validatedURL: URL
    do {
      validatedURL = try PetMarketURLPolicy.validateURL(url, allowedHosts: allowedHosts)
    } catch let urlErr as PetMarketURLError {
      throw PetMarketFetchError.policyViolation(urlErr)
    }

    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.httpCookieAcceptPolicy = .never
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    config.waitsForConnectivity = false
    config.timeoutIntervalForRequest = timeoutSeconds
    config.timeoutIntervalForResource = max(timeoutSeconds * 2, 45)
    config.httpAdditionalHeaders = [
      "User-Agent": "MacDevPilot-PetMarket/1.0",
      "Accept": "application/json, image/webp, image/png, */*;q=0.5",
    ]

    let delegate = MarketSessionDelegate(allowedHosts: allowedHosts)
    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    defer { session.finishTasksAndInvalidate() }

    var request = URLRequest(url: validatedURL)
    request.httpMethod = "GET"
    request.timeoutInterval = timeoutSeconds

    let bytesStream: URLSession.AsyncBytes
    let response: URLResponse
    do {
      (bytesStream, response) = try await session.bytes(for: request, delegate: delegate)
    } catch is CancellationError {
      throw PetMarketFetchError.cancelled
    } catch {
      if let violation = delegate.policyFailure {
        throw PetMarketFetchError.policyViolation(violation)
      }
      throw PetMarketFetchError.networkUnavailable
    }

    if let violation = delegate.policyFailure {
      throw PetMarketFetchError.policyViolation(violation)
    }
    guard let http = response as? HTTPURLResponse else {
      throw PetMarketFetchError.networkUnavailable
    }
    guard (200...299).contains(http.statusCode) else {
      throw PetMarketFetchError.httpStatus(http.statusCode)
    }
    if http.expectedContentLength > 0, http.expectedContentLength > Int64(maxBytes) {
      throw PetMarketFetchError.byteLimitExceeded
    }

    var buffer = Data()
    if http.expectedContentLength > 0, http.expectedContentLength <= Int64(maxBytes) {
      buffer.reserveCapacity(Int(http.expectedContentLength))
    }

    do {
      for try await byte in bytesStream {
        buffer.append(byte)
        if buffer.count > maxBytes {
          throw PetMarketFetchError.byteLimitExceeded
        }
      }
    } catch let err as PetMarketFetchError {
      throw err
    } catch is CancellationError {
      throw PetMarketFetchError.cancelled
    } catch {
      throw PetMarketFetchError.networkUnavailable
    }

    try await delegate.awaitAndVerifyCollectedPeerMetrics()
    return buffer
  }

  /// Pure, unit-testable peer-metrics verifier (`PET-MKT-C1`).
  /// Fails closed when `metrics` is empty, when any policy violation was recorded, or when any
  /// direct (non-proxied) transaction lacks a verified public `remoteAddress`.
  static func verifyPeerMetrics(
    _ metrics: [(isProxy: Bool, remoteAddress: String?)],
    policyFailure: PetMarketURLError?
  ) throws {
    if let policyFailure {
      throw PetMarketFetchError.policyViolation(policyFailure)
    }
    guard !metrics.isEmpty else {
      throw PetMarketFetchError.missingPeerMetrics
    }
    for metric in metrics where !metric.isProxy {
      guard let remote = metric.remoteAddress, !remote.isEmpty else {
        throw PetMarketFetchError.missingPeerMetrics
      }
      guard PetMarketURLPolicy.isPublicIPAddress(remote) else {
        throw PetMarketFetchError.nonPublicPeerAddress
      }
    }
  }
}

private final class MarketSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  private let allowedHosts: [String]
  private let lock = NSLock()
  private var redirectCount = 0
  private var recordedFailure: PetMarketURLError?
  private var collectedMetrics: [(isProxy: Bool, remoteAddress: String?)] = []
  private var didReceiveMetricsCallback = false
  private var metricsWaiter: CheckedContinuation<Void, Never>?

  init(allowedHosts: [String]) {
    self.allowedHosts = allowedHosts
  }

  var policyFailure: PetMarketURLError? {
    lock.withLock { recordedFailure }
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) {
    let decision: URLRequest? = lock.withLock {
      redirectCount += 1
      if redirectCount > PetMarketURLPolicy.maxRedirects {
        recordedFailure = .tooManyRedirects
        return nil
      }
      guard let nextURL = request.url else {
        recordedFailure = .invalidURL
        return nil
      }
      do {
        _ = try PetMarketURLPolicy.validateURL(nextURL, allowedHosts: allowedHosts)
        return request
      } catch let err as PetMarketURLError {
        recordedFailure = err
        return nil
      } catch {
        recordedFailure = .invalidURL
        return nil
      }
    }
    completionHandler(decision)
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didFinishCollecting metrics: URLSessionTaskMetrics
  ) {
    let entries = metrics.transactionMetrics.map { tm in
      (isProxy: tm.isProxyConnection, remoteAddress: tm.remoteAddress)
    }
    let waiter: CheckedContinuation<Void, Never>? = lock.withLock {
      collectedMetrics.append(contentsOf: entries)
      didReceiveMetricsCallback = true
      let pending = metricsWaiter
      metricsWaiter = nil
      return pending
    }
    waiter?.resume()
  }

  func awaitAndVerifyCollectedPeerMetrics(timeoutNanoseconds: UInt64 = 1_500_000_000) async throws {
    let alreadyReceived = lock.withLock { didReceiveMetricsCallback }
    if !alreadyReceived {
      await withTaskGroup(of: Void.self) { group in
        group.addTask {
          await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let shouldResumeImmediately: Bool = self.lock.withLock {
              if self.didReceiveMetricsCallback {
                return true
              }
              self.metricsWaiter = continuation
              return false
            }
            if shouldResumeImmediately {
              continuation.resume()
            }
          }
        }
        group.addTask {
          try? await Task.sleep(nanoseconds: timeoutNanoseconds)
          let waiter: CheckedContinuation<Void, Never>? = self.lock.withLock {
            let pending = self.metricsWaiter
            self.metricsWaiter = nil
            return pending
          }
          waiter?.resume()
        }
        await group.next()
        group.cancelAll()
      }
    }
    let snapshot = lock.withLock { (failure: recordedFailure, metrics: collectedMetrics) }
    try URLSessionPetMarketFetcher.verifyPeerMetrics(
      snapshot.metrics,
      policyFailure: snapshot.failure
    )
  }
}

// MARK: - Pet Market Coordinator (App Layer)

enum PetSettingsTab: String, CaseIterable, Identifiable {
  case installed
  case market
  case sources

  var id: String { rawValue }
  var title: String {
    switch self {
    case .installed: "我的宠物"
    case .market: "宠物市场"
    case .sources: "来源与导入"
    }
  }
}

@MainActor
final class PetMarketController: ObservableObject {
  static let maxConcurrentThumbnailFetches = 4
  static let maxMemoryThumbnails = 48

  @Published var selectedTab: PetSettingsTab = .installed
  @Published private(set) var sources: [PetRegistrySource]
  @Published var selectedSourceID: String
  @Published var searchText: String = "" {
    didSet {
      if oldValue != searchText {
        currentPage = 0
        recomputePageAndScheduleThumbnails()
      }
    }
  }
  @Published var selectedCategory: String? = nil {
    didSet {
      if oldValue != selectedCategory {
        currentPage = 0
        recomputePageAndScheduleThumbnails()
      }
    }
  }
  @Published private(set) var currentPage: Int = 0
  @Published private(set) var currentPageModel: PetMarketPage = PetMarketPage(
    items: [], totalMatches: 0, page: 0, totalPages: 1, categories: [])
  @Published private(set) var isLoadingCatalog: Bool = false
  @Published private(set) var catalogError: String?
  @Published private(set) var catalogStatusText: String?
  @Published private(set) var installingIDs: Set<String> = []
  @Published private(set) var installMessage: String?
  @Published private(set) var installError: String?
  @Published private(set) var thumbnails: [String: NSImage] = [:]
  @Published private(set) var loadingThumbnailURLs: Set<String> = []
  @Published private(set) var localCodexPets: [DiscoveredLocalCodexPet] = []
  @Published private(set) var hasScannedLocalCodex: Bool = false
  @Published var customTapName: String = ""
  @Published var customTapURL: String = ""
  @Published var customTapError: String?
  @Published private(set) var registriesRequireRecovery: Bool

  private let stage: PetStageCoordinator
  private let fetcher: any PetMarketFetching
  private let registryStore: PetMarketRegistryStore
  private let diskCache: PetMarketDiskCache
  private var entriesBySource: [String: [PetMarketEntry]] = [:]
  private var thumbnailLRUOrder: [String] = []
  private var catalogTask: Task<Void, Never>?
  private var thumbnailTask: Task<Void, Never>?
  private var installTasks: [String: Task<Void, Never>] = [:]
  private var thumbnailGeneration: UInt64 = 0
  private var isTerminated = false

  /// Zero network work in `init` (`PET-MKT-H2` / `PET-MKT-H3`).
  init(
    stage: PetStageCoordinator,
    fetcher: any PetMarketFetching = URLSessionPetMarketFetcher(),
    registryStore: PetMarketRegistryStore = PetMarketRegistryStore(),
    diskCache: PetMarketDiskCache = PetMarketDiskCache()
  ) {
    self.stage = stage
    self.fetcher = fetcher
    self.registryStore = registryStore
    self.diskCache = diskCache
    let loaded = registryStore.allSources
    self.sources = loaded
    self.selectedSourceID = loaded.first(where: \.enabled)?.id ?? PetRegistrySource.awesomeCodexPet.id
    self.registriesRequireRecovery = registryStore.requiresRecovery
  }

  var enabledSources: [PetRegistrySource] {
    sources.filter(\.enabled)
  }

  var activeSource: PetRegistrySource? {
    sources.first(where: { $0.id == selectedSourceID }) ?? enabledSources.first
  }

  func openMarketTab() {
    selectedTab = .market
    ensureCatalogLoadedIfNeeded()
  }

  func selectTab(_ tab: PetSettingsTab) {
    selectedTab = tab
    if tab == .market {
      ensureCatalogLoadedIfNeeded()
    } else {
      cancelThumbnailLoads()
    }
  }

  func selectSource(_ sourceID: String) {
    guard selectedSourceID != sourceID else { return }
    selectedSourceID = sourceID
    selectedCategory = nil
    currentPage = 0
    catalogError = nil
    cancelThumbnailLoads()
    ensureCatalogLoadedIfNeeded()
  }

  func goToPage(_ page: Int) {
    let clamped = min(max(0, page), max(0, currentPageModel.totalPages - 1))
    guard clamped != currentPage else { return }
    currentPage = clamped
    recomputePageAndScheduleThumbnails()
  }

  /// Loads from fresh disk cache first; only fetches over HTTPS when cache is cold or `forceRefresh == true`.
  func ensureCatalogLoadedIfNeeded(forceRefresh: Bool = false) {
    guard !isTerminated, let source = activeSource else { return }
    if !forceRefresh, let cached = entriesBySource[source.id], !cached.isEmpty {
      recomputePageAndScheduleThumbnails()
      return
    }
    if !forceRefresh, let disk = diskCache.loadCatalog(sourceID: source.id), !disk.entries.isEmpty {
      entriesBySource[source.id] = disk.entries
      let minutesAgo = max(0, Int((Date().timeIntervalSince1970 - disk.fetchedAtUnix) / 60))
      catalogStatusText =
        minutesAgo == 0
        ? "已从本地缓存加载 \(disk.entries.count) 个宠物（刚刚更新）"
        : "已从本地缓存加载 \(disk.entries.count) 个宠物（\(minutesAgo) 分钟前）"
      catalogError = nil
      recomputePageAndScheduleThumbnails()
      return
    }
    refreshCatalog(for: source)
  }

  func refreshActiveCatalog() {
    guard !isTerminated, let source = activeSource else { return }
    refreshCatalog(for: source)
  }

  private func refreshCatalog(for source: PetRegistrySource) {
    catalogTask?.cancel()
    cancelThumbnailLoads()
    guard let url = source.catalogURL else {
      catalogError = "市场源 URL 无效。"
      return
    }
    isLoadingCatalog = true
    catalogError = nil
    catalogStatusText = "正在拉取 \(source.name) 目录…"
    let allowedHosts = PetMarketCatalogParser.resolvedAllowedHosts(for: source)
    let fetcher = self.fetcher
    let diskCache = self.diskCache

    catalogTask = Task { [weak self] in
      do {
        let data = try await fetcher.fetchData(
          from: url,
          allowedHosts: allowedHosts,
          maxBytes: PetMarketURLPolicy.maxCatalogBytes
        )
        let parsed = try await Task.detached(priority: .userInitiated) {
          try PetMarketCatalogParser.parse(data: data, source: source)
        }.value
        guard !Task.isCancelled, let self else { return }
        diskCache.saveCatalog(sourceID: source.id, entries: parsed)
        self.entriesBySource[source.id] = parsed
        self.isLoadingCatalog = false
        self.catalogError = nil
        self.catalogStatusText = "已同步 \(source.name)：共 \(parsed.count) 个社区宠物"
        if self.selectedSourceID == source.id {
          self.recomputePageAndScheduleThumbnails()
        }
      } catch is CancellationError {
        return
      } catch {
        guard let self else { return }
        self.isLoadingCatalog = false
        self.catalogError = self.describeFetchError(error)
        self.catalogStatusText = nil
      }
    }
  }

  // MARK: - Download, Transcode & Atomic Install

  func isInstalled(_ entry: PetMarketEntry) -> Bool {
    stage.availablePacks.contains(where: { $0.id == entry.id })
  }

  func isActive(_ entry: PetMarketEntry) -> Bool {
    stage.preferences.selectedPackID == entry.id
  }

  func activateInstalled(_ entry: PetMarketEntry) {
    guard isInstalled(entry) else { return }
    var prefs = stage.preferences
    prefs.selectedPackID = entry.id
    prefs.enabled = true
    stage.setPreferences(prefs)
    installMessage = "已切换至「\(entry.displayName)」"
    installError = nil
  }

  func downloadAndInstall(_ entry: PetMarketEntry) {
    guard !isTerminated, !installingIDs.contains(entry.id) else { return }
    guard let spriteURL = entry.spritesheetURL else {
      installError = "无效的精灵表下载地址。"
      return
    }
    let source = sources.first(where: { $0.id == entry.sourceID }) ?? activeSource
    let allowedHosts = source.map(PetMarketCatalogParser.resolvedAllowedHosts(for:)) ?? []
    let alreadyInstalled = isInstalled(entry)
    let existingDigest = alreadyInstalled ? stage.installedPackDigest(id: entry.id) : nil
    let fetcher = self.fetcher

    installingIDs.insert(entry.id)
    installError = nil
    installMessage = "正在下载并校验「\(entry.displayName)」…"

    let task = Task { [weak self] in
      do {
        let spriteData = try await fetcher.fetchData(
          from: spriteURL,
          allowedHosts: allowedHosts,
          maxBytes: PetMarketURLPolicy.maxSpritesheetBytes
        )
        // Best-effort fetch of optional `pet.json` for version hint / display name refinement.
        var versionHint: Int? = entry.spriteVersion
        if let jsonURL = entry.petJsonURL {
          if let jsonData = try? await fetcher.fetchData(
            from: jsonURL,
            allowedHosts: allowedHosts,
            maxBytes: PetMarketURLPolicy.maxPetJSONBytes
          ),
            let meta = try? JSONDecoder().decode(CodexPetMetadata.self, from: jsonData),
            let v = meta.spriteVersionNumber
          {
            versionHint = v
          }
        }
        let transcoded = try await Task.detached(priority: .userInitiated) {
          try CodexPetAdapter.transcode(
            spritesheetData: spriteData,
            packID: entry.id,
            displayName: entry.displayName,
            author: entry.author,
            license: entry.license,
            spriteVersionHint: versionHint,
            sourceURL: entry.spritesheetURLString
          )
        }.value
        guard !Task.isCancelled, let self else { return }
        let ok = self.stage.importTranscodedPack(
          transcoded,
          allowReplace: alreadyInstalled,
          expectedExistingDigest: existingDigest,
          activate: true
        )
        self.installingIDs.remove(entry.id)
        self.installTasks.removeValue(forKey: entry.id)
        if ok {
          if !self.stage.preferences.enabled {
            var next = self.stage.preferences
            next.enabled = true
            next.selectedPackID = entry.id
            self.stage.setPreferences(next)
          }
          self.installMessage = "已安装并启用「\(entry.displayName)」（已净化重编码为纯像素 PNG）"
          self.installError = nil
        } else {
          self.installError = self.stage.lastImportError ?? "安装宠物失败。"
          self.installMessage = nil
        }
      } catch is CancellationError {
        await MainActor.run { [weak self] in
          self?.installingIDs.remove(entry.id)
          self?.installTasks.removeValue(forKey: entry.id)
        }
      } catch {
        guard let self else { return }
        self.installingIDs.remove(entry.id)
        self.installTasks.removeValue(forKey: entry.id)
        self.installError = "安装「\(entry.displayName)」失败：\(self.describeFetchError(error))"
        self.installMessage = nil
      }
    }
    installTasks[entry.id] = task
  }

  /// On-demand preview for Petdex items (extracts frame 0 from spritesheet only when user clicks Preview).
  func loadOnDemandPreview(for entry: PetMarketEntry) {
    guard !isTerminated else { return }
    let key = entry.previewURLString ?? entry.spritesheetURLString
    if thumbnails[key] != nil || loadingThumbnailURLs.contains(key) { return }
    guard let url = entry.previewURL ?? entry.spritesheetURL else { return }
    let source = sources.first(where: { $0.id == entry.sourceID }) ?? activeSource
    let allowedHosts = source.map(PetMarketCatalogParser.resolvedAllowedHosts(for:)) ?? []
    let maxBytes =
      entry.previewURL != nil
      ? PetMarketURLPolicy.maxPreviewBytes
      : PetMarketURLPolicy.maxSpritesheetBytes
    let isFullSheet = entry.previewURL == nil
    let fetcher = self.fetcher
    let diskCache = self.diskCache

    loadingThumbnailURLs.insert(key)
    Task { [weak self] in
      defer {
        Task { @MainActor [weak self] in
          self?.loadingThumbnailURLs.remove(key)
        }
      }
      if let cachedPNG = diskCache.loadThumbnail(urlString: key),
        let img = NSImage(data: cachedPNG)
      {
        await MainActor.run { [weak self] in self?.storeThumbnail(img, forKey: key) }
        return
      }
      do {
        let data = try await fetcher.fetchData(from: url, allowedHosts: allowedHosts, maxBytes: maxBytes)
        let cleanPNG: Data = try await Task.detached(priority: .utility) {
          if isFullSheet {
            let transcoded = try CodexPetAdapter.transcode(
              spritesheetData: data,
              packID: entry.id,
              displayName: entry.displayName,
              author: entry.author,
              license: entry.license,
              spriteVersionHint: entry.spriteVersion
            )
            return transcoded.sanitizedPreviewPNG
          } else {
            return try CodexPetAdapter.sanitizePreviewThumbnail(data: data)
          }
        }.value
        diskCache.saveThumbnail(urlString: key, pngData: cleanPNG)
        if let image = NSImage(data: cleanPNG) {
          await MainActor.run { [weak self] in self?.storeThumbnail(image, forKey: key) }
        }
      } catch {
        // Silent fallback to monogram emblem; do not pollute error banner for thumbnails.
      }
    }
  }

  // MARK: - Local ~/.codex/pets Read-Only Discovery (PET-MKT-H1)

  func scanLocalCodexPets() {
    localCodexPets = stage.scanLocalCodexPets()
    hasScannedLocalCodex = true
  }

  func importLocalCodexPet(_ discovered: DiscoveredLocalCodexPet) {
    let alreadyInstalled = stage.availablePacks.contains(where: { $0.id == discovered.id })
    let existingDigest = alreadyInstalled ? stage.installedPackDigest(id: discovered.id) : nil
    if stage.importLocalCodexPet(
      folderName: discovered.folderName,
      allowReplace: alreadyInstalled,
      expectedExistingDigest: existingDigest,
      activate: true
    ) {
      installMessage = "已从本机 Codex 目录只读导入「\(discovered.displayName)」"
      installError = nil
    } else {
      installError = stage.lastImportError ?? "导入本机 Codex 宠物失败。"
      installMessage = nil
    }
  }

  // MARK: - Custom Registry Taps

  func addCustomTap() {
    do {
      let added = try registryStore.addCustomSource(name: customTapName, urlString: customTapURL)
      sources = registryStore.allSources
      registriesRequireRecovery = registryStore.requiresRecovery
      customTapName = ""
      customTapURL = ""
      customTapError = nil
      selectedSourceID = added.id
    } catch let err as PetMarketURLError {
      customTapError = describeURLError(err)
    } catch {
      customTapError = "添加市场源失败，请确认使用公网 HTTPS JSON 地址。"
    }
  }

  func toggleSourceEnabled(sourceID: String, enabled: Bool) {
    do {
      try registryStore.setEnabled(sourceID: sourceID, enabled: enabled)
      sources = registryStore.allSources
      if !enabled && selectedSourceID == sourceID {
        selectedSourceID = enabledSources.first?.id ?? PetRegistrySource.awesomeCodexPet.id
      }
    } catch {
      customTapError = "更新市场源状态失败。"
    }
  }

  func removeCustomTap(id: String) {
    do {
      try registryStore.removeCustomSource(id: id)
      sources = registryStore.allSources
      entriesBySource.removeValue(forKey: id)
      if selectedSourceID == id {
        selectedSourceID = enabledSources.first?.id ?? PetRegistrySource.awesomeCodexPet.id
      }
    } catch {
      customTapError = "移除自定义市场源失败。"
    }
  }

  func resetCorruptRegistries() {
    registryStore.resetCorruptStorage()
    sources = registryStore.allSources
    registriesRequireRecovery = registryStore.requiresRecovery
    customTapError = nil
  }

  // MARK: - Shutdown

  func shutdown() {
    isTerminated = true
    catalogTask?.cancel()
    catalogTask = nil
    cancelThumbnailLoads()
    for task in installTasks.values { task.cancel() }
    installTasks.removeAll()
    installingIDs.removeAll()
  }

  // MARK: - Bounded Pagination & Cancellable Thumbnail Pipeline (PET-MKT-V3 / V4)

  private func recomputePageAndScheduleThumbnails() {
    let all = entriesBySource[selectedSourceID] ?? []
    let page = PetMarketQuery.filterAndPaginate(
      entries: all,
      searchText: searchText,
      category: selectedCategory,
      page: currentPage,
      pageSize: PetMarketQuery.defaultPageSize
    )
    currentPage = page.page
    currentPageModel = page
    if selectedTab == .market {
      scheduleThumbnailsForCurrentPage()
    }
  }

  private func cancelThumbnailLoads() {
    thumbnailGeneration &+= 1
    thumbnailTask?.cancel()
    thumbnailTask = nil
    loadingThumbnailURLs.removeAll()
  }

  private func scheduleThumbnailsForCurrentPage() {
    cancelThumbnailLoads()
    guard !isTerminated, let source = activeSource else { return }
    let allowedHosts = PetMarketCatalogParser.resolvedAllowedHosts(for: source)
    // Only auto-fetch lightweight preview URLs (Awesome Codex Pet ~150 KB). Petdex uses on-demand preview.
    let targets: [(key: String, url: URL)] = currentPageModel.items.compactMap { entry in
      guard let urlString = entry.previewURLString,
        thumbnails[urlString] == nil,
        let url = URL(string: urlString)
      else { return nil }
      return (urlString, url)
    }
    guard !targets.isEmpty else { return }

    // Deduplicate canonical URLs.
    var seen = Set<String>()
    let uniqueTargets = targets.filter { seen.insert($0.key).inserted }
    let generation = thumbnailGeneration
    let fetcher = self.fetcher
    let diskCache = self.diskCache

    // Check disk cache synchronously first for instant render.
    var networkTargets: [(key: String, url: URL)] = []
    for target in uniqueTargets {
      if let cachedPNG = diskCache.loadThumbnail(urlString: target.key),
        let img = NSImage(data: cachedPNG)
      {
        storeThumbnail(img, forKey: target.key)
      } else {
        networkTargets.append(target)
      }
    }
    guard !networkTargets.isEmpty else { return }

    thumbnailTask = Task { [weak self] in
      await withTaskGroup(of: (String, Data?).self) { group in
        var iterator = networkTargets.makeIterator()
        func enqueueNext() {
          guard !Task.isCancelled, let item = iterator.next() else { return }
          group.addTask {
            do {
              let raw = try await fetcher.fetchData(
                from: item.url,
                allowedHosts: allowedHosts,
                maxBytes: PetMarketURLPolicy.maxPreviewBytes
              )
              let cleanPNG = try CodexPetAdapter.sanitizePreviewThumbnail(data: raw)
              diskCache.saveThumbnail(urlString: item.key, pngData: cleanPNG)
              return (item.key, cleanPNG)
            } catch {
              return (item.key, nil)
            }
          }
        }

        for _ in 0..<Self.maxConcurrentThumbnailFetches {
          enqueueNext()
        }

        for await (key, pngData) in group {
          if Task.isCancelled { break }
          if let pngData, let image = NSImage(data: pngData) {
            await MainActor.run { [weak self] in
              guard let self, self.thumbnailGeneration == generation else { return }
              self.storeThumbnail(image, forKey: key)
            }
          }
          enqueueNext()
        }
      }
    }
  }

  private func storeThumbnail(_ image: NSImage, forKey key: String) {
    thumbnails[key] = image
    thumbnailLRUOrder.removeAll { $0 == key }
    thumbnailLRUOrder.append(key)
    while thumbnailLRUOrder.count > Self.maxMemoryThumbnails {
      let oldest = thumbnailLRUOrder.removeFirst()
      thumbnails.removeValue(forKey: oldest)
    }
  }

  private func describeFetchError(_ error: Error) -> String {
    if let fetchErr = error as? PetMarketFetchError {
      switch fetchErr {
      case .policyViolation(let urlErr): return describeURLError(urlErr)
      case .httpStatus(let code): return "市场服务返回 HTTP \(code)"
      case .byteLimitExceeded: return "下载文件超过安全体积上限"
      case .missingPeerMetrics: return "无法验证远端连接地址（fail-closed）"
      case .nonPublicPeerAddress: return "目标连接解析到非公网地址，已拦截"
      case .networkUnavailable: return "网络不可达或请求超时，请检查网络连接或系统代理"
      case .cancelled: return "已取消下载"
      }
    }
    if let parseErr = error as? PetMarketCatalogParseError {
      switch parseErr {
      case .payloadTooLarge: return "市场目录文件超过 6 MiB 上限"
      case .unsupportedSchema: return "不支持的市场 JSON 格式"
      }
    }
    if let adapterErr = error as? CodexPetAdapterError {
      switch adapterErr {
      case .decompressionBombBlocked: return "精灵表尺寸超过安全解码预算，已拦截"
      case .unsupportedGridGeometry(let w, let h): return "不支持的精灵表网格（\(w)×\(h)）"
      default: return "精灵表校验或转码失败"
      }
    }
    return "请求失败，请稍后重试"
  }

  private func describeURLError(_ err: PetMarketURLError) -> String {
    switch err {
    case .insecureScheme: return "仅允许 HTTPS 地址"
    case .forbiddenUserinfo: return "地址不得包含用户名或密码"
    case .forbiddenHost: return "禁止连接本地、内网或 IP 字面量地址"
    case .hostNotAllowed: return "目标域名不在当前市场源白名单内"
    case .tooManyRedirects: return "重定向次数超过上限（2 次）"
    case .nonPublicPeerAddress: return "远端地址非公网 IP，已拦截"
    case .missingPeerMetrics: return "缺少连接对端指标，已拦截"
    case .invalidURL: return "URL 格式不合法"
    }
  }
}
