# Implementation plan

1. Update `ClipboardSettings` product defaults to capture-on, disk persistence, and `.month` retention.
2. Make invalid-preference recovery explicitly safe with capture disabled, session mode, and timed retention.
3. Configure the P1 `NSSearchField` as a transparent, unbordered input and remove palette well background assignment while retaining text/insertion colors and focus behavior.
4. Add or adjust isolated harness assertions for defaults, explicit legacy preferences, invalid recovery, and search-field appearance/focus.
5. Update `clipboard.md` default-policy contract and document OCR remains off by default.
6. Run focused Swift harnesses, strict formatting/lint, and diff checks. If visual harness infrastructure cannot run in the current environment, record the exact blocked boundary.

Validation commands
- `python3 apps/mac-devpilot/scripts/verify-clipboard-sampler.py`
- `python3 apps/mac-devpilot/scripts/verify-clipboard-preview.py --filters`
- `python3 apps/mac-devpilot/scripts/verify-settings-window.py`
- `xcrun swift-format lint --strict <changed Swift files>`
- `git diff --check`
- targeted `xcodebuild` build for MacDevPilot Debug arm64 with warnings-as-errors

Review gates
- Confirm no production app or real pasteboard is mutated by the tests.
- Confirm explicit user settings remain stable across reload.
- Confirm no new OCR/network behavior is introduced.
