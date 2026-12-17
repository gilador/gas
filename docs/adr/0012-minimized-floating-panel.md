# 0012. The floating panel has a minimized mode on Windows

- **Status:** Accepted; the "Windows only" part is changed by [ADR 0019](0019-minimized-panel-on-the-mac.md)
- **Date:** 2026-12-16

## Context

On the Mac the menu bar shows one number per provider all the time, so the floating panel is an extra view. Windows has no menu bar. Its tray icon holds one number, and the floating panel becomes the main place to read usage. A panel with full bars takes a lot of screen for that.

## Decision

The floating panel gets a minimized mode on Windows only, by the owner's decision on 2026-12-16. The Mac panel does not change, because the menu bar already gives the small view:

- Minimized shows every enabled provider with its icon, its number and the age of the data. Only the bars are left out.
- While a provider is running low, its number is replaced by the time left in orange, as in the Mac menu bar.
- The mode is a setting, "Minimized panel" in Settings → Display, stored as `panelMinimized`. It is off by default.
- A click on the pill in the panel's handle strip flips the same setting. A click on the rest of the strip still switches vertical and horizontal.
- "Double bars" has no effect while the panel is minimized.

## Consequences

- Windows users get a small always-visible view close to the Mac menu bar, without one tray icon per provider.
- The Windows handle strip holds two small click targets side by side: the pill minimizes, the rest switches the layout. On the Mac the whole strip switches the layout.
- The minimized panel does not show how the session and weekly limits compare; the popup and the tooltip still do.
- Details are in `docs/superpowers/specs/2026-12-16-minimized-panel-design.md`.
