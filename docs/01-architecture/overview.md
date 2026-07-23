# ToolDock Architecture Overview (Phase 0)

## Product

ToolDock is a macOS menu-bar local developer toolbox. Ordinary text transforms run offline. Desktop window + menubar is the default runtime; browser mode (later) is optional loopback only.

## Chosen base

- **Option A:** full [IT-Tools](https://github.com/CorentinTh/it-tools) fork (GPL-3.0) + Tauri 2 shell.
- Vendored baseline: `apps/web` @ `d505845f918e946ec300af7b36efc107e2f66e9e`.
- Strangler monorepo: keep web green first; extract `packages/*` only when a second consumer appears.

```mermaid
flowchart TB
  subgraph desktop [apps/desktop later]
    Tray[Menu bar tray]
    Hotkey[Global hotkey]
    Tauri[Tauri 2 host]
  end
  subgraph web [apps/web IT-Tools baseline]
    UI[Vue 3 UI]
    Tools[Tool pages]
    Reg[Tool registry target]
  end
  Tray --> Tauri
  Hotkey --> Tauri
  Tauri -->|custom protocol| UI
  UI --> Tools
  Tools --> Reg
```

## Phase map

| Phase | Deliverable |
| --- | --- |
| 0 | Web baseline + workspace + Tauri scaffold + docs |
| 1 | Menubar / hotkey / single instance |
| 2 | Registry + 5 tools + search/favorites/recent (**first usable**) |
| 3 | Worker plugin SDK |
| 4 | Loopback browser mode |
| 5 | Iframe sandbox plugins |
| 6 | CI / DMG / updater / signing residual |

## Security defaults

- No fixed public ports.
- Ordinary tools do not call external networks.
- Browser mode (phase 4): static assets on `127.0.0.1` random port; no privileged HTTP APIs.
- Plugin trust: Worker first; iframe second; native only compiled-in.

## Authority documents

- Roadmap: `docs/ToolDock-技术路线与-AI-Vibe-Coding-提示词.md`
- Spec: `.omx/specs/deep-interview-tooldock-mvp.md`
- Plan: `.omx/plans/tooldock-ralplan-v1.md`
