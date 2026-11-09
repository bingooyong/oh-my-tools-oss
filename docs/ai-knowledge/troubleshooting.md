# Troubleshooting

## Vue Tests Fail With `document is not defined`

Cause: Vitest was started without a browser environment.

Use:

```bash
pnpm --dir apps/web exec vitest run --environment jsdom
```

## Consecutive Account JSON Produces Zero Converted Accounts

Older behavior interpreted top-level `type: oauth` as a CPA provider and skipped the object. Current code detects `platform`, OAuth type, and nested credentials, then preserves the account and wraps it in a sub2api import document. Regression coverage is in `cpa-sub2api-converter.service.test.ts`.

## QR Image Import Fails

Check, in order:

1. File is a supported image and no larger than 10 MB.
2. Header dimensions match decoded dimensions.
3. Source image and decode pixel limits are not exceeded.
4. QR payload is `otpauth://totp/` or a supported Google Authenticator migration URI.
5. Profile is SHA1, six digits, and 30 seconds.

## Full Lint Is Red While Touched Files Are Green

The repository has existing lint debt in command palette, dashboard, workflows, and plugin files. Run targeted ESLint for the files being changed, record the full-lint gap, and do not perform unrelated mass formatting during a scoped feature task.

## Production Build Warnings

Known non-blocking warnings include browser externalization of Node modules, third-party `eval`, large chunks, and oversized assets excluded from PWA precache. Treat new build errors as regressions, but do not misreport these existing warnings as failures.
