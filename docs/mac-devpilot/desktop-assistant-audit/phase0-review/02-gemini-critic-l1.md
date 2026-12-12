# Cross-Family Read-Only Audit: Desktop Assistant Phase 0 — Lane L1 (`DiagnosticRedactor`)

- **Critic**: Gemini (different model family from L1 author GPT / Codex)
- **Reviewed diff**: `git diff ddd3e63..bingooyong/p0-redactor` (commit `fb8687a`)
- **Spec**: `l1.md` (EXP-06: linear-time `DiagnosticRedactor`, `< 100 ms` on 4/8/64 KiB adversarial input, behaviour-preserving, `>= 10` new exact-output equivalence cases)

## L1: REVISE

```json
[
  {
    "id": "CR-L1-001",
    "lane": "L1",
    "severity": "High",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:99",
    "issue": "redactURLs corrupts every multibyte UTF-8 sequence outside a URL authority by converting individual UTF-8 bytes to UnicodeScalar (ISO-8859-1 mojibake).",
    "evidence": "[measured] Calling DiagnosticRedactor().redact(\"启动失败: 配置错误 🚀 — 详情\").text on fb8687a returned \"å\\u{0090}\\u{00af}å\\u{008a}¨å¤±è´¥: é\\u{0085}\\u{008d}ç½®é\\u{0094}\\u{0099}è¯¯ ð\\u{009f}\\u{009a}\\u{0080} â\\u{0080}\\u{0094} è¯¦æ\\u{0083}\\u{0085}\" instead of preserving the original UTF-8 text; \"访问 https://example.com/文档/测试?token=abc 失败\" also had both leading Chinese text and the URL path mangled. Lines 99, 101, and 108 call output.append(Character(UnicodeScalar(bytes[i]))).",
    "fix": "Accumulate raw UTF-8 bytes into [UInt8] (or slice valid UTF-8 byte spans) and decode once with String(decoding: outBytes, as: UTF8.self), never casting UTF-8 bytes through UnicodeScalar."
  },
  {
    "id": "CR-L1-002",
    "lane": "L1",
    "severity": "High",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:82",
    "issue": "redactKeyValues leaks almost all compound/prefixed credential key names that the old implementation redacted.",
    "evidence": "[measured] Compared against ddd3e63 on fb8687a, all 10 of these inputs were redacted by the old regex but leaked verbatim by the new scanner: DB_PASSWORD=supersecretvalue, CLIENT_SECRET=topsecret123, GITHUB_TOKEN=ghp_example1234567890, auth_token: abcdef12345, aws_secret_access_key=wJalrXUtnFEMI, user_session=sid-99887766, jwt_secret=mysecret, mypassword=hunter2, oauth_refresh_token=rt_999999, and {\"client_secret\": \"s3cr3t\", \"ok\": true}. Line 82 only checks exact membership in 11 bare names plus hasSuffix(\"_api_key\"), whereas the old pattern matched any [a-z][a-z0-9_-]* prefix before api[_-]?key|access[_-]?token|refresh[_-]?token|token|secret|password|session|key.",
    "fix": "Restore full suffix matching on ASCII-lowercased [a-z][a-z0-9_-]* keys ending in api_key, apikey, api-key, access_token, accesstoken, access-token, refresh_token, refreshtoken, refresh-token, token, secret, password, session, or key (matching the ddd3e63 semantics)."
  },
  {
    "id": "CR-L1-003",
    "lane": "L1",
    "severity": "High",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:100",
    "issue": "redactURLs still has O(N^2) quadratic worst-case runtime on inputs containing '.' or '+' runs (such as reverse-DNS identifiers), blowing past the 100 ms EXP-06 budget by > 200x.",
    "evidence": "[measured] On fb8687a (Debug build), 64 KiB adversarial inputs measured: dot-run-64k (\"a.\" * 32768) = 23480.92 ms, plus-run-64k (\"a+\" * 32768) = 23274.92 ms, reverse-dns-64k (\"com.apple.dev.\" * 4680) = 12703.19 ms. Because '.' and '+' are not isKeyByte but are isSchemeByte, every byte after '.'/'+' passes the line 99 guard, scans to the end of the buffer on line 100, fails the '://' check on line 101, and rewinds i = start + 1.",
    "fix": "Do not rewind across a failed scheme scan: when bytes[start..<i] fails to be followed by '://', emit the entire scanned span bytes[start..<i] at once and advance i to that position (not start + 1), or search forward for '://' and walk backward only across contiguous scheme bytes [a-zA-Z0-9+.-] (capped by a short scheme bound or never crossing the previous '://')."
  },
  {
    "id": "CR-L1-004",
    "lane": "L1",
    "severity": "High",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:69",
    "issue": "redactKeyValues uses Swift Character splitting on \"\\n\", which does not split CRLF (\"\\r\\n\") grapheme clusters, causing a secret on one CRLF line to erase all subsequent lines of the document.",
    "evidence": "[measured] On fb8687a, DiagnosticRedactor().redact(\"password=secret\\r\\nnext=ok\\r\\n\").text returned \"password=<redacted>\" (dropping \"\\r\\nnext=ok\\r\\n\" completely), whereas ddd3e63 returned \"password=<redacted>\\r\\nnext=ok\\r\\n\".",
    "fix": "Scan lines at the UTF-8 byte level (splitting on 0x0A LF and preserving any trailing 0x0D CR before LF on redacted lines) so CRLF documents split per line and retain trailing lines and line endings."
  },
  {
    "id": "CR-L1-005",
    "lane": "L1",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/DiagnosticRedactor.swift:106",
    "issue": "URL redaction diverges from ddd3e63 semantics on userinfo placeholder, fragment boundaries, empty query strings, and scheme start characters.",
    "evidence": "[measured] On fb8687a vs ddd3e63: (1) \"https://alice:s3cr3t@example.com/api\" -> \"https://example.com/api\" (drops \"<redacted>\", old was \"https://<redacted>example.com/api\"); (2) \"https://example.com/path#frag?notquery=1\" -> \"https://example.com/path#frag?<redacted>\" (line 108 does not stop at '#'); (3) \"https://example.com/path?\" -> \"https://example.com/path?<redacted>\" (old left bare '?' untouched); (4) \"123://user:pass@host/path\" was matched as a URL scheme (old required leading ASCII letter [a-zA-Z]).",
    "fix": "Require schemes to start with ASCII [a-zA-Z], emit \"<redacted>\" when stripping userinfo (matching ddd3e63), stop path scanning at '#' (0x23) as well as whitespace and '?', and only redact a query when at least one non-whitespace non-'#' byte follows '?'."
  },
  {
    "id": "CR-L1-006",
    "lane": "L1",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Tests/DevPilotCoreTests/RedactionTests.swift:1",
    "issue": "Spec-required >= 10 new exact-output equivalence cases were not added to RedactionTests.swift, and DiagnosticRedactorPerformanceTests missed the '.'/'+' reverse-DNS quadratic path.",
    "evidence": "[measured] git show --stat fb8687a modifies only DiagnosticRedactor.swift and DiagnosticRedactorPerformanceTests.swift (0 changes in RedactionTests.swift). DiagnosticRedactorPerformanceTests passed in 0.125 s on fb8687a while 64 KiB reverse-DNS input took 12703.19 ms.",
    "fix": "Add >= 10 exact-output equivalence tests in RedactionTests.swift covering compound keys, quoted JSON keys, Authorization/Cookie headers, URL userinfo/query/fragment, multibyte UTF-8/emoji, and CRLF; add dot-run, plus-run, and reverse-DNS 64 KiB inputs to DiagnosticRedactorPerformanceTests.swift."
  }
]
```

