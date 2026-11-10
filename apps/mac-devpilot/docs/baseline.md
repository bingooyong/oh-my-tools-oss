# Read-only baseline

[DP-00 baseline and evidence](../../../docs/mac-devpilot/planning/baseline.md) was recorded on 2026-11-09 and independently reviewed before DP-01 started.

Build host: macOS 26.6.2 arm64, Xcode 27.2, Swift 6.4.2. Existing Colima default, dshweb session and listener 3080 were observed read-only and remain external to DevPilot.

Pending facts include safe patch semantics, runtime health behavior, dsh-local pnpm resolution and target Intel/macOS 14 runtime checks. They must not be inferred from the scaffold's build results.
