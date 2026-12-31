# Research: V2.1 continuation visual review

- Query: Independently review all 55 resumed V2.1 design states and 3 supplements, prioritizing S02, S12, S07, S08 and C06, and compare the results with the prior current-audit batch.
- Scope: Internal, read-only source and synthetic image review. Output is confined to this task’s research directory.
- Date: 2026-12-15

## Findings

### Current conclusion after final receipt review

The final reviewed batch is **`apps/mac-devpilot/build/evidence/ui-v21-resume/visual-final`**, captured on 2026-12-15 from 13:54:48 to 13:57:04 UTC. All **55 design states and 3 supplements** were checked again through local grouped reference/actual views. Dimensions match in all 55 primary states, all 58 actual PNGs exist, and fixture failures remain empty. Final arithmetic mean RGB error is **9.0656**, compared with **9.4194** in the historical current-audit batch and **9.3176** in the first resumed batch. The manifest registers 53 production states as `reviewed-with-difference` and 2 capture-only diagnosis previews as `preview-reviewed-with-difference`. Strict visual parity remains open.

The final Settings harness **passed with 34 synthetic previews**. Its result has `namedClipboardPanelCopyAndCloseVerified`, `namedClipboardImagePanelCopyAndCloseVerified`, `namedClipboardMarkedTextKeysVerified`, `namedClipboardSameAppFocusReturnVerified` and `serviceConflictPortRoundTripVerified` all true. The earlier focus failures are historical observations whose cause remains undetermined. Physical system shortcut delivery, full production cross-app behavior and interactive accessibility acceptance remain unverified.

The final receipt and geometry addendum below supersedes the first-batch geometry and pending-run statements. The following sections preserve the first resumed batch as dated history.

### Historical first resumed batch

### Evidence receipt

The reviewed batch is `apps/mac-devpilot/build/evidence/ui-v21-resume/visual`. Its invocation receipt is `../visual.json`, which records a start at `2026-12-15T10:22:52.756088+00:00`, exit code 0 and duration 158.453 seconds. The command compiled the native fixture harness and used `build/MacDevPilot.app` resources. This review read existing artifacts and performed independent Pillow image measurements. It performed no foreground input, app launch, service operation, release action or Git operation.

All 55 manifest states have readable native captures, matching reference dimensions and triptychs. `actual/fixture-failures.json` is `{}`. There are 58 actual PNGs, including `S03-keyword`, `S04-youdao` and `R02-portrait`. The supplements have no dedicated V2.1 reference in the 55-state comparison manifest, so their additional input/editor and portrait layout coverage cannot receive a reference-image parity claim.

The 55-state arithmetic mean of full-image RGB absolute error is **9.4194 → 9.3176**, a reduction of **0.1019** on a 0–255 channel scale. This is the unweighted mean of each state’s `mean(abs(actual RGB - reference RGB))`. It includes typography, synthetic copy, native control rendering, baseline controls and layout differences. It supplies a reproducible measurement, without an acceptance threshold. Every state remains **reviewed with differences**. Strict full-image equality is 0 of 55.

### Priority states

