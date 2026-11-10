# Native architecture

[The reviewed technical design](../../../.trellis/tasks/11-09-mac-devpilot/design.md) defines the App/Core/Runner boundaries. [ADR-001](../../../docs/mac-devpilot/planning/ADR/001-swift-native.md) records SwiftUI/AppKit and minimum-platform choices.

DP-01 implements an Xcode App target, a local Core package, and a Runner target copied to `Contents/Helpers`. The helper rejects all launch requests until DP-05 implements ownership and one-shot authorization. Views perform no command execution.

SwiftPM test sources live under `Packages/DevPilotCore/Tests/`, because SwiftPM requires target sources within the package root. Root `Tests/` is reserved for App/integration test layout. Both sets must be attached to real test targets before claiming coverage.

The Xcode project is maintained directly, without XcodeGen or another implicit build dependency. CI compiles Debug/Release for arm64/x86_64; local verification separately launches the native architecture. Cross-compilation is not Intel/macOS 14 runtime validation.