## Summary

L1: REVISE (4 High, 2 Med). The rewrite introduced UTF-8 mojibake on all non-ASCII text, leaked prefixed/compound secret keys (`DB_PASSWORD`, `CLIENT_SECRET`, `GITHUB_TOKEN`, etc.), erased subsequent lines on CRLF inputs, and left an `O(N^2)` quadratic scan in `redactURLs` (`[measured]` `23480.92 ms` on 64 KiB `"a."` runs and `12703.19 ms` on reverse-DNS text vs the `100 ms` EXP-06 gate). Return to L1 author (Codex GPT) on `bingooyong/p0-redactor` for Round 1 fixes, then re-verify with a full differential + performance pass.

## Round 2

### L1: APPROVE

```json
[]
```

Verified commit `834af2f` on `bingooyong/p0-redactor` in an isolated `/tmp` worktree against `ddd3e63` using a 28-case differential suite plus 10 adversarial 64 KiB inputs:
- All 6 Round 1 findings (`CR-L1-001`..`CR-L1-006`) are fixed: `[measured]` 27/28 differential cases match `ddd3e63` byte-for-byte (UTF-8 Chinese/emoji, URL paths/userinfo/empty-query/fragment, all compound env & quoted JSON keys, CRLF multiline preservation, numeric scheme rejection); the single difference (`https://u:p@extra@host/path`) is strictly safer (`https://<redacted>host/path` instead of leaking `extra@` when a password contains `@`).
- `[measured]` All 10 adversarial 64 KiB inputs finish well under the `100 ms` EXP-06 gate (best of 3, Debug build): `dot-run-64k` `9.79 ms` (was `23480.92 ms`), `plus-run-64k` `9.68 ms` (was `23274.92 ms`), `reverse-dns-64k` `6.48 ms` (was `12703.19 ms`), `colon-slash-64k` `30.39 ms`, `many-at-64k` `9.38 ms`, `many-q-64k` `3.62 ms`, `long-scheme-then-url` `8.92 ms`, `key-spaces-64k` `7.74 ms`, `key-quotes-64k` `9.02 ms`, `crlf-lines-64k` `34.99 ms`.
- Focused `RedactionTests` + `DiagnosticRedactorPerformanceTests` pass (`18` tests, `-warnings-as-errors`), including `>= 10` new exact-output equivalence cases and 6 new 64 KiB adversarial timing assertions.

