# Holiday theme

## Why

gas arrives on Windows just before Christmas. The owner wants to mark both: a small seasonal decoration on the floating panel, the way a search engine dresses its logo for a day, and a What's new that says Merry Christmas and that gas is now on Windows.

## Goals

- A decoration on the floating panel that follows the calendar and ends by itself, on the Mac and on Windows.
- What's new on both platforms greets the season, and on the Mac it says gas now runs on Windows. The items of the last release stay.

## Non-goals

- No decoration in the menu bar, the tray icon, the menu, Settings or the widget.
- No new analytics property. Whether the decoration is on is not collected.
- No other holidays.

## Anti-goals (a failure even if it works)

- A decoration that is still there on January 2, or that needs a release to go away.
- The decoration changes the panel's saved position or gets in the way of a click or a drag. It does count as part of the panel at the screen edges, so it is never cut off (owner's decision, 2026-12-17).
- Noticeable CPU use from the animation. gas runs all day.
- A greeting that shows out of season, such as "Merry Christmas" to someone who updates in February.

## Approaches

1. **Dates in the app, one rule in the shared code (chosen).** Both apps ask the same function which theme is active. It ends without a release and returns next year.
2. **A release that adds the theme and another that removes it.** Rejected: two releases, and people who don't update keep the hat.
3. **A date fetched from a server.** Rejected: gas makes no extra network calls.

## Design

| Dates, by the user's own clock | Theme | Panel decoration |
|---|---|---|
| December 17 to December 31 | Christmas | A Santa hat on a top corner of the panel, with a few sparkles |
| January 1 | New Year | A party hat on the same corner, with confetti-colored sparkles |
| Any other day | None | Nothing |

- The rule repeats every year. The change happens at midnight while gas runs, without a restart.
- **Shared rule:** `UsageCore` gets `SeasonalTheme` (`christmas`, `newYear`) and `SeasonalTheme.current(on: Date, calendar: Calendar) -> SeasonalTheme?`. The Mac app and the Windows engine both use it. Tested first.
- **Off switch:** a "Holiday decoration" toggle in Settings → Floating panel, on by default, stored as `holidayDecoration`. Off hides both themes. The toggle is always shown, also out of season.
- **Look:** drawn in code, not an image, so it is sharp at every scale and alike on both platforms. Sparkles twinkle slowly; with the system's reduce-motion setting they hold still.
- The decoration shows in every panel layout: vertical, horizontal, double bars, and minimized on Windows.
- **What's new, Mac (revision 4):**
  - In season only, first in the list: "Merry Christmas 🎄" during Christmas, "Happy New Year 🎉" on January 1. Detail for both: "A festive hat sits on the floating panel. Turn it off in Settings → Floating panel." Out of season this item is left out.
  - "Now on Windows": "gas now runs on Windows too. Get it from GitHub."
  - "Settings sidebar", kept from the last release.
- **What's new, Windows:** the same seasonal item, then its own list (Settings sidebar, Minimized panel, Launch at login).
- The Mac release with "Now on Windows" goes out only in a release that has the Windows files.
- A debug-only way to force a theme, for testing out of season.

## Tests

- `UsageCore`: the first and last moment of each theme, the day before and after, the year change, and a time zone where the local date differs from UTC.
- By hand on each platform: both themes in every layout, light and dark, the toggle, and reduce motion.

## Left to the builder

- Which top corner, the exact shapes, colors and timing, and how the hat sits on the panel edge without changing the panel's size or saved position.
