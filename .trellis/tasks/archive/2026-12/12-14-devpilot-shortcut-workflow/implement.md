# Implementation plan

1. Change the Core workbench default and add legacy-default migration in `CommandPreferencesStore.swift`, with focused tests in `BuiltInToolsAndTranslationTests.swift`.
2. Add `ClipboardHotKey.defaultClipboard`, use it for fresh clipboard preferences, and add focused clipboard preference coverage in the existing App-side test/harness location.
3. Rebind `MacDevPilotApp.swift` clipboard callback to `showClipboard()`, update settings copy and reset labels, and preserve file-search and `/find`/`/wf` behavior.
4. Run focused tests and source checks, then strict `swift-format`, `git diff --check`, and arm64 Debug `xcodebuild`.
5. Dispatch an independent read-only review of the completed diff and fix any verified finding before commit.
