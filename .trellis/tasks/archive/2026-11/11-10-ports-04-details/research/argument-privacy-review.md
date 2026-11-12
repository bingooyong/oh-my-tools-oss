# Argument privacy review

## Finding and decision

The original `KERN_PROCARGS2` decoder skipped every NUL after the executable prefix, then read `argc` strings. An empty `argv[0]` is indistinguishable from that padding. With synthetic arguments `["", "--help"]`, skipping NULs makes the first parsed string `--help`; the second can be an environment entry. Default redaction still hid values, but the decoder could not uphold the stronger boundary that environment strings are never parsed.

The parent review explicitly chose conservative display. The supported implementation reads only the native Int32 count header and accepts counts 1–128. It never traverses or decodes any following byte. Each reported argument renders the same constant `[已隐藏]`; previously visible flags are now hidden too. Invalid UTF-8, absent string terminators and empty arguments after the header cannot change the summary because those bytes are not inspected. A missing/invalid count header or an out-of-bounds returned size remains unavailable.

The native call retains its 64 KiB maximum allocation and clears the raw buffer before return, including failure paths. `KERN_PROCARGS2` may return environment bytes inside this bounded temporary storage; none are parsed, published, cached, logged or audited. The summary reports the kernel's count only and is not authoritative argv or process identity. Explicit expansion and the provider's independent native identity rechecks remain required.

This supersedes the earlier research suggestion to walk bounded argv strings; the platform source references remain in the parent task's `research/macos-listener-identity.md`. No real process arguments, environment, tokens or business logs were inspected during this review.

## Regression coverage and verification

`ProcessArgumentPrivacyTests` covers empty `argv[0]` with synthetic environment bytes, formerly visible flags, malformed UTF-8/control bytes, arbitrary suffixes, truncated count headers, invalid counts, bounded storage and maximum count. Header-only buffers intentionally produce a count summary; no claim about argv completeness is made.

The reviewer runs scoped strict Swift formatting and whitespace checks. The main session owns serialized Swift compilation/tests and records fresh results separately; this document does not claim those gates have passed.
