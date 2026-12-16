# Settings sidebar

## Why

Settings is one long page with nine groups. Reaching Privacy or About means scrolling past everything else. The owner wants people to move to any section easily.

## Goals

- A list of sections on the left, always visible. One click brings that section into view.
- The list shows which section you are in.

## Non-goals

- No new settings, and no changed defaults or stored keys.
- No search field.
- No change to the Windows app, which has its own Settings screen.

## Anti-goals (a failure even if it works)

- The highlight names a different section from the one just clicked.
- A setting that exists today can't be found.

## Approaches

1. **Scroll to section (chosen by the owner).** The long page stays, and a click scrolls to the section. Everything can still be read in one scroll. Short sections at the end can't reach the top of the window, so the highlight needs the rules below.
2. **One page per section**, as in macOS System Settings. Short pages and a simple highlight, but the page can no longer be read in one scroll. Not chosen.

## Design

| Sidebar item | Holds |
|---|---|
| General | Updates, Launch at login |
| Display | Menu bar size, Show remaining, Show time left until reset, Show pace forecast |
| Providers | As today |
| Notifications | As today |
| Floating panel | Double bars, Horizontal panel, Transparency |
| Privacy | As today |
| About | As today, plus Copy diagnostics |

- Each item has an SF Symbol and its name. The order is the same in the sidebar and on the page.
- **Click:** the page scrolls to the section with a short animation, or without one when Reduce Motion is on. The clicked item is highlighted and stays highlighted until the user scrolls by hand.
- **Scroll by hand:** the highlight follows the section at the top of the page. At the end of the page it is About.
- The sidebar can be used with the arrow keys and VoiceOver.
- The window (fixed at 380 × 640 today) gets wider to fit the sidebar and becomes resizable, with a minimum size at which nothing is cut off. The sidebar can't be collapsed.
- Settings opens at the top after gas starts. While gas runs, it stays where the user left it.
- The Done button stays at the end of the page.

## Tests

- `UsageCore`: which section is highlighted, given the section positions, the end of the page, and the last click.
- By hand: every item, light and dark mode, the smallest window, and Reduce Motion.

## Left to the builder

- The symbols, the exact widths, and how section positions are measured on macOS 14.
