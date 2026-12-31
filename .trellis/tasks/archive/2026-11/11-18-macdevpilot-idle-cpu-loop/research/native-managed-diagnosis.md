# Managed-runtime gate — independent failure, 2026-11-20

Original harness and one identical retry both exit 1 at start-fixture.python-queryFailed.
Bounded LLDB diagnosis of the existing synthetic Debug host used a fresh 0700 directory and
dynamic non-3080 ports, no production App/GUI operation, no production service mutation.

Observed breakpoint: ManagedTmuxController.sockets at line 555, called by requireFreePorts
at line 561 and start at line 87. Scan fields: isStale=false, scope=allVisible, status=partial,
issues=[malformedRecord]. Catch reports submitted=false and reason=queryFailed.
Host exits 1. Diagnostic driver exits 0 solely because diagnosis completed, not because tests passed.
See managed-lldb.txt, managed-diagnostic-result.json and native-managed{,-retry}.json.

The full all-visible lsof result contains a record the current parser does not accept. Exact
record/format compatibility remains unresolved. The safe all-visible scan requirement is retained;
no relaxation or fake ready result was introduced. ManagedTmuxController/LsofListenerParser and
this harness are unchanged by the CPU fix, and the harness does not instantiate either changed
catalog/preference class. This is an adjacent unresolved acceptance gap, not evidence of a
CPU-fix regression and not an infrastructure PASS. AC7 remains partially unmet.
