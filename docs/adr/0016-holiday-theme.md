# 0016. The floating panel wears a holiday hat on built-in dates

- **Status:** Accepted
- **Date:** 2026-12-17

## Context

gas reaches Windows just before Christmas, and the owner wanted the floating panel to mark the season, the way a search engine dresses its logo for a day. A decoration that needs a release to go away, or that shows out of season, would be worse than none.

## Decision

The decoration follows dates built into the app, by the user's own clock: a Santa hat from December 18 to December 31 and a party hat on January 1, from `SeasonalTheme` in `UsageCore`, which both apps use. It switches at local midnight while gas runs, returns every year, and makes no network call. A "Holiday decoration" switch in Settings → Floating panel turns it off. Whether it is on is not collected by analytics. On the Mac the hat is drawn in a click-through child window over the panel's top-left corner, so the panel's size, saved position, clicks and drags stay the same.

## Consequences

The decoration ends by itself and needs no release, and people who don't update lose it on January 2 like everyone else. Changing the dates or adding a holiday takes a release. Nobody can tell from analytics how many people turn it off.