- **S02 Ports conflict presentation improved.** Error is **8.6504 → 8.4300**. The selected 8644 listener now shows the warning and `Hermes Gateway 端口冲突` with ownership remaining unverified. The inspector retains Copy and Open Directory actions. Table order places 8091 before 8644, while the reference puts the selected 8644 row first. The actual filter set and native controls retain baseline behavior. `PortsView.swift:1230` builds the service-specific conflict text. The full screenshot has no hard-clipped conflict card.
- **S12 conflict listener details improved.** Error is **11.9745 → 10.9612**. The screenshot now contains the listener endpoint `127.0.0.1:8644`, process `node · PID 9128`, and ownership `未核验`, plus observation time and an exact-port route. These are visible fixture observations. `ServicesSettingsView.swift:16` renders the evidence card and `PortsView.swift:181` accepts only an enabled, ready, non-stale, all-visible snapshot dated at or after the conflict observation, with matching port and PID and current visibility filters. The screenshot alone does not validate those guards. Additional configuration details continue below the visible fold and require scrolling.
- **S07 timing layout improved with a remaining native horizontal gutter.** The current batch measures **10.8465 → 8.3733**. The earlier worker’s 6.8936 belongs to a different scratch result and does not describe this receipt. At 2×, the green ring’s bounding box is reference **x965.0..1154.5, y270.0..459.5 pt**, actual **x948.5..1138.0, y269.5..459.0 pt**. Both rings are approximately 190 pt across, with the actual ring about 16.5 pt left and 0.5 pt up. At y500 pt, reference right-card interior is x882.5..1237.0 pt, actual x866.0..1219.5 pt. Vertical rhythm is substantially closer, while the native scroll gutter and native stepper/switch styling continue to differ. The image’s gray enabled switch tracks cannot establish the interaction state. The production copy describes camera-use detection and rest records. The prototype uses broader meeting copy and a panel button.
- **S08 pet layout improved and exposes a nested scroll container.** Error is **9.3539 → 7.2741**. The main cards, five real preference rows and preview CTA are visible. The actual card right edge is approximately 17.5 pt left of the reference, with the right preview column shifted approximately 16.5 pt. `SettingsWindowController.swift:718` wraps `detailContent` in a `ScrollView`, and the reviewed `PetSettingsView.swift:35` owns another `ScrollView`. Routing `.pet` directly and putting the normal settings gutters inside its own scroll view addresses this duplicated container. The parent subsequently implemented that change. The final receipt addendum records its recapture. The actual pet sprite, integer scale and saved preferences differ from the illustrative cat icon and percent-based prototype field because these are existing functional controls.
- **C06 now has asserted field-editor focus, while its reference focus border remains absent from the capture.** Error is **11.2950 → 11.1719**. The actual query has one matching result. `V21ClipboardFixtures.swift:73` requests focus, and lines 176–184 require a key window, the search field’s live `NSTextView` editor, first-responder identity and the expected query before writing the PNG. The fixture then puts the caret at the end. The reference shows a blue outer ring around the field at approximately x18/y72/w600/h44 pt. The actual screenshot shows the native field without that visible blue outer treatment. The production entry point is an `NSSearchField` at `ClipboardPanel.swift:170`. This receipt proves the fixture’s focus assertions and captured state. Physical Command–Grave delivery, app activation, production focus restoration and Settings interaction require separate acceptance. The final Settings result is recorded in the addendum.

### S09 measured regression explained

S09 error increases **7.7407 → 8.0437**, or **+0.3030**. The changed-pixel bounding box against the prior actual image is **x893..1102/y519.5..702 pt**. It is confined to the theme preview card. The fresh image labels the example `运行中 · 样式示意` and removes the illustrative Open Web/Stop controls. `DevPilotAppearance.swift:542` renders that preview, and lines 569–578 show the optional real toolbox-settings action when its callback exists. The fixture omits that production dependency. The outer layout is unchanged. Record the larger image error and the preview semantics in acceptance, without describing the visual removal as deletion of production service lifecycle actions.

### Complete visual sweep

| Group | States inspected | Observations |
| --- | --- | --- |
| Clipboard | C01–C07 | Text preview, raw Markdown, valid image, corrupt-image fallback, pinned filter, focused query and light theme are all represented. Production row icons, source labels, timestamps, text density and filter placement differ from design examples. C03 uses the expected Night Flight artwork. C04 shows its fallback message and retained-image Copy action. C06 focus treatment remains open as described above. |
| Workbench and shortcuts | K01–K06 | The native workbench shows the preserved larger command catalog and all eight visible rows. K03 fits four real shortcut rows plus panel cards. K04 uses live recorder semantics and K05 the production conflict dialog, so their content/actions differ from the prototype’s staged Apply interaction. Modals fit the viewport. No new clipping is visible. |
| Main menus | M01–M08 | All three panes, expanded Hermes card, exact-port return row, details, pause menu and meeting state are represented. M05/M08 expose Copy and Open Directory. M06 preserves five pause choices and overlaps the dial more than the prototype’s three-item menu. The meeting control now includes a downward affordance. Native icons, service driver metadata, UID/progressive details, footer controls and shortcut notation retain measurable differences. Expanded lists can continue under a scrollable viewport, as visible in M04. |
| Rest overlays | R01–R03 | Landscape artwork, large clock, timed ring and low-light clock have no observed hard clipping. Full-image errors are 1.0376, 0.9127 and 0.2737 respectively. Font rasterization and symbol differences remain. |
| Settings | S01–S16 | The main panes, wide workflow editor, gateway, files, service editor, conflict, stop dialog and static diagnosis states fit their capture frames. S11 retains its additional service-type row and native editable controls. S13 is centered over the full settings surface. S14/S15 are capture-only diagnosis previews in `V21WorkflowFixtures.swift:83–99`. S16 has three visible appearance thumbnails and production preferences. |
| Theme variants | T11–T33 | Light, pine and dusk service/port/rest variants render the appropriate palettes. The same baseline metadata, native control styling and preserved menu/footer differences recur across palettes. No new unreadable region or hard clipping is visible. |
| Width variants | W400/W540 × Ports/Services/SmartBreak | Headers, controls, visible lists and rest actions fit both widths. The 400 pt port view condenses permission into locks. Dial, buttons and footer stay within their frame. Native row order, fixture selection, process count and baseline controls differ from reference examples. |
| Supplements | S03-keyword, S04-youdao, R02-portrait | The keyword editor has its real node-specific form, Youdao has its separate credential panel, and the portrait rest screen fits the long duration inside the ring. These are supplemental coverage without independent reference dimensions or strict parity scores. |

