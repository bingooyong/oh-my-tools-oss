# Final evidence consistency review — 2026-11-20

PASS for final claims and evidence classification. No product changes, compilation/test reruns
or real App/service operations were performed by this review.

## Independently recomputed runtime

| Window | Seconds | Samples | CPU mean | CPU peak | ≥45% samples |
| --- | --- | --- | --- | --- | --- |
| Release unopened | 600.025517 | 3482 | 1.079954% | 18.4928% | 0 |
| Release menu created/shown/closed | 600.113735 | 3496 | 0.873168% | 23.8063% | 0 |

Both use PID 84456 with the same process start identity. Means recompute from cumulative
CPU in CSVs, peak/p95/count/final/peak RSS match JSONs and verification.md rounding.
CPU is whole-process CPU normalized to one core, an upper bound on main-thread cost,
not an exclusive main-thread measurement. RSS minute means fluctuate without monotonic
growth; two ten-minute windows do not prove multi-day behavior.

Unopened windows log contains only NSStatusBarWindow. Later logs show the real MenuBarExtra
visible, then retained and invisible, with Settings also hidden. Second sampling began
142.15s after the last recorded target debugger detach. Post-measurement window-state.json
confirms both still hidden; main checked/resumed the exact target after final diagnostics.
The sampler rejects stopped targets. Paused/debugger-contaminated baseline files are explicitly
invalid for idle acceptance and no zero-CPU paused data is promoted.

## Correction found and applied by main

The old 60s PID974 reproduction initially claimed a concurrent Release build. Recorded
Release build ended at about03:08:15, before that03:10:47–03:11:47 sample. Main corrected
verification.md and baseline-running-974.json to uncontrolled host workload and no strict
matched-benchmark claim. This does not change the two separate formal acceptance windows.

## State and provenance

- All four source/test hashes still equal the earlier scoped code review.
- Installed/rollback executable hashes match delivery.json.
- Final config.yaml/trust/service-preference hashes match pre-install.
- Five native command wrapper output hashes match actual logs: settings/Ports/SmartBreak exit0;
  managed-runtime and identical retry exit1.
- Managed LLDB fields are allVisible, partial, malformedRecord, isStale=false, submitted=false,
  queryFailed, host exit1. Diagnostic completion is not harness success.
- AC1–AC6 PASS, AC7 PARTIAL and task in_progress are consistent across task/acceptance/verification.
  Exact malformed scan-record compatibility remains unresolved; scan guards remain intact.

Universal compilation does not prove Intel runtime. Native harness automation does not
replace unperformed manual/VoiceOver checks. Final JSON records raw-file hashes and checks.
