# Tool registry

## Role
`ToolRegistry` is the derived index over builtin (and later plugin) tools.

```text
defineTool(...)  →  tools/index.ts categories
                         │
                         ▼
              createToolRegistry()  → routes / search / favorites resolve / tray candidates
```

## MVP freeze
| id | route |
| --- | --- |
| uuid-generator | `/uuid-generator` |
| base64-string-converter | `/base64-string-converter` |
| json-prettify | `/json-prettify` |
| url-encoder | `/url-encoder` |
| date-converter | `/date-converter` |

## Anti-drift
See `apps/web/src/tools/registry/registry.test.ts` (P2-T15). Dual menu/route lists that disagree on these five **fail closed**.

## Persistence schema v1
| Key | Value |
| --- | --- |
| `favoriteToolsName` | `string[]` tool paths |
| `tooldock.recentToolPaths.v1` | `string[]` MRU paths (max 12) |

No tool payload fields are persisted by default.
