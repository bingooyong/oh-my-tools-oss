import Foundation

public enum ClipboardTransformStep: Codable, Equatable, Hashable, Sendable {
  case text(ClipboardTextTransform)
  case cleanURL(extraTrackingParameters: [String] = [])

  public var title: String {
    switch self {
    case .text(let transform):
      transform.title
    case .cleanURL(let extraTrackingParameters):
      extraTrackingParameters.isEmpty ? "净化链接" : "净化链接（含 \(extraTrackingParameters.count) 个自定义参数）"
    }
  }
}

public struct ClipboardTransformRecipe: Identifiable, Codable, Equatable, Sendable {
  public static let minimumSteps = 1
  public static let maximumSteps = 6
  public static let maximumBytes = ClipboardCapturePolicy.maximumTextBytes

  public enum Failure: LocalizedError, Equatable, Sendable {
    case invalidStepCount
    case invalidRecipe
    case emptyInput
    case emptyOutput
    case inputTooLarge
    case outputTooLarge
    case nulCharacter
    case invalidURL
    case stepFailed(String)
    case credentialDetected

    public var errorDescription: String? {
      switch self {
      case .invalidStepCount: "转换配方必须包含 1 到 6 个步骤。"
      case .invalidRecipe: "转换配方名称或标识不能为空。"
      case .emptyInput: "没有可转换的文本。"
      case .emptyOutput: "转换结果为空。"
      case .inputTooLarge: "原文超过 64 KiB，无法转换。"
      case .outputTooLarge: "转换结果超过 64 KiB。"
      case .nulCharacter: "文本含有 NUL 字符，无法转换。"
      case .invalidURL: "当前文本不是有效的 HTTP/HTTPS 链接，无法净化。"
      case .stepFailed(let message): message
      case .credentialDetected: "转换结果疑似含有凭据，已阻止输出。"
      }
    }
  }

  public let id: String
  public let name: String
  public let steps: [ClipboardTransformStep]

  public init(id: String, name: String, steps: [ClipboardTransformStep]) {
    self.id = id
    self.name = name
    self.steps = steps
  }

  public var isValid: Bool {
    (Self.minimumSteps...Self.maximumSteps).contains(steps.count)
      && !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  public static let builtIn: [ClipboardTransformRecipe] = [
    ClipboardTransformRecipe(
      id: "clean-url-trim",
      name: "净化链接并去空白",
      steps: [.text(.trim), .cleanURL()]
    ),
    ClipboardTransformRecipe(
      id: "collapse-unique-lines",
      name: "合并空行并去重",
      steps: [.text(.collapseBlankLines), .text(.uniqueLines)]
    ),
    ClipboardTransformRecipe(
      id: "trim-single-line",
      name: "去空白并合并单行",
      steps: [.text(.trim), .text(.singleLine)]
    ),
    ClipboardTransformRecipe(
      id: "trim-json-pretty",
      name: "去空白并美化 JSON",
      steps: [.text(.trim), .text(.jsonPretty)]
    ),
    ClipboardTransformRecipe(
      id: "trim-lowercase",
      name: "去空白并转小写",
      steps: [.text(.trim), .text(.lowercase)]
    ),
  ]

  public func apply(to input: String) throws -> String {
    guard (Self.minimumSteps...Self.maximumSteps).contains(steps.count) else {
      throw Failure.invalidStepCount
    }
    guard isValid else {
      throw Failure.invalidRecipe
    }
    guard !input.isEmpty else { throw Failure.emptyInput }
    guard input.utf8.count <= Self.maximumBytes else { throw Failure.inputTooLarge }
    guard !input.utf8.contains(0) else { throw Failure.nulCharacter }

    var current = input
    for step in steps {
      switch step {
      case .text(let transform):
        do {
          current = try transform.apply(current)
        } catch let failure as ClipboardTextTransform.Failure {
          throw Self.mapTransformFailure(failure)
        }
      case .cleanURL(let extraTrackingParameters):
        guard
          let result = URLCleanerEngine.clean(
            current,
            extraTrackingParameters: Set(extraTrackingParameters)
          )
        else {
          throw Failure.invalidURL
        }
        current = result.cleaned
      }

      guard !current.isEmpty else { throw Failure.emptyOutput }
      guard current.utf8.count <= Self.maximumBytes else { throw Failure.outputTooLarge }
      guard !current.utf8.contains(0) else { throw Failure.nulCharacter }
    }

    guard ClipboardSecretScanner.shared.firstMatch(in: current) == nil else {
      throw Failure.credentialDetected
    }
    return current
  }

  private static func mapTransformFailure(_ failure: ClipboardTextTransform.Failure) -> Failure {
    switch failure {
    case .emptyInput: .emptyInput
    case .emptyOutput: .emptyOutput
    case .inputTooLarge: .inputTooLarge
    case .outputTooLarge: .outputTooLarge
    case .nulCharacter: .nulCharacter
    case .credentialDetected: .credentialDetected
    case .invalidJSON, .jsonTooDeep, .invalidURL, .invalidBase64, .invalidUTF8:
      .stepFailed(failure.errorDescription ?? "转换步骤执行失败。")
    }
  }
}
