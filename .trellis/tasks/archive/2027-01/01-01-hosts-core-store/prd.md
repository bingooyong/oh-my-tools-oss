# T1: Hosts Core Models, Aggregator & Private Store

Parent: [01-01-switch-hosts](../01-01-switch-hosts/prd.md).
- `HostsModels.swift`, `HostsAggregator.swift` (`HostsBaselineReader`, markers, IPv4/v6 diagnostics, `HostsUnifiedDiff`, `toggleComment`, `HostsSyntaxHighlighter`), `HostsStore.swift` (`0700`/`0600` CAS + `0400` immutable `original.hosts`), and `HostsStoreAggregatorTests.swift`.
