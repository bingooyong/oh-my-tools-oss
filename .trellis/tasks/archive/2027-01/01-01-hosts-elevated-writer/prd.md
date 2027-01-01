# T2: Hardened Hosts Privileged Writer & DNS Flush

Parent: [01-01-switch-hosts](../01-01-switch-hosts/prd.md).
- `HostsPrivilegedWriter.swift` (`0600` `O_EXCL|O_NOFOLLOW` staging, constant stdin `osascript` `on run argv`, bounded `dd` + `openssl dgst -sha256 -r`, `stagedHash`/`beforeHash`, symlink/immutable rejection, `0644 root:wheel` atomic `mv -f`, allowlisted DNS flush) and `HostsPrivilegedWriterTests.swift`.
