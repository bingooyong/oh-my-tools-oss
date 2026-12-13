import DevPilotPetCore
import Foundation

@MainActor public protocol PetNavigationDelegate: AnyObject { func petDidRequestNavigation(to target: PetNavigationTarget, externalBundleID: String?); func petDidRequestOpenSettings() }
