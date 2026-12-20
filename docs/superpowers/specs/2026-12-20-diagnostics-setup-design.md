# Setup details in Copy diagnostics

## Why

A friend on Windows uses Codex, yet gas offered to install it and the install failed with "the installer stopped with an error". gas keeps no log of setup, and analytics do not cover it (Windows has none). The owner wants a user to paste one report that says where setup broke, with no back-and-forth.

## Goals

- Copy diagnostics gets a `== Setup` section, for each CLI gas sets up (Claude, Codex, Grok):
  - whether gas found the CLI, and where;
  - every place gas looked, each found or not found, including what `where.exe` (Windows) or the login shell (Mac) returned and why a result was skipped;
  - the last install attempt: method, start time, how long it ran, exit code, and outcome (ok, failed, timed out, did not start);
  - on Windows, the PowerShell version used for the install.
- The last install attempt survives a restart of gas.
- Both apps: the report and the trace live in shared code (ADR 0017).

## Non-goals and anti-goals

- No analytics. Nothing new is sent anywhere.
- Never the installer's own output, server text, tokens, or the user's name or full home path (ADR 0004, `DiagnosticsPath`).
- No change to how setup behaves, only to what it records.
- No What's new entry: the report is a support tool, not a feature people use. The pull request says so.

## Approach

One sensible way: a small setup trace in `UsageCore` that the lookup and install code fill in, rendered by `DiagnosticsReport` on both platforms. Analytics was dropped by the owner; a separate log file would need its own privacy review and a way to find it, while Copy diagnostics already exists in Settings on both apps.

## Design

- **Lookup trace, in memory.** Each `locate` records the candidates it checked in order (known paths, then the PATH lookup), each with a result: found, not found, or skipped with a reason (for example "not .exe or .cmd"), and which one was used. gas checks every provider at launch, so a restart refreshes it.
- **Install record, saved.** Each install records method (`PowerShell irm | iex` or `curl | sh`/`bash`), start time, duration in whole seconds, exit code, and outcome. The last record per CLI is saved as a small JSON file in gas's own state folder and read back at launch.
- **PowerShell version, Windows.** Read once at install time with `$PSVersionTable.PSVersion.ToString()`, 10 s limit; kept only if it is digits and dots.
- **Paths.** Under the home folder: `~\…` (Windows) or `~/…` (Mac), as today. Outside it: the existing rule (`custom folder`), but with the file name kept, for example `custom folder\codex.ps1`, as the file type is often the answer. A file name that contains the user name is dropped too.
- **Report shape**, after the sign-in files:

  ```
  == Setup
  OpenAI · not found
    ~\AppData\Local\Programs\OpenAI\Codex\bin\codex.exe · not found
    ~\.local\bin\codex.exe · not found
    ~\AppData\Roaming\npm\codex.cmd · not found
    PATH · custom folder\codex.ps1 · skipped: not .exe or .cmd
    last install · 2026-12-20T10:31:02Z · PowerShell 5.1.26100.1 irm | iex · exit 1 · 14 s · failed
  ```

## Left to the builder

- Where the trace is recorded (the `SetupRunner` implementations, or around them), and how the report gets it.
- The state file name and location on the Mac (gas's Application Support folder or the existing settings store).
- Test names and fixtures; leak tests cover paths with the user name and that no installer output reaches the report.
