# Chrome URL opening: official API evidence

Research date: 2026-11-28. Read-only research; no browser, service or application was launched.

## Verified APIs

- `NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") -> URL?` finds the registered Chrome application. Apple documents `nil` when no app has that identifier, and heuristic selection when several copies share it. Handle `nil` with a fixed user-facing missing-Chrome message. The installed Chrome application's public `Info.plist` confirms `CFBundleIdentifier = com.google.Chrome`; that is a local snapshot, not a guarantee of future installation.
- `NSWorkspace.open(_:withApplicationAt:configuration:completionHandler:)` opens the supplied URLs asynchronously in the explicitly selected application. It is available since macOS 10.15, so macOS 14 is supported. The Swift interface also offers `open(_:withApplicationAt:configuration:) async throws -> NSRunningApplication`.
- A plain `NSWorkspace.open(url)` instead uses the URL scheme's default handler, so it does not implement an explicit Chrome action.
- The completion-handler variant is `@Sendable` and Apple says it executes on a concurrent queue. Convert success/failure to a small value and hop to `MainActor` before changing observable UI state. The async throwing overload is simpler for a main-actor controller and compiles under the project's Swift 6 requirements.
- `NSWorkspace.OpenConfiguration.activates` defaults to `true`; reusing a running app is the default (`createsNewApplicationInstance = false`). `promptsUserIfNeeded` defaults to `true`; setting it to `false` lets the app present a bounded fixed error instead of waiting for AppKit error/authentication UI. Apple notes Gatekeeper UI is not affected by that option.

## Minimal implementation shape

Keep side effects in the app controller/action layer and keep URL projection in Core. The caller supplies only a URL already accepted by the existing loopback HTTP(S) policy. A Chrome action should use the explicit application API; absence/failure should produce a fixed message without logging arbitrary `NSError` content or silently changing the default browser.

```swift
@MainActor
func openChrome(_ url: URL, workspace: NSWorkspace = .shared) async throws {
  guard let chrome = workspace.urlForApplication(withBundleIdentifier: "com.google.Chrome") else {
    throw BrowserOpenError.chromeNotInstalled
  }
  let configuration = NSWorkspace.OpenConfiguration()
  configuration.activates = true
  configuration.promptsUserIfNeeded = false
  _ = try await workspace.open(
    [url], withApplicationAt: chrome, configuration: configuration)
}
```

No shell, `Process`, AppleScript, browser automation permission, browser-default change, Chrome arguments or environment injection is required. Resolve the app at action time so installation changes do not need polling. Opening a URL is navigation only: API success does not prove HTTP health, ownership, successful authentication or a loaded page.

## Sources

- [Apple: urlForApplication(withBundleIdentifier:)](https://developer.apple.com/documentation/appkit/nsworkspace/urlforapplication(withbundleidentifier:)) — fetched the official documentation JSON; return value and threading discussion verified.
- [Apple: open(_:withApplicationAt:configuration:completionHandler:)](https://developer.apple.com/documentation/appkit/nsworkspace/open(_:withapplicationat:configuration:completionhandler:)) — fetched the official documentation JSON; async overload, concurrent callback and macOS 10.15 availability verified.
- [Apple: NSWorkspace.OpenConfiguration](https://developer.apple.com/documentation/appkit/nsworkspace/openconfiguration).
- Local public SDK header: `/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/System/Library/Frameworks/AppKit.framework/Headers/NSWorkspace.h`, lines 36–46, 113–117 and 150–180. It confirms missing-app semantics, concurrent completion and option defaults.

## Validation and limits

A temporary source containing the main-actor async implementation above, substituting a synthetic `NSError` for the example domain error, passed:

```text
xcrun swiftc -typecheck -swift-version 6 -strict-concurrency=complete -warnings-as-errors -target arm64-apple-macos14.0 /tmp/devpilot-browser-api-reference.swift
exit code: 0
```

This proves compilation against the installed SDK. Actual Chrome opening/failure handling and native button interaction still require implementation-specific tests or separately recorded UI verification.
