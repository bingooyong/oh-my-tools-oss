# B2: Unified Network, Proxy & Hosts Snapshot

Parent: [01-01-pack-b-dev-essentials](../01-01-pack-b-dev-essentials/prd.md).
- `NetworkProxySnapshot.swift`: interfaces/`utun`, redacted system + env proxies & mismatch warnings, `O_NOFOLLOW` `<= 256 KiB` `/etc/hosts` snapshot, and `NetworkDiagnosticFinding` for `v2-wp8-doctor`.
- Exposed via `/net` / `/proxy` / `/hosts` and a default-collapsed, click-to-refresh strip in `ServiceMenuView` (0 idle polling, 0 new tabs, 0 CoreWLAN).
