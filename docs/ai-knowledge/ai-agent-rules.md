# AI Agent Rules

1. Read `AGENTS.md` and `HANDOFF.md` before modifying the 2FA or account converter tools.
2. Preserve the dirty worktree and never revert files just because they are unrelated to the active task.
3. Do not write real OAuth credentials, cookies, session values, passwords, TOTP seeds, or exported account bundles into repository artifacts.
4. Keep `/2fa` and `/cpa-sub2api-converter` browser-local. New network behavior requires explicit product and security review.
5. Keep `/otp-generator` separate from `/2fa`.
6. Password fields in pipe-delimited 2FA input must never reach the account model, browser storage, UI output, logs, or exports.
7. Do not silently overwrite corrupt or unsupported 2FA storage. Preserve it until the user confirms reset.
8. Preserve unknown fields on already-valid sub2api account objects.
9. Use jsdom for Vue unit tests and synthetic values for credential-related fixtures.
10. Report repository-wide lint debt separately from touched-file lint; do not claim checks passed unless freshly verified.
