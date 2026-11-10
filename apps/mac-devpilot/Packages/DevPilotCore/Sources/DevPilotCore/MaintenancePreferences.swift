import Combine
import CoreFoundation
import Foundation

public struct MaintenancePreferences: Equatable, Sendable {
  public var showColima: Bool
  public var showDsh: Bool
  public var autoStartColima: Bool
  public var autoStartDsh: Bool
  public var dshWorkingDirectory: String
  public var dshSkipBuild: Bool

  public init(
    showColima: Bool = true, showDsh: Bool = true,
    autoStartColima: Bool = false, autoStartDsh: Bool = false,
    dshWorkingDirectory: String = DshLaunchRecipe.defaultWorkingDirectory().path,
    dshSkipBuild: Bool = true
  ) {
    self.showColima = showColima
    self.showDsh = showDsh
    self.autoStartColima = autoStartColima
    self.autoStartDsh = autoStartDsh
    self.dshWorkingDirectory = dshWorkingDirectory
    self.dshSkipBuild = dshSkipBuild
  }
}

@MainActor
public final class MaintenancePreferencesStore: ObservableObject {
  @Published public var values: MaintenancePreferences {
    didSet { persist() }
  }
  @Published public private(set) var configurationErrorMessage: String?

  private let preferences: UserDefaults
  private let supportedVersion: Bool

  public init(preferences: UserDefaults = .standard) {
    self.preferences = preferences
    let version = preferences.object(forKey: Keys.version)
    supportedVersion =
      version == nil
      || ((version as? NSNumber).map {
        CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue == 1
      } ?? false)
    let directoryObject = preferences.object(forKey: Keys.directory)
    let directory =
      directoryObject == nil
      ? DshLaunchRecipe.defaultWorkingDirectory().path : directoryObject as? String ?? ""
    let skipObject = preferences.object(forKey: Keys.skipBuild)
    let validSkipBuild = skipObject == nil || Self.boolean(skipObject) != nil
    let requestedDshStartup = Self.boolean(preferences.object(forKey: Keys.autoStartDsh)) ?? false
    let completeStartupConfiguration =
      !requestedDshStartup || (directoryObject is String && Self.boolean(skipObject) != nil)
    let validDirectory =
      (try? DshLaunchConfiguration(workingDirectory: directory)) != nil && validSkipBuild
      && completeStartupConfiguration
    values = MaintenancePreferences(
      showColima: Self.boolean(preferences.object(forKey: Keys.showColima)) ?? true,
      showDsh: Self.boolean(preferences.object(forKey: Keys.showDsh)) ?? true,
      autoStartColima: supportedVersion
        && (Self.boolean(preferences.object(forKey: Keys.autoStartColima)) ?? false),
      autoStartDsh: supportedVersion && validDirectory && requestedDshStartup,
      // Retain invalid data as an invalid value, not a substituted executable directory.
      dshWorkingDirectory:
        supportedVersion && validSkipBuild && completeStartupConfiguration ? directory : "",
      dshSkipBuild: Self.boolean(skipObject) ?? true)
    configurationErrorMessage =
      !supportedVersion
      ? "设置版本不受支持，自动启动已关闭。"
      : !validDirectory ? "dsh 启动设置无效，请重新保存工作目录。" : nil
  }

  public func dshConfiguration() throws -> DshLaunchConfiguration {
    guard supportedVersion else { throw DshLifecycleError.invalidConfiguration }
    return try DshLaunchConfiguration(
      workingDirectory: values.dshWorkingDirectory, skipBuild: values.dshSkipBuild)
  }

  public func saveDshConfiguration(workingDirectory: String, skipBuild: Bool) throws {
    guard supportedVersion else { throw DshLifecycleError.invalidConfiguration }
    let configuration = try DshLaunchConfiguration(
      workingDirectory: workingDirectory, skipBuild: skipBuild)
    var updated = values
    updated.dshWorkingDirectory = configuration.workingDirectory.path
    updated.dshSkipBuild = configuration.skipBuild
    values = updated
  }

  private func persist() {
    guard supportedVersion else {
      var disabled = values
      disabled.autoStartColima = false
      disabled.autoStartDsh = false
      disabled.dshWorkingDirectory = ""
      if values != disabled { values = disabled }
      return
    }
    preferences.set(1, forKey: Keys.version)
    preferences.set(values.showColima, forKey: Keys.showColima)
    preferences.set(values.showDsh, forKey: Keys.showDsh)
    preferences.set(values.autoStartColima, forKey: Keys.autoStartColima)
    guard let configuration = try? dshConfiguration() else {
      // Disable startup, preserving corrupt persisted execution fields until explicit repair.
      preferences.set(false, forKey: Keys.autoStartDsh)
      configurationErrorMessage = "dsh 启动设置无效，请重新保存工作目录。"
      if values.autoStartDsh { values.autoStartDsh = false }
      return
    }
    preferences.set(configuration.workingDirectory.path, forKey: Keys.directory)
    preferences.set(configuration.skipBuild, forKey: Keys.skipBuild)
    preferences.set(values.autoStartDsh, forKey: Keys.autoStartDsh)
    configurationErrorMessage = nil
  }

  private static func boolean(_ object: Any?) -> Bool? {
    guard let number = object as? NSNumber,
      CFGetTypeID(number) == CFBooleanGetTypeID()
    else { return nil }
    return number.boolValue
  }

  private enum Keys {
    static let version = "devpilot.maintenance.version"
    static let showColima = "devpilot.show.colima"
    static let showDsh = "devpilot.show.dsh"
    static let autoStartColima = "devpilot.autostart.colima"
    static let autoStartDsh = "devpilot.autostart.dsh"
    static let directory = "devpilot.dsh.workingDirectory"
    static let skipBuild = "devpilot.dsh.skipBuild"
  }
}
