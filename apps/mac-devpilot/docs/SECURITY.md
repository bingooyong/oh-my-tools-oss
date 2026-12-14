# Security contract

The [reviewed security contract](../../../docs/mac-devpilot/planning/SECURITY.md) and [process ownership ADR](../../../docs/mac-devpilot/planning/ADR/002-process-ownership.md) apply to every module.

Per-service auto-start defaults off and requires an enabled, trusted service configuration. The bundled Runner accepts `--help`, `--version`, and a fixed managed-launch request. It checks the peer over a private Unix socket and revalidates the launch plan. The app consumes a single-use authorization bound to the configuration digest before ordering execution. The tmux command line carries the fixed Runner invocation and request metadata. The configured executable, arguments and environment travel in the authenticated request, and the service writes stdout and stderr to its configured log.

`doctor.sh` reads tool versions. The bundle and smoke checks exercise Runner metadata and rejected requests without starting the production app. See the [feature and architecture overview](DEV-PILOT-OVERVIEW.zh-CN.md).

Use isolated sockets, dynamic ports, private temporary files and verified process ownership in lifecycle tests. Reserve existing user processes, Colima profiles, tmux sessions and port 3080 for their owners.
