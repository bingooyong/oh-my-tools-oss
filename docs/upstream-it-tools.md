# Upstream IT-Tools pin

| Field | Value |
| --- | --- |
| Project | [CorentinTh/it-tools](https://github.com/CorentinTh/it-tools) |
| License | GPL-3.0 |
| Path in monorepo | `apps/web` |
| Pinned commit | `d505845f918e946ec300af7b36efc107e2f66e9e` |
| Subject | `chore(readme): remove sponsors section (#1733)` |
| Pin files | `apps/web/UPSTREAM_COMMIT`, `apps/web/UPSTREAM_META.txt`, root `NOTICE` |

## Integration policy (TD-0-FORK)

- Full IT-Tools baseline vendored as web app (Option A / strangler monorepo).
- No nested `.git` under `apps/web` (self-contained vendor tree).
- No large UI rewrite in Phase 0; keep upstream tools runnable.
- Root `LICENSE` is GPL-3.0 from upstream; attribution in `NOTICE`.

## Refresh procedure

```bash
# clone upstream, record SHA, rsync into apps/web excluding .git and node_modules
# update NOTICE + apps/web/UPSTREAM_COMMIT + this doc
```
