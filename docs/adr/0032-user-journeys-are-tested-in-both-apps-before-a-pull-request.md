# 0032. User journeys are tested in both apps before a pull request

- **Status:** Proposed
- **Date:** 2026-12-27

## Context

The unit tests check the logic of gas. Nothing started the real app and used it like a person, so a popup that does not open, a panel that starts off the screen or a switch that does nothing could pass every test. The two apps must also stay the same (ADR 0017), and nothing compared what a user can do in each.

## Decision

- `docs/e2e-journeys.md` is the one list of what a user does in gas. Each journey has a test in the Mac app and one in the Windows app, with the same control ids. A journey that fits one app says why in the list. `scripts/check-e2e-parity.sh` fails in `ci-scripts` when the list and the two suites disagree.
- The tests start the real Debug app and use real clicks: XCUITest on the Mac, FlaUI on Windows. They find controls by id, never by text.
- The app under test shows demo data in its own state folder. It reads no sign-in, sends nothing and leaves the developer's gas alone.
- Running the suite is a rule before a pull request opens, not a required check. `scripts/mac/e2e.sh` runs the Mac suite, `scripts/windows/e2e.ps1` the Windows one.
- The `e2e` workflow runs the Windows suite on GitHub for people without a Windows machine. There is no Mac job: GitHub's Mac runners often do not arrive for 15 minutes, so the Mac suite needs a Mac.

## Consequences

- A pull request costs a run of up to 5 minutes for each app it can reach, and the run takes the mouse and keyboard.
- Control ids are part of each view. A change that drops one breaks a journey.
- A contributor without a Mac cannot run the Mac suite and says so in the pull request.
- GitHub's Windows machine has the taskbar of Windows 10. Windows 11 is covered only when someone runs the suite there.
- The app has a few demo-only values, such as the update time with its seconds, that only the tests read.
