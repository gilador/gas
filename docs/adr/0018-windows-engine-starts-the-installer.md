# 0018. On Windows the engine starts the checked installer

- **Status:** Proposed
- **Date:** 2026-12-17

## Context

On the Mac, `UpdateModel` downloads the `.pkg`, checks its SHA-256 and opens it. On Windows the update logic runs in `gas-engine.exe`, a child of `Gas.exe` in a job object that ends the engine when the UI closes (ADR 0011). The silent installer stops both processes before it copies, so it must outlive them. The first design had `Gas.exe` run the installer, which would need a message that tells the UI which file to execute.

## Decision

The engine downloads the installer and its `.sha256` from the repo's release downloads only, checks the SHA-256 before it saves the file into a folder only the user can open and again right before it runs it, and starts it itself, detached, with no inherited handles, with only the system variables of its environment, and outside any job when Windows allows it. The saved file is named from the version (`gas-<version>-windows-x64.exe`), never from the download URL; a URL that does not end in exactly that name is refused. The UI's job has silent breakaway, so the engine's children are not in it. No protocol message carries a file path to run; the UI only shows the `update` state and sends `check`, `install` and `later`.

## Consequences

- The check and the start are in one process, a moment apart, and the UI cannot be made to run a file.
- A release server cannot choose where the file is saved, and neither the installer nor the PowerShell it starts sees gas's API keys, tokens or proxy settings.
- The installer survives the UI and the engine. If it never closes gas, the engine reports a fixed failure after 10 minutes.
- If the UI ever drops silent breakaway from its job, the installer is still started (without breakaway), but it would end with the engine; the job flags and this ADR must change together.
