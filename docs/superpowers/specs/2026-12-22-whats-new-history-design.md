# What's new: the latest release on top, the rest in a history

## Why

What's new was one flat list. Each release added its item on top and the old ones stayed, so the newest change sat above four older ones and did not stand out. The owner wants the latest change to be what you see, with no click, and everything older to be there when you look for it.

## What it does

- **Latest:** the view shows only the items of the newest release, plus the seasonal greeting on top while it is in season.
- **Earlier:** one row at the bottom of the same view, closed by default. Opened, it lists the older releases, newest first, each under its version number, in a smaller type. The list scrolls inside a fixed height, so the view does not grow past the screen.
- Opening What's new marks it seen as before. Opening or closing `Earlier` changes nothing stored.
- Both apps (ADR 0017). The Mac draws it in the menu and in the What's New window. The engine sends the history to the Windows app, which draws the same.

## Approaches

1. **A `latest` list and a `history` of releases with versions, in the same file.** Picked: the data says exactly what the view shows, and the version is known when an entry moves to the history, because that release is out by then.
2. **Tag every item with its revision and show the highest.** The view would need a revision-to-version table anyway, and a typo in a number silently moves an item.
3. **Read the history from GitHub release notes.** Needs the network, and gas stays quiet on the network.

## Data

- `UsageCore` gets `ReleaseNotes<Item>`: `latest: [Item]` and `history: [Release]`, where a release is `version: String` and `items: [Item]`. It has one check, `problems`, that returns a line for each of: an empty `latest`, a release without items, a version that is not `N.N.N`, versions not strictly newest first.
- `Mac/App/WhatsNew.swift` and `Sources/UsageEngine/WhatsNew.swift` each hold their own `ReleaseNotes`. The two lists differ where the apps differ.
- The engine's `whatsNew.items` now carries the season's greeting and `latest` only. A new field `whatsNew.history` is an array of `{ "version": "1.0.42", "items": [...] }`. An older Windows app ignores it and shows the latest only. Protocol version stays 1.
- `revision` and the seen rule do not change. The release check (`scripts/check-whats-new.sh`) reads `revision` from the same two files and is not touched.

## Content

Latest, both apps: **Never miss a reset**: "See your limit resets on the panel, hear when a new one lands, and use one from the menu."

History, Mac, with the texts and symbols as they shipped (`git show <tag>:…/WhatsNew.swift`):

| Version | Items |
|---|---|
| 1.0.42 | Bug fixes |
| 1.0.39 | Now on Windows, Minimized panel |
| 1.0.38 | Settings sidebar |
| 1.0.37 | Feedback from Settings, Anonymous check-in |
| 1.0.35 | Pace forecast, Low fuel warning, Time left until reset |

History, Windows (its first release was 1.0.40):

| Version | Items |
|---|---|
| 1.0.42 | Bug fixes |
| 1.0.40 | Settings sidebar, Minimized panel, Launch at login, Updates |

## The rule from now on

`latest` holds only what the next release adds. The first entry written after a release moves the previous `latest` into `history`, under the version it shipped in. `AGENTS.md` says so.

## Tests

- `UsageCore`: `ReleaseNotes.problems` for each case above and for a good list.
- `UsageEngine`: the Windows notes have no problems; `whatsNew.items` is the greeting plus `latest`; `whatsNew.history` matches the table; the protocol fixtures carry `history`.
- The Mac list has no test target, so a Debug build asserts at launch that its notes have no problems.