### Per-state measurements

All dimensions are physical pixels. Prior refers to `ui-v21-current-audit/visual/actual`, compared against the current batch’s reference PNG. Fresh refers to `ui-v21-resume/visual/actual`.

| State | Dimensions | Prior RGB MAE | Fresh RGB MAE | Delta |
| --- | --- | --- | --- | --- |
| C01 | 2200 × 1480 | 13.3719 | 13.3693 | -0.0026 |
| C02 | 2200 × 1480 | 11.0217 | 11.0218 | +0.0002 |
| C03 | 2200 × 1480 | 5.4934 | 5.4934 | +0.0000 |
| C04 | 2200 × 1480 | 6.3603 | 6.3618 | +0.0014 |
| C05 | 2200 × 1480 | 11.4752 | 11.4752 | +0.0000 |
| C06 | 2200 × 1480 | 11.2950 | 11.1719 | -0.1232 |
| C07 | 2200 × 1480 | 13.0020 | 13.0007 | -0.0014 |
| K01 | 1708 × 1396 | 12.1728 | 12.1728 | +0.0000 |
| K02 | 1708 × 1396 | 10.1980 | 10.2048 | +0.0069 |
| K03 | 2560 × 1600 | 9.6572 | 9.6572 | +0.0000 |
| K04 | 2560 × 1600 | 8.2453 | 8.2453 | +0.0000 |
| K05 | 2560 × 1600 | 8.2605 | 8.2605 | +0.0000 |
| K06 | 1708 × 1396 | 13.3818 | 13.3818 | +0.0000 |
| M01 | 960 × 1280 | 10.8924 | 10.8924 | +0.0000 |
| M02 | 960 × 1280 | 10.0863 | 10.0863 | +0.0000 |
| M03 | 960 × 1280 | 9.3473 | 9.3473 | +0.0000 |
| M04 | 960 × 1280 | 11.8562 | 11.8562 | +0.0000 |
| M05 | 960 × 1280 | 10.7898 | 10.7898 | +0.0000 |
| M06 | 960 × 1280 | 11.0521 | 11.0521 | +0.0000 |
| M07 | 960 × 1280 | 9.3489 | 9.3489 | +0.0000 |
| M08 | 960 × 1280 | 10.0891 | 10.0891 | +0.0000 |
| R01 | 2880 × 1620 | 1.0376 | 1.0376 | +0.0000 |
| R02 | 2880 × 1620 | 0.9127 | 0.9127 | +0.0000 |
| R03 | 2880 × 1620 | 0.2737 | 0.2737 | +0.0000 |
| S01 | 2560 × 1600 | 9.1759 | 9.1759 | +0.0000 |
| S02 | 2560 × 1600 | 8.6504 | 8.4300 | -0.2203 |
| S03 | 2944 × 1720 | 7.3008 | 7.3008 | +0.0000 |
| S04 | 2560 × 1600 | 6.5749 | 6.5749 | +0.0000 |
| S05 | 2560 × 1600 | 10.5892 | 10.5892 | +0.0000 |
| S06 | 2560 × 1600 | 7.4480 | 7.4480 | +0.0000 |
| S07 | 2560 × 1600 | 10.8465 | 8.3733 | -2.4733 |
| S08 | 2560 × 1600 | 9.3539 | 7.2741 | -2.0799 |
| S09 | 2560 × 1600 | 7.7407 | 8.0437 | +0.3030 |
| S10 | 2560 × 1600 | 7.2919 | 7.2919 | +0.0000 |
| S11 | 2560 × 1600 | 10.5397 | 10.5397 | +0.0000 |
| S12 | 1840 × 1360 | 11.9745 | 10.9612 | -1.0134 |
| S13 | 2560 × 1600 | 8.2384 | 8.2384 | +0.0000 |
| S14 | 3200 × 1760 | 8.1387 | 8.1387 | +0.0000 |
| S15 | 3200 × 1760 | 9.6453 | 9.6453 | +0.0000 |
| S16 | 2560 × 1600 | 11.7072 | 11.7072 | +0.0000 |
| T11 | 960 × 1280 | 10.6150 | 10.6150 | +0.0000 |
| T12 | 960 × 1280 | 9.5313 | 9.5313 | +0.0000 |
| T13 | 960 × 1280 | 9.1860 | 9.1860 | +0.0000 |
| T21 | 960 × 1280 | 10.0479 | 10.0479 | +0.0000 |
| T22 | 960 × 1280 | 8.6982 | 8.6982 | +0.0000 |
| T23 | 960 × 1280 | 8.5741 | 8.5741 | +0.0000 |
| T31 | 960 × 1280 | 11.0371 | 11.0371 | +0.0000 |
| T32 | 960 × 1280 | 10.2851 | 10.2851 | +0.0000 |
| T33 | 960 × 1280 | 9.3225 | 9.3225 | +0.0000 |
| W400-Ports | 800 × 1120 | 11.4176 | 11.4176 | +0.0000 |
| W400-Services | 800 × 1120 | 12.8376 | 12.8376 | +0.0000 |
| W400-SmartBreak | 800 × 1120 | 11.0145 | 11.0145 | +0.0000 |
| W540-Ports | 1080 × 1360 | 8.5318 | 8.5318 | +0.0000 |
| W540-Services | 1080 × 1360 | 9.6484 | 9.6484 | +0.0000 |
| W540-SmartBreak | 1080 × 1360 | 12.4853 | 12.4853 | +0.0000 |

