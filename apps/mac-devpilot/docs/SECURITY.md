# Security contract

The [reviewed security contract](../../../docs/mac-devpilot/planning/SECURITY.md) and [process ownership ADR](../../../docs/mac-devpilot/planning/ADR/002-process-ownership.md) apply to every module.

The scaffold performs no service discovery or mutations at startup. Its Runner supports version/help only. No YAML or custom command is executed. `doctor.sh` reads tool versions; the smoke test starts and closes only its own App process and invokes the bundled helper with safe or deliberately rejected arguments.

Existing user processes, Colima profiles, tmux sessions and port 3080 are never test resources. Future lifecycle integration must use isolated sockets, dynamic ports, private temporary files and verified process ownership.
