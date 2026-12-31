import Foundation

enum LocalLLMDownloadError: Error, Equatable, LocalizedError, Sendable {
  case insecureURL(String)
  case tooManyRedirects(maxHops: Int)
  case invalidHTTPStatus(Int)
  case sizeLimitExceeded(writtenBytes: Int64, maxBytes: Int64)
  case ioFailed(String)

  var errorDescription: String? {
    switch self {
    case .insecureURL:
      "下载链接必须使用 HTTPS，已拒绝不安全的请求或重定向。"
    case .tooManyRedirects(let maxHops):
      "下载重定向次数超过上限（最多 \(maxHops) 次）。"
    case .invalidHTTPStatus(let statusCode):
      statusCode > 0 ? "下载失败（HTTP \(statusCode)）" : "下载响应无效。"
    case .sizeLimitExceeded(let writtenBytes, let maxBytes):
      "下载文件超出大小上限（\(Self.formatBytes(writtenBytes)) / \(Self.formatBytes(maxBytes))），已中止。"
    case .ioFailed(let message):
      "写入临时下载文件失败：\(message)"
    }
  }

  var invalidatesResumeData: Bool {
    switch self {
    case .insecureURL, .tooManyRedirects, .invalidHTTPStatus, .sizeLimitExceeded:
      true
    case .ioFailed:
      false
    }
  }

  private static func formatBytes(_ count: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: max(0, count), countStyle: .file)
  }
}

enum LocalLLMDownloadPolicy {
  static let maxRedirectHops = 5
  static let minimumHeadroomBytes: Int64 = 64 * 1024 * 1024
  static let fallbackMaxBytes: Int64 = 16 * 1024 * 1024 * 1024

  static func validateDownloadURL(_ url: URL) throws {
    guard let scheme = url.scheme?.lowercased(), scheme == "https",
      let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines),
      !host.isEmpty
    else {
      throw LocalLLMDownloadError.insecureURL(url.absoluteString)
    }
  }

  static func validateRedirect(from originalURL: URL, to nextURL: URL, hopCount: Int) throws {
    guard hopCount <= maxRedirectHops else {
      throw LocalLLMDownloadError.tooManyRedirects(maxHops: maxRedirectHops)
    }
    try validateDownloadURL(originalURL)
    try validateDownloadURL(nextURL)
  }

  static func maxAllowedBytes(expectedSizeBytes: Int64) -> Int64 {
    guard expectedSizeBytes > 0 else { return fallbackMaxBytes }
    let headroom = max(minimumHeadroomBytes, expectedSizeBytes / 10)
    let (sum, overflow) = expectedSizeBytes.addingReportingOverflow(headroom)
    return overflow ? Int64.max : sum
  }

  static func validateByteCount(writtenBytes: Int64, expectedSizeBytes: Int64) throws {
    let limit = maxAllowedBytes(expectedSizeBytes: expectedSizeBytes)
    guard writtenBytes >= 0, writtenBytes <= limit else {
      throw LocalLLMDownloadError.sizeLimitExceeded(writtenBytes: writtenBytes, maxBytes: limit)
    }
  }
}