### Source and evidence files

- `apps/mac-devpilot/build/evidence/ui-v21-resume/visual.json` records the native capture command, time, platform and exit code.
- `apps/mac-devpilot/build/evidence/ui-v21-resume/visual/comparison.json` enumerates the 55 design states and paths.
- `apps/mac-devpilot/build/evidence/ui-v21-resume/visual/actual/fixture-failures.json` records empty fixture failures.
- `apps/mac-devpilot/build/evidence/ui-v21-current-audit/visual` provides the prior actual captures for this comparison.
- `apps/mac-devpilot/Apps/MacDevPilot/ServicesSettingsView.swift` renders the service conflict evidence card.
- `apps/mac-devpilot/Apps/MacDevPilot/PortsView.swift` constrains the observation join and builds conflict labels.
- `apps/mac-devpilot/Apps/MacDevPilot/SettingsWindowController.swift` owns settings pane routing and outer gutters.
- `apps/mac-devpilot/Apps/MacDevPilot/PetSettingsView.swift` owns pet preferences and internal scrolling.
- `apps/mac-devpilot/Apps/MacDevPilot/ClipboardPanel.swift` owns the native search field.
- `apps/mac-devpilot/Apps/MacDevPilot/DevPilotAppearance.swift` owns the illustrative theme preview.
- `apps/mac-devpilot/Tests/VisualV21Harness/V21ClipboardFixtures.swift` asserts live search-editor focus before C06 capture.
- `apps/mac-devpilot/Tests/VisualV21Harness/V21WorkflowFixtures.swift` distinguishes production settings from static diagnosis previews.

### Artifact identity

The capture invocation receipt SHA-256 is `6ce4a42d1db5707ea2849d2f00f8471128ce8a56e544b74921d7e5c60dc48c8e`.

The comparison manifest SHA-256 is `cc422013247280f8945aa8844e2f9076dfdb45781d0ced2f51f8b7e85c724ff3`.

| Priority PNG | SHA-256 |
| --- | --- |
| C06 | `ff5abffb4bd78246f3b5e133ae3895ed9b30610d14a778b7ca540c3294016e0d` |
| S02 | `b35433c18ecf26f88e3aa9f6168b8d1ac584e9fc7aa714748c6eaf5e27833b3b` |
| S07 | `b3e5fc67754b6583493ec8cf6ffd18b38c88547ff238880dde3db972528b1425` |
| S08 | `00a834ff6be4e7fa72e0e6aae54ebc6b6211b007d14664ec199bf71c4c6d5093` |
| S09 | `c52a6e5d4d1f808d41887ff193aeabd598df52d6dc5c6a91b2e83e0e8e3f0f90` |
| S12 | `c6f0dd291ae9e06c7b1172a9a2ed118444c4f806012bd86061a04a244b49dffa` |

