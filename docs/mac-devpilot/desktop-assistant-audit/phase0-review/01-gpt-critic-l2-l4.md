## L2: REVISE

```json
[
  {
    "id": "CR-L2-001",
    "lane": "L2",
    "severity": "High",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardSecretScanner.swift:506",
    "issue": "Credential assignments can bypass the required password/secret/token guard when the value is a long all-lowercase passphrase.",
    "evidence": "[measured] Running the branch scanner directly returned nil for `password=correcthorsebatterystaple`, `secret=longalllowercasevalue`, and `token=aaaaaaaaaaaaaaaaaaaaaaaa`. `isCredentialValue` only accepts a digit, a strong symbol, or a 20+ character value containing both upper- and lowercase letters, so a non-placeholder passphrase with only lowercase letters is accepted by `permitsText`.",
    "fix": "For credential-name assignments, treat any non-placeholder value meeting the non-trivial length bound as sensitive, including all-lowercase passphrases; retain explicit placeholder and expression exclusions and add regression samples for long lowercase passwords/passphrases."
  },
  {
    "id": "CR-L2-002",
    "lane": "L2",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardSecretScanner.swift:181",
    "issue": "The DSN rule rejects username-only PostgreSQL/MySQL-style URLs even though the lane contract calls for DSNs with passwords and the generic username-only URL case was intentionally made acceptable.",
    "evidence": "[measured] The branch scanner returned `Match(rule: dsnCredentials)` for `postgres://alice@db.example.invalid/app`, while it returned nil for `https://git@github.com/example/repo.git` and rejected `https://git:EXAMPLEpass9@example.invalid/path`. The DSN expression is `[...]{1,128}@` with no required `:` or password/token validation, so ordinary passwordless DSNs are false positives and are not covered by the negative corpus.",
    "fix": "Require a password-bearing `user:password@` form for the DSN rule, or apply the same explicit token-shaped username exception used by generic URL userinfo; add passwordless DSN negatives to the corpus."
  },
  {
    "id": "CR-L2-003",
    "lane": "L2",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardSecretScanner.swift:510",
    "issue": "Literal placeholder-looking password userinfo is accepted, so the implementation does not consistently satisfy the requirement that password userinfo remain rejected.",
    "evidence": "[measured] The branch scanner returned nil for `https://git:password@github.com/example/repo.git` and `https://git:secret@github.com/example/repo.git`, but returned `urlUserinfoPassword` for `https://git:EXAMPLEpass9@github.com/example/repo.git`. The validator explicitly exempts `password`, `secret`, `token`, and similar values through `placeholderUserinfoPasswords`; the existing regression only covers the EXAMPLE-shaped value.",
    "fix": "Either reject every colon-form URL userinfo credential as required by the lane contract, or document a narrowly scoped placeholder exception and test it explicitly; do not leave the current behavior implicit."
  }
]
```

The focused L2 suite passes: 152 positives, recall 1.0000; 164 negatives, false-positive rate 0.0000. The measured slowest single-rule scan was 14.54 ms and the slowest 64 KiB adversarial input was 30.95 ms; `Match` contains only a rule identifier and no secret bytes.

## L3: APPROVE

```json
[]
```

The sanitizer performs bounded length arithmetic before slicing, caps the chunk count at 1024, requires IHDR first and a zero-length terminal IEND with no trailing bytes, and drops the specified text-bearing and unknown ancillary chunks while retaining the allow-list. Both PNG fast-path and re-encode paths sanitize before returning `ClipboardImage`; QR detection is inside the detached normalization path and the merged Debug app build passes. The focused L3 suite passes, including malformed PNGs, decode/dimensions, OTP QR rejection, and non-OTP image acceptance; the native harness byte-identity change is a matching test expectation for sanitized bytes.

## L4: REVISE

```json
[
  {
    "id": "CR-L4-001",
    "lane": "L4",
    "severity": "Med",
    "file": "apps/mac-devpilot/scripts/package-release.py:105",
    "issue": "The profile validator accepts whitespace-only or whitespace-padded TeamIdentifier values as real identifiers, allowing a malformed Developer ID/self-signed display record to pass.",
    "evidence": "[measured] Calling `signature_problems` with `Authority=Developer ID Application: Synthetic` plus `TeamIdentifier=   ` returned `[]`; `TeamIdentifier=not set ` also returned `[]`. The code only rejects exact `""` and `"not set"` values without trimming. The same whitespace-only acceptance occurs for the self-signed profile.",
    "fix": "Normalize signature field values with whitespace trimming before validation, then reject blank and case-insensitive `not set` values for developer-id; for self-signed, accept only a trimmed non-empty identifier or the exact documented `not set` value. Add these cases to the unittest matrix."
  }
]
```

The default `adhoc` build path preserves its two `codesign --sign - --timestamp=none` calls and keeps the published `signing` label; identities are quoted, not printed, and certificate profiles fail fast with exit 64. The signing unittest suite passes all 35 tests, including App/Runner/mounted-DMG profile propagation, but it does not cover whitespace normalization in the validator.

## Summary

L2: REVISE; measured performance/corpus gates pass, but assignment and DSN/userinfo edge cases need fixes and regression tests.
L3: APPROVE; bounds, sanitization, QR rejection, detached execution, and merged app compilation are covered and pass.
L4: REVISE; default behavior and fail-fast handling pass, but TeamIdentifier validation is too permissive.

## Round 2

### L2: REVISE

```json
[
  {
    "id": "CR-L2-006",
    "lane": "L2",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardSecretScanner.swift:516",
    "issue": "The metadata exemption still accepts short passphrases as configuration based on their shape alone.",
    "evidence": "[measured] The scanner returned no match for synthetic `token_mode=supersecretpass`, just as it did for `token_mode=production`. The exemption treats alphabetic words of up to 16 characters as configuration and allows separated identifiers up to 32 characters. The same probe rejected `api_key_env_var=mysecretvalue123`, `secret_name=hunter2hunter2`, and `password_hint=correcthorsebatterystaple`.",
    "fix": "Match configuration values against the semantics of each metadata field. For enum fields, exempt known values and add coverage that distinguishes a recognized enum from a short opaque value. Preserve numeric expiry and length settings and recognized backends."
  },
  {
    "id": "CR-L2-007",
    "lane": "L2",
    "severity": "Med",
    "file": "apps/mac-devpilot/Packages/DevPilotCore/Sources/DevPilotCore/ClipboardSecretScanner.swift:234",
    "issue": "The OpenAI and Anthropic provider rules miss standalone key-shaped tokens that match their regexes but contain no digit.",
    "evidence": "[measured] Synthetic standalone legacy and project OpenAI shapes and the unversioned Anthropic shape with letters-only bodies returned no match. The assignment rule caught the corresponding legacy OpenAI and unversioned Anthropic values under explicit API-key names. The versioned Anthropic control matched because its version prefix supplied digits. These tests establish a scanner coverage gap for the declared shapes. Provider acceptance of these synthetic values was not tested.",
    "fix": "Make each provider rule's shape and validator agree. Add standalone letters-only positives for the supported shapes and retain the developer lookalike negatives."
  }
]
```

[measured] At `939653d`, all 14 focused Swift tests passed with warnings as errors. Synthetic corpus: 168 positives, recall 1.0000, and 180 negatives, false-positive rate 0.0000. The slowest 64 KiB scan was 19.33 ms and the slowest single-rule scan was 19.01 ms.

[measured] Round 1 regression inputs passed, including lowercase passphrases, passwordless DSNs, and colon-form userinfo. The coordinator's four secret-shaped assignments were rejected, and the three configuration values and standalone ARN were accepted. The two independent developer-text controls, an environment-variable reference and ordinary prose, were accepted.

### L4: APPROVE

```json
[]
```

[measured] At `da8521b`, all 39 signing tests passed when run from the scripts directory, and `py_compile` passed for `package-release.py`. Direct probes confirmed that both profiles reject spaces and tabs as blank team identifiers and accept a padded identifier. Developer ID rejects padded `not set` and uppercase `NOT SET`. Self-signed accepts both forms.

### Summary

L2: REVISE. Prior regressions pass, with two Medium findings for residual scanner coverage gaps.
L4: APPROVE. TeamIdentifier normalization and profile checks pass.
High findings: 0.
