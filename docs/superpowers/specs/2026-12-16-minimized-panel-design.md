# Minimized panel on Windows — Design Spec

**Date:** 2026-12-16
**Builds on:** `2026-07-18-desktop-usage-panel-design.md`, `2026-10-15-extended-panel-design.md`, `2026-12-15-windows-support-design.md`
**Decision record:** [ADR 0012](../../adr/0012-minimized-floating-panel.md)

## Goal
On the Mac the menu bar always shows one number per provider, so the floating panel is an extra. Windows has no menu bar: the tray icon shows one number only, and the panel is the main place to read usage. A panel with full bars is large for something that stays on screen all day.

A new **Minimized** mode shows the same strip without the bars: for each provider its icon, its number and the age of the data. It is a Windows feature. The Mac app does not get it: there the menu bar already does this job, and the panel and its handle stay as they are.

## Behavior
- **Setting:** a toggle in Settings → Display, "Minimized panel", above "Double bars". Off by default. Stored as `panelMinimized` (bool). The panel switches at once.
- **All enabled providers are shown,** in the same order and with the same separators as the panel with bars.
- **Each provider shows:** the icon, the headline number, the age. The bar is left out; nothing else moves.
  - Vertical: icon, number, age in a column. The panel stays 44 dip wide.
  - Horizontal: the icon above the age, then the number. The 84 dip bar is gone.
- **Low fuel:** while a provider is running low, its number is replaced by the time left ("45m", "1h 20m") in orange, by the same rule as the Mac menu bar. The text shrinks to fit the 44 dip panel. The fuel pump badge on the icon stays.
- **Double bars** has no effect while the panel is minimized. Its toggle in Settings is disabled then, and keeps its value.
- **Orientation is separate.** The handle strip still switches vertical and horizontal, and so does "Horizontal panel" in Settings.
- **Unchanged:** the alert badge and its blink, the status veil for stale, signed-out and error states, the tooltip, the update dot, tap to open the menu, moving the panel from anywhere, the transparency setting.

## The pill on the panel
- The handle strip runs along the top edge (the right edge when horizontal) and holds a small pill. Both are visible only while the pointer is over the panel, as before.
- A click on the **pill** flips `panelMinimized`. It is the same setting as the toggle in Settings, so both stay in step. Tooltip: "Click to minimize" and "Click to show bars".
- A click on the **rest of the strip** switches vertical and horizontal, as it always did. Its tooltip is unchanged.
- The two read differently on hover: the strip lights the panel's edge, the pill itself gets brighter.
- A drag that starts on the pill or the strip moves the panel, as anywhere else. A click on the rest of the panel opens the menu.
- The panel keeps its top-right corner in place when its size changes. Minimizing changes the height of a vertical panel and the width of a horizontal one, so the pill stays under the pointer and the panel can be minimized and restored without moving the mouse.
- Two earlier versions were tried and dropped by the owner on 2026-12-16: a separate minus/plus button in the top-right corner, and the whole strip minimizing with the layout switch moved to Settings.

## Engine and UI
- The engine owns the setting: `panelMinimized` joins the settings in `state`, with default false.
- The engine decides the text. Each provider's `panel` object gets `minimizedText` (the number, or the time left) and `minimizedLowFuel` (bool, true when the text is the time left). The UI only draws them.
- The UI sends `setSetting` for the pill click and for the toggle.
- The tray icon does not change.

## Out of scope
- Opening the full bars for a moment while the pointer is over a minimized panel.
- One tray icon per provider on Windows.
- The same mode on the Mac. The owner first asked for both platforms and decided on 2026-12-16 to keep it to Windows.
