# Minimized panel on Windows — Plan

**Spec:** `docs/superpowers/specs/2026-12-16-minimized-panel-design.md`
**ADR:** `docs/adr/0012-minimized-floating-panel.md`

## Steps

1. **Engine (Swift, tests first).** Add `panelMinimized` (default false) to the engine settings. Add `minimizedText` and `minimizedLowFuel` to each provider's `panel` object in `state`. Update the protocol fixtures and `docs/windows-engine-protocol.md`.
2. **Windows panel.** Read the new setting and fields. Leave out the bars while minimized, in the vertical and the horizontal layout. Draw the time left in orange when `minimizedLowFuel` is true.
3. **Windows pill.** A click on the pill in the handle strip sends `setSetting` for `panelMinimized`. A click on the rest of the strip still switches the layout. Neither opens the popup.
4. **Windows settings.** A "Minimized panel" toggle above "Double bars"; "Double bars" is disabled while it is on.
5. **Check.** `swift test`, the C# tests, the live size check at 175% scaling for the layouts with and without minimized, then a full build and a local install. The Mac app is not changed.