### Related specs and external references

Read `.trellis/workflow.md`, the active task’s PRD, design and implementation plan, `.trellis/spec/mac-devpilot/native/index.md` and `contracts.md`. The local V2.1 archive and its extracted references are the design source. No external web reference is needed for this artifact review.

## Caveats / Not Found

- The first-batch hashes above identify the historical `visual` receipt. The completed final batch and current source binding are identified in the addendum.
- All 55 original states retain visual differences. The rendered dimensions and empty fixture failure map do not establish strict visual parity, functional completeness, keyboard delivery, VoiceOver, native permissions, cross-app focus, or multi-display behavior.
- Earlier Settings runs failed in Clipboard Return/focus scenarios. The final Settings receipt subsequently passed 34 previews, including text/image Return and same-app focus checks. The earlier failure cause remains undetermined. This review read the final result without rerunning foreground tests.
- V2.1 fixtures use the 11-item design sidebar and omit the production bundled-toolbox dependency. The production application has an additional toolbox entry. The pictures cannot establish visual coverage for that additional pane.
- Synthetic service names, timestamps, workspace paths, PIDs and stored entry labels account for some image differences. The pictures must not be used to infer current business service state or ownership.
- An attempted MiniMax image analysis returned `API Error: 2049-invalid api key`. No MiniMax approval was obtained. This review instead consists of direct local image inspection and independent pixel computations.
- Only this research report is retained. Temporary local contact sheets used to inspect all groups were removed from the research directory after inspection.


## Final receipt addendum — 2026-12-15

### Source binding and output verification

Read `visual-final/provenance.json` and independently compared its original source records against the current filesystem. All **34 original Swift source/fixture records match**. Every corresponding staged-source hash in the receipt matches its original-source hash. The verifier hash matches the current verifier. All 55 design-input hashes match. Captured resource and linked-library file records checked against their existing paths match. The script records and checks input hashes both before compilation and after capture at `verify-ui-v21.py:69`, `:234` and `:358`.

The receipt has **108 top-level input records**. Directory records enumerate child files. Temporary generated source/resources and the harness executable have been cleaned up after capture, so their current paths are unavailable. Their hashes, generated entry-point text, compiler arguments and successful before/after checks remain in the receipt. The frozen `capture-manifest.csv` matches the input manifest hash **`d927d8e5f9f3b369f53a5434c7707716abb96199d5e3252d1f8fb70a5918bbb2`**. The live task manifest was subsequently updated to point at final evidence. That expected change is covered by the retained captured copy.

All recorded actual/reference/comparison output file hashes were independently recalculated and match. There are **59 actual output files**, comprising 58 PNGs plus the empty fixture-failures JSON, **55 reference PNGs**, and **55 comparison PNGs**. All seven recorded commands exit 0, covering toolchain discovery, strict Swift 6 compilation, signing and capture. The receipt status remains `capture-and-dimensions-verified` and `visual_approval` remains `review-pending`.

The final receipt records Swift 6.4.2, Xcode 27.2 build 27B52, macOS 27.3, arm64, and the macOS 14 target. The original source and staged hashes provide the reviewed source binding. This is native fixture evidence and does not establish physical input delivery to the production app.

### Final visual findings

