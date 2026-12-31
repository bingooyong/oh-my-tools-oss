# MacDevPilot idle CPU — implementation and acceptance

1. Load curated JSONL/specs and HANDOFF; apply reviewed design corrections.
2. RED tests: store valid/missing/corrupt/future no-op emissions, changed full map, recovery/removal;
   catalog no-op/order, same-revision trust change, external edit via actual isolated watcher.
3. Fix the two Core publication boundaries and snapshot getter; preserve changed branch.
4. Focused then full Core -Xswiftc -warnings-as-errors --no-parallel; strict format four files.
5. Independent trellis-check review; native synthetic settings/ports/SmartBreak/managed harnesses.
6. Build universal Release with scripts/build-app.sh --configuration Release.
7. Preserve installed App rollback, verify auto-start opt-ins=0, config hash and private state
   paths. Relaunch only App; no real configured service operations.
8. With no builds/debugger attached, sample ≥600s unopened, create panel and close, then ≥600s.
   Sampler research/measure-idle.py uses cumulative process CPU deltas and RSS at ~0.15s.
   Verify target is running, exact PID/start identity retained, panel actually retained.
9. Record fresh evidence and any UI-tool access gap; update ACs only for observed results.

Live config.yaml edits are forbidden. All external-edit acceptance is on isolated test fixtures.
Native harnesses may only start/stop finite test-owned resources on private/dynamic sockets/ports.
