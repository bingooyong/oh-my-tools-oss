import Foundation

public enum LocalInferenceGuardError: Error, Equatable, Sendable {
  case emptyInput
  case emptyOrigins
  case nulByteRejected
  case promptTooLarge(bytes: Int, limit: Int)
  case scanPayloadTooLarge(bytes: Int, limit: Int)
  case secretDetected
  case originBlockedForRemote(ActionOrigin)
  case invalidTrustClassForOrigin(trustClass: GatewayTrustClass, origin: ActionOrigin)
}

public struct LocalInferenceInput: Equatable, Sendable {
  public let systemPrompt: String?
  public let userPrompt: String
  public let contextSnippets: [String]
  public let origins: Set<ActionOrigin>

  public init(
    systemPrompt: String? = nil,
    userPrompt: String,
    contextSnippets: [String] = [],
    origins: Set<ActionOrigin> = [.userLiteral]
  ) {
    self.systemPrompt = systemPrompt
    self.userPrompt = userPrompt
    self.contextSnippets = contextSnippets
    self.origins = origins
  }
}

public struct LocalGuardedPrompt: Equatable, Sendable {
  public let messages: [OpenAIChatMessage]
  public let origins: Set<ActionOrigin>
  public let totalUTF8Bytes: Int

  public init(messages: [OpenAIChatMessage], origins: Set<ActionOrigin>, totalUTF8Bytes: Int) {
    self.messages = messages
    self.origins = origins
    self.totalUTF8Bytes = totalUTF8Bytes
  }
}

/// L0 guardrail for all L1 (on-device) and L2 (remote) inference calls:
/// 1. Enforces <= 16 KiB prompt / <= 64 KiB scan limits & NUL-byte rejection.
/// 2. Runs `ClipboardSecretScanner.shared.firstMatch(in:)` before any prompt is built;
///    hard-blocks with a rule-free `.secretDetected` error.
/// 3. Enforces `ActionOrigin` isolation (`.clipboardFiltered` / `.fileSearch` -> `.onDevice` only).
/// 4. Sanitizes model outputs via `GatewayTextSanitizer.sanitize(_:)`.
public enum LocalInferenceGuard {
  public static let maxPromptBytes = GatewayLimits.maxRequestBytes  // 16 KiB
  public static let maxScanBytes = ClipboardSecretScanner.maximumScanBytes  // 64 KiB

  public static func validateInput(
    _ input: LocalInferenceInput,
    targetTrustClass: GatewayTrustClass
  ) throws -> LocalGuardedPrompt {
    guard !input.origins.isEmpty else {
      throw LocalInferenceGuardError.emptyOrigins
    }
    guard !input.userPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw LocalInferenceGuardError.emptyInput
    }

    // 1. Origin isolation: strict / local-only origins can never leave the device.
    switch targetTrustClass {
    case .unclassified:
      if let first = input.origins.first {
        throw LocalInferenceGuardError.invalidTrustClassForOrigin(
          trustClass: targetTrustClass, origin: first)
      }
      throw LocalInferenceGuardError.emptyOrigins
    case .privateGateway, .publicCloud:
      for origin in input.origins {
        if origin == .fileSearch || origin == .clipboardFiltered {
          throw LocalInferenceGuardError.originBlockedForRemote(origin)
        }
        if origin.sensitiveClass == .strict {
          throw LocalInferenceGuardError.invalidTrustClassForOrigin(
            trustClass: targetTrustClass, origin: origin)
        }
      }
    case .onDevice:
      break
    }

    // 2. NUL rejection and 64 KiB scan bound on every segment.
    var segments: [String] = []
    if let systemPrompt = input.systemPrompt, !systemPrompt.isEmpty {
      segments.append(systemPrompt)
    }
    segments.append(input.userPrompt)
    segments.append(contentsOf: input.contextSnippets)

    var totalScanBytes = 0
    for segment in segments {
      if segment.contains("\0") {
        throw LocalInferenceGuardError.nulByteRejected
      }
      let segmentBytes = segment.utf8.count
      if segmentBytes > maxScanBytes {
        throw LocalInferenceGuardError.scanPayloadTooLarge(bytes: segmentBytes, limit: maxScanBytes)
      }
      totalScanBytes += segmentBytes
      if totalScanBytes > maxScanBytes {
        throw LocalInferenceGuardError.scanPayloadTooLarge(
          bytes: totalScanBytes, limit: maxScanBytes)
      }
    }

    // 3. Hard-block any secret match before building prompt messages.
    for segment in segments {
      if ClipboardSecretScanner.shared.firstMatch(in: segment) != nil {
        throw LocalInferenceGuardError.secretDetected
      }
    }

    // 4. Build combined user content and enforce 16 KiB prompt limit.
    let combinedUserContent: String
    if input.contextSnippets.isEmpty {
      combinedUserContent = input.userPrompt
    } else {
      combinedUserContent = ([input.userPrompt] + input.contextSnippets).joined(separator: "\n\n")
    }

    let systemBytes = input.systemPrompt?.utf8.count ?? 0
    let userBytes = combinedUserContent.utf8.count
    let totalPromptBytes = systemBytes + userBytes
    guard userBytes <= maxPromptBytes, systemBytes <= maxPromptBytes,
      totalPromptBytes <= maxPromptBytes
    else {
      throw LocalInferenceGuardError.promptTooLarge(bytes: totalPromptBytes, limit: maxPromptBytes)
    }

    var messages: [OpenAIChatMessage] = []
    if let systemPrompt = input.systemPrompt, !systemPrompt.isEmpty {
      messages.append(
        try OpenAIChatMessage(role: "system", content: systemPrompt, origins: input.origins))
    }
    messages.append(
      try OpenAIChatMessage(role: "user", content: combinedUserContent, origins: input.origins))

    return LocalGuardedPrompt(
      messages: messages, origins: input.origins, totalUTF8Bytes: totalPromptBytes)
  }

  public static func sanitizeOutput(_ text: String) -> String {
    GatewayTextSanitizer.sanitize(text).replacingOccurrences(of: "\0", with: "")
  }
}
