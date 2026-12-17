# 0013. gas launches at login by default

- **Status:** Accepted
- **Date:** 2026-12-16

## Context

gas is useful only while it runs. "Launch at login" was off until the user found the toggle in Settings, so after a restart gas was gone and nobody noticed that the numbers and alerts had stopped.

## Decision

"Launch at login" is on by default on the Mac and on Windows, by the owner's decision on 2026-12-16.

- **Mac:** a new install registers gas as a login item on its first launch. An existing install keeps its current state; an update never turns the login item on. Debug builds never register.
- **Windows:** the `launchAtLogin` setting has the default true, so the UI writes the `Run` entry for the current user unless the setting was turned off. Debug builds keep the dry run.
- The toggle in Settings stays, and turning it off holds.

## Consequences

- A new user's gas comes back after a restart without any setup.
- macOS announces the new login item once, in its own notification.
- People who installed gas before this change still have to turn the toggle on themselves.
