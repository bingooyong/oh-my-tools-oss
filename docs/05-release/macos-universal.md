# macOS Universal builds

ToolDock ships a **universal** macOS application:

| Slice | Target triple |
| --- | --- |
| Apple Silicon | `aarch64-apple-darwin` |
| Intel | `x86_64-apple-darwin` |

One `.app` / `.dmg` runs on both architectures.

## Local

```bash
./scripts/build-macos-universal.sh
# or
pnpm desktop:build:universal
```

Requirements:

- Xcode CLT / macOS SDK
- `rustup target add aarch64-apple-darwin x86_64-apple-darwin`

Artifacts typically appear under:

```text
apps/desktop/src-tauri/target/universal-apple-darwin/release/bundle/macos/ToolDock.app
apps/desktop/src-tauri/target/universal-apple-darwin/release/bundle/dmg/
```

Verify:

```bash
lipo -info apps/desktop/src-tauri/target/universal-apple-darwin/release/bundle/macos/ToolDock.app/Contents/MacOS/tooldock
# expected: architectures: x86_64 arm64
```

## CI

Tag pushes (`v*`) run `.github/workflows/release.yml` on `macos-14` with both targets and `tauri build --target universal-apple-darwin`.

## Non-goals

Windows and Linux desktop shells are intentionally out of scope for the menu-bar product surface.
