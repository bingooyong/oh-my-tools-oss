import Foundation

/// A status code is reachability evidence only; it does not identify the responding service.
public struct LoopbackHTTPObservation: Equatable, Sendable {
  public let statusCode: Int?
  public let error: DomainError?

  public init(statusCode: Int? = nil, error: DomainError? = nil) {
    self.statusCode = statusCode
    self.error = error
  }
}

public protocol LoopbackHTTPProbing: Sendable {
  func probe(port: UInt16) async -> LoopbackHTTPObservation
}

/// HEAD observes loopback reachability without requesting a response body.
/// Credentials, query strings and remote hosts are rejected. A 405 is reported without retry.
public struct LoopbackHTTPProbe: LoopbackHTTPProbing {
  private let timeout: TimeInterval

  public init(timeout: TimeInterval = 2) {
    self.timeout = timeout.isFinite ? max(0.05, min(timeout, 2)) : 2
  }

  public func probe(port: UInt16) async -> LoopbackHTTPObservation {
    guard port != 0 else { return .init(error: .invalidRequest) }
    return await probe(url: "http://127.0.0.1:\(port)/")
  }

  /// Configured health probes remain literal loopback requests. `localhost` is
  /// normalized before URLSession so DNS cannot redirect it off the device.
  public func probe(url: String) async -> LoopbackHTTPObservation {
    guard let validated = try? LoopbackURLPolicy.validate(url),
      var components = URLComponents(url: validated, resolvingAgainstBaseURL: false)
    else { return .init(error: .invalidRequest) }
    if components.host?.lowercased() == "localhost" { components.host = "127.0.0.1" }
    guard let target = components.url else { return .init(error: .invalidRequest) }
    let request = LoopbackHTTPRequest()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        request.start(url: target, timeout: timeout, continuation: continuation)
      }
    } onCancel: {
      request.cancel()
    }
  }

  static func configuration(timeout: TimeInterval) -> URLSessionConfiguration {
    let configuration = URLSessionConfiguration.ephemeral
    // A non-nil empty dictionary overrides system proxy settings.
    configuration.connectionProxyDictionary = [:]
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.httpCookieAcceptPolicy = .never
    configuration.urlCredentialStorage = nil
    configuration.urlCache = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    configuration.httpAdditionalHeaders = [:]
    configuration.timeoutIntervalForRequest = timeout
    configuration.timeoutIntervalForResource = timeout
    configuration.waitsForConnectivity = false
    configuration.httpMaximumConnectionsPerHost = 1
    return configuration
  }
}

/// The lock protects completion, cancellation and the delegate's session ownership.
/// Every terminal path releases the session and resumes the continuation exactly once.
private final class LoopbackHTTPRequest: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  private let lock = NSLock()
  private var finished = false
  private var continuation: CheckedContinuation<LoopbackHTTPObservation, Never>?
  private var session: URLSession?
  private var task: URLSessionDataTask?
  private var deadline: DispatchWorkItem?

  func start(
    url: URL, timeout: TimeInterval,
    continuation: CheckedContinuation<LoopbackHTTPObservation, Never>
  ) {
    let session = URLSession(
      configuration: LoopbackHTTPProbe.configuration(timeout: timeout), delegate: self,
      delegateQueue: nil)
    var request = URLRequest(url: url)
    // URLSession can buffer a GET response before invoking its response delegate. HEAD avoids
    // waiting for body progress, including when Content-Length is nonzero or MIME is absent.
    request.httpMethod = "HEAD"
    request.httpShouldHandleCookies = false
    request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    request.timeoutInterval = timeout
    let task = session.dataTask(with: request)
    let deadline = DispatchWorkItem { [weak self] in
      self?.finish(.init(error: .timedOut))
    }
    let shouldStart = lock.withLock {
      guard !finished else { return false }
      self.continuation = continuation
      self.session = session
      self.task = task
      self.deadline = deadline
      return true
    }
    guard shouldStart else {
      session.invalidateAndCancel()
      continuation.resume(returning: .init(error: .cancelled))
      return
    }
    // This independent deadline bounds the request even if the transport stalls.
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: deadline)
    task.resume()
  }

  func cancel() { finish(.init(error: .cancelled)) }

  private func finish(_ observation: LoopbackHTTPObservation) {
    let resources = lock.withLock {
      () -> (
        CheckedContinuation<LoopbackHTTPObservation, Never>?, URLSession?, URLSessionDataTask?,
        DispatchWorkItem?
      )? in
      guard !finished else { return nil }
      finished = true
      let resources = (continuation, session, task, deadline)
      continuation = nil
      session = nil
      task = nil
      deadline = nil
      return resources
    }
    guard let resources else { return }
    resources.3?.cancel()
    resources.2?.cancel()
    resources.1?.invalidateAndCancel()
    resources.0?.resume(returning: observation)
  }

  private func observation(_ response: URLResponse?) -> LoopbackHTTPObservation {
    guard let response = response as? HTTPURLResponse,
      (100...599).contains(response.statusCode)
    else { return .init(error: .malformedOutput) }
    return .init(statusCode: response.statusCode)
  }

  func urlSession(
    _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
  ) {
    // URLSession waits for this disposition before delivering body data. No body is collected.
    let result = observation(response)
    finish(result)
    completionHandler(.cancel)
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping @Sendable (URLRequest?) -> Void
  ) {
    // Do not retain or log Location, which may contain an authentication token.
    finish(observation(response))
    completionHandler(nil)
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    didReceive challenge: URLAuthenticationChallenge,
    completionHandler:
      @escaping @Sendable (
        URLSession.AuthChallengeDisposition, URLCredential?
      ) -> Void
  ) {
    let result = challenge.failureResponse.map(observation) ?? .init(error: .queryFailed)
    finish(result)
    completionHandler(.cancelAuthenticationChallenge, nil)
  }

  func urlSession(
    _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
  ) {
    let code = (error as? URLError)?.code
    let result: DomainError =
      code == .timedOut ? .timedOut : (code == .cancelled ? .cancelled : .queryFailed)
    finish(.init(error: result))
  }
}
