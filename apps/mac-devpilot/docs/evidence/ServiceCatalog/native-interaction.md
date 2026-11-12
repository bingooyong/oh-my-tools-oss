# Service catalog native observation

2026-11-12, CUA on the isolated synthetic SettingsHarness; no live service or user configuration.

- Observed the real retained 800×680 Settings window with General / Services / Ports tabs.
- Searched by service ID, selected the tmux service, edited its synthetic display-name draft, switched to a Colima profile, and returned. The unsaved draft remained and Save was enabled; trust stayed disabled while dirty.
- Observed masked arguments and environment values. The Colima entry reused the same service detail surface with a profile field.
- Closed Settings and observed the real ServiceMenuView hosted in the fixture's ordinary AppKit window. Clicked the synthetic service Stop button; an in-panel confirmation appeared, Cancel held initial focus, and the background content was removed from the accessible tree.
- The ten-minute fixture lifetime expired before the attempted CUA Escape. No CUA cancellation/confirmation or actual menu-bar hit-test is claimed. Programmatic native stop/cancel/keyboard checks passed independently in `catalog-native-interactive.json`.
- VoiceOver speech remains deferred at the user's request. No fixture process remained after expiration.

Tool transcript contains the actual UI screenshots; the copied `previews/` images are programmatic synthetic previews and are labelled separately.