final class LocalLLMDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private let destinationURL: URL
  private let expectedSizeBytes: Int64
  private let maxAllowedBytes: Int64
  private let onProgress: @Sendable (Int64, Int64) -> Void
  private let onFinish: @Sendable (Result<URL, Error>) -> Void

  private var redirectHopCount = 0
  private var didFinish = false
  private var overrideError: Error?

  init(
    destinationURL: URL,
    expectedSizeBytes: Int64,
    onProgress: @escaping @Sendable (Int64, Int64) -> Void,
    onFinish: @escaping @Sendable (Result<URL, Error>) -> Void
  ) {
    self.destinationURL = destinationURL
    self.expectedSizeBytes = expectedSizeBytes
    self.maxAllowedBytes = LocalLLMDownloadPolicy.maxAllowedBytes(
      expectedSizeBytes: expectedSizeBytes
    )
    self.onProgress = onProgress
    self.onFinish = onFinish
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    guard let nextURL = request.url else {
      let error = LocalLLMDownloadError.insecureURL("")
      abort(task: task, with: error)
      completionHandler(nil)
      return
    }
    guard let originalURL = task.originalRequest?.url ?? response.url else {
      let error = LocalLLMDownloadError.insecureURL(nextURL.absoluteString)
      abort(task: task, with: error)
      completionHandler(nil)
      return
    }

    let nextHop: Int = lock.withLock {
      redirectHopCount += 1
      return redirectHopCount
    }

    do {
      try LocalLLMDownloadPolicy.validateRedirect(
        from: originalURL,
        to: nextURL,
        hopCount: nextHop
      )
      completionHandler(request)
    } catch {
      abort(task: task, with: error)
      completionHandler(nil)
    }
  }

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didWriteData bytesWritten: Int64,
    totalBytesWritten: Int64,
    totalBytesExpectedToWrite: Int64
  ) {
    let alreadyFinished = lock.withLock { didFinish }
    guard !alreadyFinished else { return }

    do {
      try LocalLLMDownloadPolicy.validateByteCount(
        writtenBytes: totalBytesWritten,
        expectedSizeBytes: expectedSizeBytes
      )
    } catch {
      abort(task: downloadTask, with: error)
      return
    }

    let effectiveExpected = expectedSizeBytes > 0 ? expectedSizeBytes : totalBytesExpectedToWrite
    onProgress(totalBytesWritten, effectiveExpected)
  }

  func urlSession(
    _ session: URLSession,
    downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    let alreadyFinished = lock.withLock { didFinish }
    if alreadyFinished {
      Self.removeFileIfPresent(at: location)
      return
    }

    guard let http = downloadTask.response as? HTTPURLResponse else {
      Self.removeFileIfPresent(at: location)
      finishOnce(.failure(LocalLLMDownloadError.invalidHTTPStatus(0)))
      return
    }
    guard (200...299).contains(http.statusCode) else {
      Self.removeFileIfPresent(at: location)
      finishOnce(.failure(LocalLLMDownloadError.invalidHTTPStatus(http.statusCode)))
      return
    }

    do {
      let attributes = try FileManager.default.attributesOfItem(atPath: location.path)
      let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? -1
      guard fileSize >= 0, fileSize <= maxAllowedBytes else {
        Self.removeFileIfPresent(at: location)
        finishOnce(
          .failure(
            LocalLLMDownloadError.sizeLimitExceeded(
              writtenBytes: max(0, fileSize),
              maxBytes: maxAllowedBytes
            )))
        return
      }

      Self.removeFileIfPresent(at: destinationURL)
      try FileManager.default.moveItem(at: location, to: destinationURL)
      finishOnce(.success(destinationURL))
    } catch {
      Self.removeFileIfPresent(at: location)
      finishOnce(.failure(LocalLLMDownloadError.ioFailed(error.localizedDescription)))
    }
  }

  func urlSession(
    _ session: URLSession,
    task: URLSessionTask,
    didCompleteWithError error: Error?
  ) {
    guard let error else { return }
    let effectiveError = lock.withLock { overrideError } ?? error
    finishOnce(.failure(effectiveError))
  }

  private func abort(task: URLSessionTask, with error: Error) {
    lock.withLock {
      if overrideError == nil {
        overrideError = error
      }
    }
    task.cancel()
    finishOnce(.failure(error))
  }

  private func finishOnce(_ result: Result<URL, Error>) {
    let shouldNotify: Bool = lock.withLock {
      guard !didFinish else { return false }
      didFinish = true
      return true
    }
    guard shouldNotify else { return }
    if case .failure = result {
      Self.removeFileIfPresent(at: destinationURL)
    }
    onFinish(result)
  }

  fileprivate static func removeFileIfPresent(at url: URL) {
    try? FileManager.default.removeItem(at: url)
  }
}

@MainActor
final class LocalLLMDownloadService {
  private struct ResumeKey: Hashable {
    let entryID: String
    let urlString: String
  }

  private var resumeDataCache: [ResumeKey: Data] = [:]
  private var activeEntryID: String?
  private var activeURL: URL?
  private var activeTempURL: URL?
  private var activeTask: URLSessionDownloadTask?
  private var activeSession: URLSession?
  private var activeFinished = false
  private var lastProgressUpdateUptime: TimeInterval = 0

  var isDownloading: Bool {
    activeTask != nil
  }

  func hasResumeData(entryID: String, url: URL) -> Bool {
    let key = ResumeKey(entryID: entryID, urlString: url.absoluteString)
    return resumeDataCache[key] != nil
  }

  func invalidateResumeData(entryID: String) {
    resumeDataCache = resumeDataCache.filter { $0.key.entryID != entryID }
  }

