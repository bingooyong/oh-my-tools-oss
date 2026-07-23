# base64-worker example

Proof that a ToolDock Worker plugin can implement Base64 without host DOM/Tauri access.

## Manifest
See `tool.manifest.json` (schema v1).

## Pack (local)
```bash
# from repo root (zip is a .toolpack)
cd plugins/examples/base64-worker
zip -r ../../../dist-plugins/base64-worker.toolpack tool.manifest.json index.js
```

Install validation is enforced in Rust (`plugin_install` module): path traversal, size, symlink, manifest schema.