- **S07** now measures **6.9175**. Its ring bounding box exactly matches the measured reference at **x965.0..1154.5/y270.0..459.5 pt**. At y500 pt, reference right-card interior is x882.5..1237.0 pt and final actual is x883.0..1236.5 pt. The first-batch 16.5 pt horizontal shift is absent from this capture. Native steppers, gray inactive-window switch tracks, camera-detection wording, additional baseline section and production rest-record CTA remain visible differences.
- **S08** now measures **6.5466**. At y500 pt, its right card has the same final x883.0..1236.5 pt interior, within 0.5 pt of each reference edge. The first-batch extra 17 pt width loss is absent. `SettingsWindowController.swift:717` routes the pet pane directly, and `PetSettingsView.swift:33–55` applies settings gutters within its own scroll view. Pet name/artwork, saved real preferences, integer scale and the additional library section remain preserved functional content. No hard-clipped main control is visible.
- **S02** measures **8.3802**, and **S12** measures **10.8333**. Both retain the conflict warning and unverified ownership. S12 retains the actual endpoint/process/PID card and exact-port route. S02 retains baseline sorting/filtering differences. No new conflict-card clipping is visible.
- **C06** measures **11.1105**. The real search field contains its query, and the existing live editor assertions remain part of the final passing fixture run. The screenshot still lacks the prototype’s blue outer search border. Retain that visual difference explicitly.
- **S09** measures **8.0788**, compared with historical 7.7407 and interim 8.0437. Its sample text and removal of illustrative Open Web/Stop controls remain the explained content difference. No new outer-layout error is visible.
- **All remaining primary states and supplements** were revisited in grouped reference/actual images. The final changes include broader native raster/spacing differences, so all 58 PNG byte hashes changed and all 55 primary images also contain changed RGB pixels. M04/M08 details and width variants remain usable within their scrolling surfaces. W540-SmartBreak error improves from interim 12.4853 to **8.5527**. The previous group-level baseline-control, fixture-copy, native styling and static S14/S15 limitations remain applicable. No new hard-clipped main action was observed.

### Final per-state measurements

All final dimensions match their 55 design references. Delta below compares final to the first resumed batch. Current-audit and interim columns preserve historical values.

| State | Current-audit RGB MAE | Interim RGB MAE | Final RGB MAE | Final minus interim |
| --- | --- | --- | --- | --- |
| C01 | 13.3719 | 13.3693 | 13.2212 | -0.1481 |
| C02 | 11.0217 | 11.0218 | 10.9212 | -0.1006 |
| C03 | 5.4934 | 5.4934 | 5.5196 | +0.0262 |
| C04 | 6.3603 | 6.3618 | 6.4268 | +0.0650 |
| C05 | 11.4752 | 11.4752 | 11.4155 | -0.0597 |
| C06 | 11.2950 | 11.1719 | 11.1105 | -0.0614 |
| C07 | 13.0020 | 13.0007 | 13.0099 | +0.0092 |
| K01 | 12.1728 | 12.1728 | 12.0571 | -0.1157 |
| K02 | 10.1980 | 10.2048 | 10.2489 | +0.0440 |
| K03 | 9.6572 | 9.6572 | 9.5257 | -0.1314 |
| K04 | 8.2453 | 8.2453 | 8.2940 | +0.0487 |
| K05 | 8.2605 | 8.2605 | 8.2949 | +0.0344 |
| K06 | 13.3818 | 13.3818 | 13.5622 | +0.1804 |
| M01 | 10.8924 | 10.8924 | 10.9959 | +0.1035 |
| M02 | 10.0863 | 10.0863 | 9.4488 | -0.6375 |
| M03 | 9.3473 | 9.3473 | 9.2810 | -0.0663 |
| M04 | 11.8562 | 11.8562 | 11.1583 | -0.6979 |
| M05 | 10.7898 | 10.7898 | 10.9199 | +0.1301 |
| M06 | 11.0521 | 11.0521 | 11.0864 | +0.0343 |
| M07 | 9.3489 | 9.3489 | 9.3123 | -0.0366 |
| M08 | 10.0891 | 10.0891 | 9.7829 | -0.3061 |
| R01 | 1.0376 | 1.0376 | 0.9224 | -0.1152 |
| R02 | 0.9127 | 0.9127 | 0.8891 | -0.0236 |
| R03 | 0.2737 | 0.2737 | 0.2764 | +0.0027 |
| S01 | 9.1759 | 9.1759 | 8.5692 | -0.6067 |
| S02 | 8.6504 | 8.4300 | 8.3802 | -0.0499 |
| S03 | 7.3008 | 7.3008 | 7.2774 | -0.0234 |
| S04 | 6.5749 | 6.5749 | 5.6892 | -0.8857 |
| S05 | 10.5892 | 10.5892 | 10.1030 | -0.4862 |
| S06 | 7.4480 | 7.4480 | 6.3904 | -1.0576 |
| S07 | 10.8465 | 8.3733 | 6.9175 | -1.4558 |
| S08 | 9.3539 | 7.2741 | 6.5466 | -0.7274 |
| S09 | 7.7407 | 8.0437 | 8.0788 | +0.0351 |
| S10 | 7.2919 | 7.2919 | 7.3496 | +0.0577 |
| S11 | 10.5397 | 10.5397 | 10.0224 | -0.5173 |
| S12 | 11.9745 | 10.9612 | 10.8333 | -0.1278 |
| S13 | 8.2384 | 8.2384 | 8.3545 | +0.1161 |
| S14 | 8.1387 | 8.1387 | 8.1915 | +0.0527 |
| S15 | 9.6453 | 9.6453 | 9.6794 | +0.0342 |
| S16 | 11.7072 | 11.7072 | 11.3205 | -0.3867 |
| T11 | 10.6150 | 10.6150 | 10.7873 | +0.1723 |
| T12 | 9.5313 | 9.5313 | 8.9635 | -0.5678 |
| T13 | 9.1860 | 9.1860 | 9.1551 | -0.0308 |
| T21 | 10.0479 | 10.0479 | 10.1280 | +0.0801 |
| T22 | 8.6982 | 8.6982 | 8.0247 | -0.6735 |
| T23 | 8.5741 | 8.5741 | 8.5030 | -0.0711 |
| T31 | 11.0371 | 11.0371 | 11.1524 | +0.1153 |
| T32 | 10.2851 | 10.2851 | 9.6525 | -0.6326 |
| T33 | 9.3225 | 9.3225 | 9.2676 | -0.0548 |
| W400-Ports | 11.4176 | 11.4176 | 10.7508 | -0.6668 |
| W400-Services | 12.8376 | 12.8376 | 13.0188 | +0.1813 |
| W400-SmartBreak | 11.0145 | 11.0145 | 10.9247 | -0.0898 |
| W540-Ports | 8.5318 | 8.5318 | 8.6113 | +0.0796 |
| W540-Services | 9.6484 | 9.6484 | 9.7320 | +0.0836 |
| W540-SmartBreak | 12.4853 | 12.4853 | 8.5527 | -3.9326 |

