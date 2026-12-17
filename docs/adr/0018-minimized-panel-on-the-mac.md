# 0018. The floating panel has a minimized mode on the Mac too

- **Status:** Accepted
- **Date:** 2026-12-17

## Context

ADR 0012, which arrives with the Windows app, gave the floating panel a minimized mode on Windows only. Its reason was that the Mac menu bar already gives the small view. ADR 0017 then decided that the Mac app and the Windows app stay in feature parity. A mode that only one of them has breaks that.

## Decision

The Mac floating panel gets the same minimized mode, with the same behavior and the same words as on Windows. This changes the "Windows only" part of ADR 0012; the rest of it holds on both platforms:

- Minimized shows every enabled provider with its icon, its number and the age of the data, in both the vertical and the horizontal layout. Only the bars are left out.
- While a provider is running low, its number is replaced by the time left in orange, by the same rule as the menu bar. The rule is `MinimizedNumber` in `UsageCore`.
- The mode is a setting, "Minimized panel" in Settings → Floating panel, stored as `panelMinimized`, the same key as on Windows. It is off by default.
- A click on the pill in the panel's edge band flips the same setting. A click on the rest of the band still switches vertical and horizontal. The pill sits on the inner side of the band, clear of the edge that lights up, so the two read as two controls. On hover the band lights the panel's edge, and the pill itself gets brighter.
- "Double bars" has no effect while the panel is minimized. Its toggle in Settings is disabled then and keeps its value. The rule is `PanelMode` in `UsageCore`.
- The panel still moves from anywhere, the pill and the band included (ADR 0007), and keeps its top-right corner when its size changes.
- The holiday hat (ADR 0016) stays on the panel's corner in the minimized mode.

## Consequences

- A user who moves between the Mac and Windows finds the same panel, the same setting and the same pill.
- On the Mac the minimized panel repeats what the menu bar shows. It is still useful when the menu bar is hidden or full.
- The Mac edge band now holds two small click targets, as on Windows. Before, the whole band switched the layout. The pill at rest is dimmer than it was, so that it can light up under the pointer.
- The minimized panel does not show how the session and weekly limits compare; the menu and the tooltip still do.
