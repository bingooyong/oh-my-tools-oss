# Child 3: In-Panel Cmd+K Palette, Multi-Step Recipes & Enhanced Paste Queue

Parent task: [01-01-pastememo-parity](../01-01-pastememo-parity/prd.md).

## Scope
- `ClipboardController.swift`: switch `ClipboardPasteDelivery.system.post` to `CGEventSource(stateID: .privateState)`; add `ClipboardPasteQueueItem` (`.entry` / `.textSlice`) sharing the 50-item cap; add `splitTextIntoPasteQueue`, `skipPasteHead`, `movePasteItemToFront`, `movePasteItem`, `reversePasteQueue`, `performQueuedTextSlicePaste`, and 5s queue undo snapshots; emit `"已切换队列项（上一条粘贴状态未确认）。"` whenever head changes while `pendingPasteID != nil`.
- `ClipboardPanel.swift`: in-panel `⌘K` command palette overlay (`devpilot.clipboard.commandPalette`, never `NSPopover`, respects IME marked text); `.transform` page upgraded with `.collapseBlankLines` and 2–6 step `ClipboardTransformRecipe` chaining; `.queue` page (`devpilot.clipboard.pasteQueue`) upgraded with `.entry`/`.textSlice` rendering, source badges, skip/jump/move/reverse, inline text split入队, and read-only recipe `→ diff` preview.

## Ordering
Depends on Child 1 (`ClipboardTransformRecipe`, `ClipboardQueueSplitter`, `.collapseBlankLines`) and Child 2 (`DevPilotUndoToastBanner`). Controller runs in Wave 1B; panel in Wave 1C.