### Final evidence identity

| Artifact | SHA-256 |
| --- | --- |
| `visual-final/provenance.json` | `377eac56e9fa08787f106a8d1b295b2c1ef227e9a80bd3cc094126efe4833fc9` |
| `visual-final/capture-manifest.csv` | `d927d8e5f9f3b369f53a5434c7707716abb96199d5e3252d1f8fb70a5918bbb2` |
| `visual-final/comparison.json` | `cc422013247280f8945aa8844e2f9076dfdb45781d0ced2f51f8b7e85c724ff3` |
| `visual-final/actual/C06.png` | `4828d31eac43da5313bfa00c91e60f1bd886c00353556685e4ae05b5f0c7ad9e` |
| `visual-final/actual/S02.png` | `88d5c78609c7f76ab746a7ad3266225d5dfae331dce2aeeefc291d09ae60c9db` |
| `visual-final/actual/S07.png` | `397cae176d7149c21b31e12a2d7b60a2af5f062296c39b02aec3389c5eca44be` |
| `visual-final/actual/S08.png` | `b91a614914e5e51390b5bcfb8c8a1a9169879ad50f689be9387601862b0f2510` |
| `visual-final/actual/S09.png` | `55f69f95fc6b35ee001413d96ba16cb60f05a7d2f2ee6f932ca95266d881822c` |
| `visual-final/actual/S12.png` | `23cd03ccd0a52615f1649b232113d48f3b7c8dda6f49c67368b12d998537193a` |

### Settings result and remaining boundaries

`apps/mac-devpilot/build/evidence/ui-v21-resume/settings-final.json` records exit 0 for `verify-settings-window.py`, started at `2026-12-15T13:51:04.757848+00:00` and completed in 89.187 seconds. Its `settings-final/settings-window-result.json` reports 34 previews, the Clipboard text/image/IME/same-app focus checks, service conflict round-trip and window reuse checks as verified. It records `interactiveReview=false`, `menuClickAutomated=false`, `swiftUIActionClicksAutomated=false` and all real service/login/browser actions false. These scope fields remain part of the final result.

Strict visual acceptance remains open across the 55 design states. Physical global Command–Grave delivery, production app activation/reopen and external-app focus, VoiceOver and multi-display checks remain outside this screenshot review. MiniMax approval remains unavailable because its attempted image analysis failed authentication with error 2049. No publication was performed. Temporary contact sheets from the final image review were removed, leaving this report as the only researcher deliverable.
