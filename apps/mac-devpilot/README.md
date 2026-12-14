# Mac DevPilot

Mac DevPilot is a native macOS menu bar app for managing Colima profiles, YAML-defined tmux services and local TCP listeners. Native Settings covers login and per-service startup, the service catalog, clipboard history, Smart Break, and the command workbench. Per-service startup defaults off. The bundled Runner handles authenticated managed launches over a private Unix socket. See the [feature and architecture overview](docs/DEV-PILOT-OVERVIEW.zh-CN.md) for file search, Alfred workflow import, and gateway setup.

Requires macOS 14+, Xcode with Swift 6, and Python 3 for local verification records. Yams 6.2.2 is pinned to an exact source revision; its bundled libyaml event parser bounds YAML complexity before typed decoding. The first build retrieves this dependency. Later Xcode builds share the local package checkout.

## Local development

From the repository root:

```sh
apps/mac-devpilot/scripts/doctor.sh
apps/mac-devpilot/scripts/verify.sh scaffold
apps/mac-devpilot/scripts/build-app.sh --configuration Debug --local
open apps/mac-devpilot/build/MacDevPilot.app
```

`scaffold` runs Core tests, Debug/Release builds for arm64/x86_64 and bundle/helper rejection checks. Both `smoke` and `bundle` avoid launching the service-capable App because saved startup preferences can perform actions. The separate fake-backed native settings harness verifies window presentation and Stop confirmation without real services or login registration.

The local package is universal and ad-hoc signed. It is not Developer ID signed, notarized or ready for external distribution. A previously built local package is retained inside a `build/local-package.*` directory when replaced.

Individual checks:

```sh
apps/mac-devpilot/scripts/verify.sh unit
apps/mac-devpilot/scripts/verify.sh build
apps/mac-devpilot/scripts/verify.sh bundle
apps/mac-devpilot/scripts/verify.sh smoke
python3 apps/mac-devpilot/scripts/verify-settings-window.py
```

`verify-settings-window.py` requires the Debug Core library and a logged-in macOS GUI session. Production `native-ui` is BLOCKED before App launch until a separate fake target can drive the menu bar safely; its target can still be compiled. `verify.sh all`, `contract`, `integration` and `ui` deliberately return BLOCKED until their full suites exist. Passing scaffold verification does not pass G-01–G-12 for the finished product.

## Structure and evidence

- `Apps/MacDevPilot/`: SwiftUI/AppKit application and resources.
- `Packages/DevPilotCore/`: local Swift package; package-owned tests live inside this package, as required by SwiftPM.
- `Tools/DevPilotRunner/`: helper, embedded into `Contents/Helpers/DevPilotRunner`.
- `Tests/`: application-level tests and test-layout guidance.
- `scripts/`: read-only doctor, build, evidence recorder, bundle checks and isolated native settings harness.
- `build/evidence/`: actual argv, UTC timestamp, OS/architecture, exit code, log hash and output for each verification command; generated locally and ignored by Git.
- `docs/`: project documentation and recorded milestone evidence.

See the [Mac DevPilot documentation index](../../docs/mac-devpilot/README.md) for usage, architecture, and verification records. The [Trellis plan](../../docs/mac-devpilot/TRELLIS-PLAN.md) tracks dependencies, acceptance criteria, and remaining work.

Existing `dshweb`/3080 processes remain external. Never reuse the user's dsh startup helper or infer ownership from a session name/port. See [maintenance features](docs/MAINTENANCE.md) for behavior and the startup recipe. Read `docs/SECURITY.md` before implementing additional lifecycle operations.
