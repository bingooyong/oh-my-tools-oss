# MacDevPilot idle CPU — reviewed design

## Behavior gap and boundary

Preferences reload clears and restores the map, and assigns revision/error even unchanged.
The catalog forwards these events, then unconditionally republishes error/trust itself.
The fix lives at these two publication boundaries, keeping the polling interval unchanged.
Only two Core product files and their two colocated test files change. No view redesign,
panel release, new dependencies, schema change or adjacent publisher refactor is included.

## Implementation decisions

1. ServiceCatalogPreferences.reload decodes all fields into local values before mutation.
   Non-observable migration fields update as before. Published values/revision/error each use
   equality checks: no-op reload zero emissions; changed map one complete emission.
   Missing payload remains writable; corrupt/future payload remains preserved and read-only.
2. ServiceCatalogModel.apply adds equality checks for error and trust, including empty trust
   fallback. Keep its revision/read-only changed branch byte-for-byte, and retain the trust
   query even when revision is unchanged. This preserves external trust pickup and stop authority.
3. visibleServices captures the read-only-aware preference map once; comparator semantics
   remain favorite, sortIndex, localized name, id. Getter snapshot is not cross-getter caching.

## Independent corrections to initial handoff

“Exactly once on unchanged reload” conflicts with the owning zero-publication contract; it is
replaced by zero on no-op, once on a changed map. objectWillChange reports willSet, so tests
use $values.dropFirst for emitted maps. Reorder does not change stable ForEach IDs or prove row
destruction. Different preference maps may legitimately produce different orders.
The retained-view layout-loop mechanism remains a runtime hypothesis until Release comparison.

## Verification and rollback

RED regression before edits, GREEN focused tests, full Core warnings-as-errors and scoped format.
Native settings/ports/SmartBreak/runtime harnesses use synthetic resources. Release universal
build and real installed App: ≥10 min unopened, then ≥10 min after panel creation/closure.
CPU mean target <2% of a core, no recurring high peaks, no material RSS growth. Record enabled
SmartBreak state and running process state. LLDB instrumentation windows are invalid samples.
External config-edit/watcher validation uses temp fixtures only; real config.yaml, trust,
login item and services remain untouched. Confirm zero auto-start opt-ins before relaunch.
Keep private installed-bundle rollback copy and record binary hashes before replacing it.
Local work commits follow Trellis; no remote push/publication. Final runtime gaps stay explicit.
