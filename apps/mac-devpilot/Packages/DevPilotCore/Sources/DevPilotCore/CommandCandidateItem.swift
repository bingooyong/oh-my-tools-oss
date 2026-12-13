import Foundation

/// Secondary action executed via Command-Return in the unified Quick Command HUD.
public enum CommandSecondaryAction: Equatable, Sendable {
  case none
  case revealInFinder
  case copyPath
  case copyAlternate(value: String, label: String, isSecretTransient: Bool = false)
  case openSettings(String)
  case insertCommand(String)
}

/// Alfred Script-Filter-inspired unified candidate row shared by built-in micro-tools,
/// file search, workflows, translation, and quick catalog shortcuts.
public struct CommandCandidateItem: Identifiable, Equatable, Sendable {
  public let id: String
  public let title: String
  public let subtitle: String
  public let badge: String?
  public let icon: String
  public let copyValue: String?
  public let isSecretTransient: Bool
  public let secondaryAction: CommandSecondaryAction
  public let fileResult: FileSearchResultDTO?
  public let insertCommandText: String?

  public init(
    id: String,
    title: String,
    subtitle: String,
    badge: String? = nil,
    icon: String,
    copyValue: String? = nil,
    isSecretTransient: Bool = false,
    secondaryAction: CommandSecondaryAction = .none,
    fileResult: FileSearchResultDTO? = nil,
    insertCommandText: String? = nil
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.badge = badge
    self.icon = icon
    self.copyValue = copyValue
    self.isSecretTransient = isSecretTransient
    self.secondaryAction = secondaryAction
    self.fileResult = fileResult
    self.insertCommandText = insertCommandText
  }
}