  func startDownload(
    entryID: String,
    url: URL,
    expectedSizeBytes: Int64,
    onProgress: @escaping @MainActor (Int64, Int64) -> Void,
    onFinish: @escaping @MainActor (Result<URL, Error>, Bool) -> Void
  ) throws {
    guard activeTask == nil else { return }
    try LocalLLMDownloadPolicy.validateDownloadURL(url)

    let key = ResumeKey(entryID: entryID, urlString: url.absoluteString)
    // Invalidate any cached resume data from a different URL/mirror for this entry.
    resumeDataCache = resumeDataCache.filter {
      $0.key.entryID != entryID || $0.key.urlString == url.absoluteString
    }
    let cachedResumeData = resumeDataCache.removeValue(forKey: key)

    let tempURL = FileManager.default.temporaryDirectory
      .appendingPathComponent("devpilot-llm-\(entryID)-\(UUID().uuidString).gguf")

    activeEntryID = entryID
    activeURL = url
    activeTempURL = tempURL
    activeFinished = false
    lastProgressUpdateUptime = 0

    let delegate = LocalLLMDownloadDelegate(
      destinationURL: tempURL,
      expectedSizeBytes: expectedSizeBytes,
      onProgress: { [weak self] written, expected in
        Task { @MainActor [weak self] in
          guard let self, self.activeEntryID == entryID, !self.activeFinished else { return }
          let now = ProcessInfo.processInfo.systemUptime
          let effectiveExpected = expected > 0 ? expected : expectedSizeBytes
          if (effectiveExpected <= 0 || written < effectiveExpected),
            now - self.lastProgressUpdateUptime < 0.12
          {
            return
          }
          self.lastProgressUpdateUptime = now
          onProgress(written, effectiveExpected)
        }
      },
      onFinish: { [weak self] result in
        Task { @MainActor [weak self] in
          self?.handleFinish(
            entryID: entryID,
            url: url,
            tempURL: tempURL,
            result: result,
            onFinish: onFinish
          )
        }
      }
    )

    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.httpShouldSetCookies = false
    config.urlCache = nil
    config.urlCredentialStorage = nil
    config.waitsForConnectivity = false
    config.timeoutIntervalForRequest = 60
    config.timeoutIntervalForResource = 3600

    let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    let task: URLSessionDownloadTask
    if let cachedResumeData, !cachedResumeData.isEmpty {
      task = session.downloadTask(withResumeData: cachedResumeData)
    } else {
      task = session.downloadTask(with: url)
    }
    activeSession = session
    activeTask = task
    task.resume()
  }

  func cancelDownload() {
    guard let task = activeTask else { return }
    let session = activeSession
    let entryID = activeEntryID
    let url = activeURL
    let tempURL = activeTempURL

    activeFinished = true
    activeTask = nil
    activeSession = nil
    activeEntryID = nil
    activeURL = nil
    activeTempURL = nil

    if let tempURL {
      LocalLLMDownloadDelegate.removeFileIfPresent(at: tempURL)
    }

    task.cancel { [weak self] resumeData in
      Task { @MainActor [weak self] in
        if let self, let entryID, let url, let resumeData, !resumeData.isEmpty {
          let key = ResumeKey(entryID: entryID, urlString: url.absoluteString)
          self.resumeDataCache[key] = resumeData
        }
        session?.finishTasksAndInvalidate()
      }
    }
  }

  private func handleFinish(
    entryID: String,
    url: URL,
    tempURL: URL,
    result: Result<URL, Error>,
    onFinish: @escaping @MainActor (Result<URL, Error>, Bool) -> Void
  ) {
    guard !activeFinished else {
      if case .success = result {
        LocalLLMDownloadDelegate.removeFileIfPresent(at: tempURL)
      }
      return
    }
    activeFinished = true
    let session = activeSession
    activeTask = nil
    activeSession = nil
    activeEntryID = nil
    activeURL = nil
    activeTempURL = nil
    session?.finishTasksAndInvalidate()

    switch result {
    case .success:
      invalidateResumeData(entryID: entryID)
      onFinish(result, false)
    case .failure(let error):
      LocalLLMDownloadDelegate.removeFileIfPresent(at: tempURL)
      if let downloadError = error as? LocalLLMDownloadError, downloadError.invalidatesResumeData {
        invalidateResumeData(entryID: entryID)
      }
      let canResume = hasResumeData(entryID: entryID, url: url)
      onFinish(result, canResume)
    }
  }
}
