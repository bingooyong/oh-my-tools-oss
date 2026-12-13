import DevPilotPetCore
import Foundation

/// Navigation-only delegate for host apps integrating `DevPilotPetUI`.
/// The pet never executes destructive operations (stop/kill/approve/network); it only navigates.
@MainActor
public protocol PetNavigationDelegate: AnyObject {
  func petDidRequestNavigation(to target: PetNavigationTarget, externalBundleID: String?)
  func petDidRequestOpenSettings()
}
