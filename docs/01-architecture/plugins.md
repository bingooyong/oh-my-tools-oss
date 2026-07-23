# Plugins

```text
.toolpack (zip)
  tool.manifest.json  — schema v1
  entry (worker js | iframe html)
        │
        ▼
  Rust validate → install dir → enable flag
        │
        ▼
  Worker runtime  OR  iframe sandbox host
```

See `@tooldock/plugin-sdk` and `apps/desktop/src-tauri/src/plugin_install.rs`.
