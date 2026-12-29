# Mac DevPilot Native UI Design System

Authoritative contract for SwiftUI/AppKit views in `apps/mac-devpilot/Apps/MacDevPilot/`. All shared tokens and primitives live in `Apps/MacDevPilot/DevPilotAppearance.swift`. Read this document together with `DevPilotAppearance.swift` before creating or modifying any Settings pane, card, row, badge, picker, or modal.

## 1. Layout & Margins

### Host ownership (`SettingsWindowController`)

- `SettingsWindowController` (`Apps/MacDevPilot/SettingsWindowController.swift`) owns the outer `ScrollView`, content max width, and horizontal gutter for generic Settings panes:
  - `compact` breakpoint: `geometry.size.width < 1160 || navigation.pane == .workflow`.
  - Outer content frame: `.frame(maxWidth: 996, alignment: .leading)`.
  - Outer padding: `.padding(.horizontal, compact ? 24 : 42)`, `.padding(.top, 33)`, `.padding(.bottom, 32)`.
  - Environment propagation: `.environment(\.devPilotSettingsGutter, compact ? 24 : 42)`.
- **Child pane rule**: Child Settings panes MUST use `.frame(maxWidth: .infinity, alignment: .leading)` only. **Never duplicate `.frame(maxWidth: 996)`** or hard-code outer `42pt`/`24pt` horizontal margins inside child views.
- Exceptions that own their own scroll container or chrome (such as `.pet`, `.services`, `.workflow`, `.shortcuts`) must explicitly honor `\.devPilotSettingsGutter` inside their own scroll content; see [index.md](index.md#quality-check).

### Cards & spacing (`DevPilotMetrics`)

All Settings cards MUST use `DevPilotSettingsCardBox` (backed by `DevPilotSettingsCard` for border/panel styling):

- Row-list cards: `DevPilotSettingsCardBox` default (`horizontalPadding: 18`, `verticalPadding: 0`).
- Freeform cards (forms, previews, summaries, drop zones): `DevPilotSettingsCardBox(horizontalPadding: 18, verticalPadding: 18)` (`18pt` all-around).
- **0px card insets are forbidden.** Never attach `.modifier(DevPilotSettingsCard())` directly to an unpadded inner `VStack`. Keep the legacy `DevPilotSettingsCard` modifier backward-compatible for untouched views, but migrate touched views to `DevPilotSettingsCardBox`.

| Token (`DevPilotMetrics`) | Value | Usage |
| --- | --- | --- |
| `sectionSpacing` | `26pt` | Vertical spacing between top-level Settings sections |
| `sectionHeaderSpacing` | `14pt` | Spacing between section title and its card (`DevPilotSettingsSection`) |
| `cardCornerRadius` | `13pt` | Rounded rectangle corner radius for all Settings cards |
| `cardHorizontalPadding` | `18pt` | Horizontal inset for row-list cards |
| `cardFreeformPadding` | `18pt` | All-around inset for freeform cards |
| `rowMinHeight` | `58pt` | Minimum height of a `DevPilotSettingsRow` |
| `rowVerticalPadding` | `12pt` | Vertical padding inside a `DevPilotSettingsRow` |
| `rowHorizontalSpacing` | `12pt` | Leading icon-to-text gap inside a row |
| `controlTrailingGap` | `16pt` | Minimum gap between row text and trailing control (`Spacer(minLength: 16)`) |
| `pickerWidth` | `210pt` | Default width for `.menu` pickers (acceptable range `180–220pt`) |

## 2. Typography Scale (`DevPilotTypography`)

Use `DevPilotTypography` tokens instead of ad-hoc font literals.

| Token | Font Definition | Default Color | Usage |
| --- | --- | --- | --- |
| `pageTitle` | `.system(size: 26, weight: .semibold)` | `palette.text` | `DevPilotSettingsTitle` heading |
| `pageSubtitle` | `.system(size: 13, weight: .regular)` | `palette.sub` | `DevPilotSettingsTitle` subtitle |
| `sectionTitle` | `.system(size: 15, weight: .semibold)` | `palette.text` | `DevPilotSettingsSection` heading |
| `rowTitle` | `.system(size: 14, weight: .medium)` | `palette.text` | `DevPilotSettingsRow` primary label |
| `rowSubtitle` | `.system(size: 12, weight: .regular)` | `palette.sub` | `DevPilotSettingsRow` supporting copy |
| `body` | `.system(size: 13, weight: .regular)` | `palette.text` | Freeform prose and inline content |
| `badge` | `.system(size: 11.5, weight: .medium)` | semantic color | `DevPilotStatusBadge` label |
| `mono` | `.system(size: 12, weight: .regular, design: .monospaced)` | `palette.sub` | Paths, URLs, ports, short identifiers |
| `monoSmall` | `.system(size: 11, weight: .regular, design: .monospaced)` | `palette.muted` | Hashes, digests, compact metadata |

**Banned inside Settings cards**: ad-hoc `.font(.caption)` and `.font(.headline)`. Replace them with the matching `DevPilotTypography` token (`rowSubtitle`, `badge`, `monoSmall`, `sectionTitle`, or `rowTitle`).

## 3. Iconography & Badges

### Page header (`DevPilotSettingsTitle`)

- Icon tile: `52×52pt`, corner radius `13pt`, `22pt` medium white SF Symbol centered on `(color ?? palette.primary).gradient`, `.accessibilityHidden(true)`.
- Each Settings pane MUST use a **unique SF Symbol matching its sidebar icon** in `SettingsPane.symbol` (`Apps/MacDevPilot/SettingsWindowController.swift`):

| `SettingsPane` | Label | SF Symbol |
| --- | --- | --- |
| `.general` | 通用设置 | `gearshape` |
| `.services` | 服务 | `server.rack` |
| `.toolbox` | 内置工具箱 | `wrench.and.screwdriver` |
| `.ports` | 端口 | `network` |
| `.smartBreak` | 智能休息 | `leaf` |
| `.clipboard` | 剪贴板 | `list.clipboard` |
| `.pet` | 桌宠 | `pawprint` |
| `.keepAwake` | 防休眠 | `cup.and.saucer` |
| `.windowLayout` | 窗口布局 | `macwindow.on.rectangle` |
| `.fileSearch` | 文件 | `doc.text.magnifyingglass` |
| `.workflow` | 工作流 | `flowchart` |
| `.gateway` | AI 网关 | `sparkles` |
| `.localLLM` | 本机大模型 | `cpu` |
| `.appearance` | 外观 | `paintpalette` |
| `.shortcuts` | 快捷键 | `keyboard` |

Examples: `LocalLLMSettingsView` uses `cpu`; `GatewaySettingsView` (`Apps/MacDevPilot/AlfredSettingsViews.swift`) uses `sparkles`. Do not reuse another pane's symbol when adding or refactoring a pane.

### Row leading icons (`DevPilotSettingsRow`)

- `15pt` medium SF Symbol inside a `20pt` width frame, colored `palette.muted`, marked `.accessibilityHidden(true)`.
- Separated from the text stack by `DevPilotMetrics.rowHorizontalSpacing` (`12pt`).

### Status badges (`DevPilotStatusBadge`)

- Rendered via `DevPilotStatusBadge(text:systemImage:color:)`.
- Typography: `DevPilotTypography.badge` (`11.5pt` medium), `.lineLimit(1)`.
- Geometry: `.padding(.horizontal, 10)`, `.padding(.vertical, 5)`, corner radius `7pt`.
- Surface: `color.opacity(0.12)` fill plus `1pt` `color.opacity(0.22)` hairline border.
- **Always paired with both an SF Symbol glyph and a concise text label** — never rely on a color-only dot or tinted pill.

## 4. Controls & Copy

### Toggles (switch vs checkbox)

- Settings boolean rows MUST use:
  ```swift
  Toggle("...", isOn: $binding)
    .toggleStyle(.switch)
    .labelsHidden()
    .tint(palette.primary)
  ```
- **Checkboxes are allowed ONLY for multi-select checklist rows** (for example, selecting temporary clipboard cleanup candidates for batch deletion).

### Dividers, buttons & pickers

- **Dividers** inside cards MUST use `DevPilotSettingsDivider()` (`1pt` `palette.separator`).
- **Buttons** MUST use `DevPilotButtonStyle(prominent: false)` for standard/secondary actions and `DevPilotButtonStyle(prominent: true)` for primary CTAs. Avoid raw `.buttonStyle(.borderedProminent)` or unstyled system buttons inside Settings cards.
- **Pickers**:
  - Use `.pickerStyle(.menu)` with width `180–220pt` (`DevPilotMetrics.pickerWidth = 210`) for ≥4 options or longer labels.
  - Use `.pickerStyle(.segmented)` only for **≤3 short options**.

### Copy hygiene

- Never expose internal Swift type names, store names, actor names, or implementation identifiers (e.g. `LocalLLMModelStore`, `ClipboardOrganizerEngine`, `LocalInferenceGuard`, `SettingsWindowController`) in user-facing titles, subtitles, badges, alerts, or empty states.
- Use plain, task-oriented Chinese copy (with standard product/protocol terms such as `Ollama`, `llama-server`, `GGUF`, `SHA-256`, `127.0.0.1` only where meaningful to the user).

## 5. Contrast & Accessibility

All UI surfaces must remain legible across all four `DevPilotTheme` palettes defined in `DevPilotAppearance.swift`:

| Theme | Chinese Name | Polarity | Background (`window` / `panel`) | Text (`text` / `sub` / `muted`) | Accent / Primary |
| --- | --- | --- | --- | --- | --- |
| `midnight` | 夜航 | Dark | `#121521` / `#1D2131` | `#F2F5FF` / `#C2C9DC` / `#939DB6` | `#A3AEFF` / `#4B59DF` |
| `daylight` | 晴空 | Light | `#F7F9FD` / `#FFFFFF` | `#19213A` / `#43516C` / `#53627D` | `#2455CF` / `#315BDA` |
| `pine` | 松林 | Dark | `#0E1B20` / `#172B30` | `#F0FBF9` / `#B6D0D1` / `#8BAAAA` | `#64D6BE` / `#0D796D` |
| `dusk` | 暮紫 | Dark | `#1C1724` / `#2B2336` | `#FBF3FF` / `#D4C2E0` / `#AD9BBE` | `#DAAFFB` / `#894BC9` |

- Compute rendered sRGB contrast `(Lmax + 0.05) / (Lmin + 0.05)` with linearized relative luminance:
  - Target **≥4.5:1** for normal enabled text (`text`, `sub`, badge labels, button labels).
  - Target **≥3:1** for essential icons, outlines, focus rings, and switch thumbs against adjacent surfaces.
- **Preserve existing `accessibilityIdentifier`s** whenever refactoring layout or extracting rows/components so harnesses and automation remain stable.
- **Pair color with shape, glyph, or position change** (for example, badge glyphs, checkmarks, selected strokes, or switch thumb position) so state is never conveyed by color alone.
- Keep decorative SF Symbols marked `.accessibilityHidden(true)` and section/page headers marked `.accessibilityAddTraits(.isHeader)`.
- Respect `increasedContrast` (`DevPilotPalette(_:increasedContrast:)`), `reduceMotion`, and `reduceTransparency` from `DevPilotDesign`.

## 6. UI Audit Checklist (Pre-Merge & Swarm Verifier Gate)

Before marking any Mac DevPilot SwiftUI change complete or posting `[done]`, verify:

- [ ] **Layout & margins**: Child panes use `.frame(maxWidth: .infinity, alignment: .leading)` (no duplicate `maxWidth: 996` or hard-coded `42`/`24` outer gutters); every card uses `DevPilotSettingsCardBox` with `18pt` inset (no `0px` cards); spacing matches `DevPilotMetrics` (`26`, `14`, `58`, `12`, `16`).
- [ ] **Typography**: Uses `DevPilotTypography` tokens; zero ad-hoc `.font(.caption)` or `.font(.headline)` inside Settings cards.
- [ ] **Icons & badges**: `DevPilotSettingsTitle` uses `52×52` / radius `13` / `22pt` glyph matching `SettingsPane.symbol`; row icons are `15pt` medium in `20pt` frame (`palette.muted`); status pills use `DevPilotStatusBadge` with glyph + label.
- [ ] **Controls**: Boolean rows use `.toggleStyle(.switch).labelsHidden().tint(palette.primary)` (checkboxes only in multi-select checklists); dividers use `DevPilotSettingsDivider()`; buttons use `DevPilotButtonStyle(prominent:)`; pickers follow `.menu` (`180–220pt`) vs `.segmented` (≤3 short options).
- [ ] **Copy hygiene**: Zero leaked internal Swift type/store identifiers in user-facing strings.
- [ ] **Contrast & accessibility**: Legible across `midnight`, `daylight`, `pine`, and `dusk`; existing `accessibilityIdentifier`s preserved; color paired with glyph/shape/position.
- [ ] **Visual & build verification**: Clean Swift 6 `-warnings-as-errors` build; visual inspection at smallest supported width and across light/dark appearances (record actual evidence paths and limitations).
