# 0014. The Settings sidebar scrolls one page

- **Status:** Accepted
- **Date:** 2026-12-16

## Context

Settings was one long page, and reaching Privacy or About meant scrolling past everything else. A sidebar can switch between pages, as macOS System Settings does, or scroll one page. With one page, the short sections at the end can't reach the top of the window, so a highlight that only follows the top section names the wrong one after a click.

## Decision

Settings stays one page, by the owner's decision, and a sidebar item scrolls to its section. The clicked item stays highlighted until the user scrolls by hand. Then the highlight follows the section at the top, and at the end of the page it is the last section. The rule is `SectionHighlight` in `UsageCore`.

A scroll by hand is any movement of the page that gas's own scroll or a change of size did not cause, so the wheel, the trackpad, the scroller and the keyboard all count.

## Consequences

- Everything can still be read in one scroll.
- After a click on a short section near the end, the highlighted section may not be at the top of the window.
- The app reads and moves the `NSScrollView` under the SwiftUI form, because SwiftUI on macOS 14 doesn't report scrolling by hand.
