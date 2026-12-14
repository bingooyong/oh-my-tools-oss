# Native architecture

[The reviewed technical design](../../../.trellis/tasks/11-09-mac-devpilot/design.md) defines the App/Core/Runner boundaries. [ADR-001](../../../docs/mac-devpilot/planning/ADR/001-swift-native.md) records SwiftUI/AppKit and minimum-platform choices.

The Xcode project builds the app and the Runner, which is embedded in `Contents/Helpers`. The app uses DevPilotCore for configuration, process identity checks, and service coordination. Runner starts validated managed services after the app issues and consumes single-use authorization over an authenticated Unix socket. SwiftUI views delegate operations to the app coordinators. See the [feature and architecture overview](DEV-PILOT-OVERVIEW.zh-CN.md).

SwiftPM test sources live under `Packages/DevPilotCore/Tests/`, because SwiftPM requires target sources within the package root. Root `Tests/` is reserved for App/integration test layout. Both sets must be attached to real test targets before claiming coverage.

The Xcode project is maintained directly, without XcodeGen or another implicit build dependency. CI compiles Debug/Release for arm64/x86_64; local verification separately launches the native architecture. Cross-compilation is not Intel/macOS 14 runtime validation.
