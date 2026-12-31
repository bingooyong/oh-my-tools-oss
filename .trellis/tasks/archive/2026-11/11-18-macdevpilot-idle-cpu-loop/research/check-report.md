# MacDevPilot idle CPU — full scoped check

Reviewed the only affected package, mac-devpilot, loading its native index, curated check
context, task PRD/design/implement and current four-file diff. No scoped product-code defect
was found. Reviewer made no code changes.

## Findings (fixed)

None. Main session corrected the historical PRD ForEach identity claim during review.

## Findings (not fixed)

- Release idle acceptance remains owned by main: ≥10 min before panel creation and ≥10 min
  after creation/closure. Compiler and unit tests cannot prove CPU/RSS behavior.
- SmartBreakController is an existing adjacent enabled periodic publisher, independently
  recorded in independent-publisher-audit.md; not changed inside this two-product-file fix.
- Existing spec §4 asks ServiceMenuView to read visibleServices once per evaluation, while
  unchanged View reads it multiple times. This fix preserves comparator and snapshots one
  getter input as §3a requires. UI caching would expand the current task, so it was not added.

## Verification

- Lint: four-file xcrun swift-format lint --strict PASS, exit 0.
- TypeCheck: swift build --package-path apps/mac-devpilot/Packages/DevPilotCore
  -Xswiftc -warnings-as-errors PASS, exit 0 (reported 0.74 s).
- Tests: independently inspected fresh RED/GREEN/full Core logs: 35 tests / 14 expected issues
  before fix, 35 focused tests passed after fix, 525 tests / 49 suites passed. No redundant
  full rerun: reviewer made no edits and found no unresolved code concern.
- Scoped git diff --check PASS, exit 0. apply revision/read-only changed branch is byte-identical
  to HEAD. Current four source/test hashes and exact commands are in check-report.json.

Regression coverage is behavior-driven: silent no-op paths; complete changed map;
corrupt/future preservation and recovery/removal; order stability during no-op reload;
same-revision external trust change; actual two-second watcher with isolated external edit
and pending-stop cancellation. Fixtures use unique temporary config directories and UserDefaults
suites; no real App, config, login item or configured service was operated by this reviewer.
