# Reusable Patterns

## Secret-Safe Regression Tests

Use synthetic account names, token-shaped placeholders, and deterministic Base32 seeds. Never paste operator-provided credentials into fixtures, snapshots, logs, or docs.

## Mixed Prose And JSON Input

Try whole-document JSON first, then NDJSON, then a string-aware balanced-bracket JSON sequence scanner. This accepts copied instruction blocks without brittle marker-specific parsing.

## Preserve Already-Normalized Records

Before converting a record, detect whether it already satisfies the destination schema. If so, validate the minimum required fields and preserve unknown fields; otherwise use the normal source conversion path.

## Local Credential Tools

- Keep parsing, generation, image decoding, and storage in the browser.
- Bound file bytes, dimensions, pixels, and decoded payload counts.
- Never retain password columns that were only used to locate a seed.
- Require explicit confirmation before plaintext export or destructive reset.
- Treat origin-scoped browser storage as recoverable convenience, not a vault.

## Verification Order

Run the narrow regression first, then jsdom unit tests, typecheck, targeted lint, production build, and `git diff --check`. Run Playwright for user-facing import, persistence, and responsive workflows before release.
