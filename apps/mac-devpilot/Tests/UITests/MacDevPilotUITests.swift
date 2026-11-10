import XCTest

@MainActor
final class MacDevPilotUITests: XCTestCase {
  func testMenuBarSettingsAndAccessoryActivation() {
    // Never launch the production bundle here: its saved preferences may opt into
    // real service startup even when no other App instance is running.
    XCTFail(
      """
      BLOCKED: menu-bar UI automation needs a dedicated fake-backed test App. \
      Run scripts/verify-settings-window.py for the isolated native settings and \
      Stop-confirmation harness. This target is currently compile-only; a run \
      must not pass or mutate real services.
      """)
  }
}
