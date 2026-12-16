# Settings sidebar

## Why

Settings is one long page with nine groups. Reaching Privacy or About means scrolling past everything else. The owner wants people to move to any section easily.

## Goals

- A list of sections on the left, always visible. One click brings that section into view.
- The list shows which section you are in.
- The Mac and Windows apps work the same way.

## Non-goals

- No new settings, and no changed defaults or stored keys.
- No search field.
- Settings that only one platform has today (Updates, Privacy and Menu bar size on the Mac, Minimized panel on Windows) are not added to the other.

## Anti-goals (a failure even if it works)

- The highlight names a different section from the one just clicked.
- A setting that exists today can't be found.

## Approaches

1. **Scroll to section (chosen by the owner).** The long page stays, and a click scrolls to the section. Everything can still be read in one scroll. Short sections at the end can't reach the top of the window, so the highlight needs the rules below.
2. **One page per section**, as in macOS System Settings. Short pages and a simple highlight, but the page can no longer be read in one scroll. Not chosen.

## Design

| Sidebar item | Mac | Windows |
|---|---|---|
| General | Updates, Launch at login | Launch at login |
| Display | Menu bar size, Show remaining, Show time left until reset, Show pace forecast | Show remaining, Show time left until reset, Show pace forecast |
| Providers | As today | As today |
| Notifications | As today | As today |
| Floating panel | Double bars, Horizontal panel, Transparency | Minimized panel, Double bars, Horizontal panel, Transparency |
| Privacy | As today | No item: Windows has no privacy settings yet |
| About | As today, plus Copy diagnostics | As today, plus Copy diagnostics |

These rules hold on both platforms:

- Each item has an icon (an SF Symbol on the Mac, a Segoe Fluent icon on Windows) and its name. The order is the same in the sidebar and on the page.
- **Click:** the page scrolls to the section with a short animation, or without one when the system setting for less motion is on. The clicked item is highlighted and stays highlighted until the user scrolls by hand.
- **Scroll by hand:** the highlight follows the section at the top of the page. At the end of the page it is About.
- The sidebar can be used with the arrow keys and the screen reader.
- The window gets wider to fit the sidebar, with a minimum size at which nothing is cut off. The sidebar can't be collapsed. On the Mac the window is fixed at 380 × 640 today and becomes resizable. On Windows it is 480 × 720 and already resizable.
- Settings opens at the top after gas starts. While gas runs, it stays where the user left it.
- The Done button stays at the end of the page.

## Who builds what

The Windows app is only on `feat/windows-support` and can't be built or run on the Mac.

- **Mac:** SwiftUI in `App/PreferencesView.swift` and the window in `App/DesktopPanelController.swift`, on `feat/settings-sidebar`, cut from `main`.
- **Windows:** WPF in `Windows/Gas/Settings/`, on `feat/windows-support`, built and tested on the Windows PC.

Neither waits for the other.

## Tests

- Highlight rule, in `UsageCore` for the Mac and in `Gas.Tests` for Windows, with the same cases: the section at the top, the end of the page, after a click, and after a click followed by a scroll by hand.
- By hand on each platform: every item, light and dark mode, the smallest window, and less motion.

## Left to the builder

- The icons, the exact widths, and how section positions are measured on each platform.
