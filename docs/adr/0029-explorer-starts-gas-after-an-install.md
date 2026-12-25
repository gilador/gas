# 0029. Explorer starts gas after an install on Windows

- **Status:** Proposed
- **Date:** 2026-12-24

## Context

The Windows installer is made with Inno Setup, which turns on RedirectionGuard for its own process. With it, Windows refuses to follow a junction that a normal user made. Every program the installer starts gets the same restriction, it cannot be turned off again, and it passes on to their children too.

The installer started gas itself, after a first install and after an in-app update. The Codex installer puts `codex.exe` behind two junctions. So until gas was started in another way, it did not find Codex, and Set up ran the Codex installer, which stopped with an error at the same junctions.

## Decision

The installer asks Explorer to start gas (`explorer.exe "…\Gas.exe"`), in both `[Run]` entries of `Windows/Installer/gas.iss`. RedirectionGuard stays on for the installer.

Turning RedirectionGuard off in the installer is not enough: a gas that already has the restriction passes it on to the installer of the next update, and from there to the new gas.

## Consequences

- gas starts as it does from the Start menu, also with the user's full environment instead of the short one an update passes on.
- A gas that has the restriction loses it with the next update.
- The installer cannot see whether gas started, since it only sees Explorer.
- Every new `[Run]` entry that starts gas goes through Explorer too.
