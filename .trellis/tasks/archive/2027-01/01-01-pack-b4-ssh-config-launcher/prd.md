# B4: Read-Only SSH Config Launcher (/ssh)

Parent: [01-01-pack-b-dev-essentials](../01-01-pack-b-dev-essentials/prd.md).
- `SSHConfigParser.swift`: `O_NOFOLLOW`, `st_uid == getuid()`, `<= 256 KiB`, `Include` `realpath` confined inside `~/.ssh/` (`depth <= 4`), NEVER reads `IdentityFile`, strict alias allowlist `^[A-Za-z0-9._-]+$`, secret scrub, first-match dedup.
- `/ssh` command copies `ssh <alias>` or opens Terminal cleanly without shell string interpolation.
