# 0037. The update check reads the release page

- **Status:** Proposed
- **Date:** 2026-12-28

## Context

gas asked GitHub's API for the latest release. Without a sign-in, GitHub allows 60 API requests an hour for each network address, shared by every program on that network. On 2026-12-28 the owner's network had used all 60, and the update check failed on the Mac and the PC. At the same time `github.com`, which serves the downloads, still answered.

## Decision

- gas asks `https://github.com/gilador/gas/releases/latest` and reads the version from the address it redirects to. It does not follow the redirect.
- Only a redirect to exactly `https://github.com/gilador/gas/releases/tag/v<version>` counts. The download addresses are built from the version.
- When that version is newer, gas asks for the installer's `.sha256` before it offers the update. A 404 means the release has no installer for this system, so there is no update.
- Any other answer sends gas to the API, as before, with the same messages.

## Consequences

- A used-up API limit no longer stops the update check. Releases need no new step and no new server.
- An update check without news is still one request. One with news is two.
- The file names `gas-<version>.pkg` and `gas-<version>-windows-x64.exe` are now part of how gas finds an update. Installed copies depend on them, so a new name needs the API answer to keep working too.
- If GitHub changes the redirect, gas falls back to the API and its limit.
- Installed copies up to 1.0.46 ask the API until they update. The stand-in for GitHub (ADR 0031) answers both addresses.
