# PORT-03 Core verification

Independent `trellis-check` found no production scanner/inventory/filter defect. Fixed a Swift type-check complexity issue in the5000-row test and made permission-error assertions match the typed transport contract. Root also improved owned fixture cleanup to sleep independently of cancellation, stop querying an expired helper, and report FD enumeration failure rather than an overflowing sentinel.

Root final evidence `apps/mac-devpilot/docs/evidence/Ports/03-tests.json`: **23 tests / 4 suites PASS**, strict Swift6. Includes40 real owned-process scans, zero timeout, sibling unaffected, FD bound, plus5000-row local filter performance under300ms. The earlier standalone integration record remains historical; final combined evidence is authoritative. Cold samples mean new scanner instances, not flushed OS caches.

Runtime factory constructs one inventory for dsh monitor, dsh controller and Ports components. The pending joint PORT-04/05 regression subsequently passed; the 2026-11-11 full Core run records392 tests/37 suites, including the fresh-snapshot barriers and runtime settings consumption. This Core stage is now completed. Full module/native gates remain in PORT-09; no user service/App was exercised.
