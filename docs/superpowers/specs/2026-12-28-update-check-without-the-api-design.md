# The update check without GitHub's API limit

**Status:** waiting for the owner's OK. The approach was chosen by the owner on 2026-12-28

## Why

gas asks `api.github.com` for the latest release. Without a sign-in, GitHub allows 60 API requests an hour for each network address, shared by every program on that network. On 2026-12-28 the owner's network had used all 60, and the update check failed on the Mac and the PC. A big office or a VPN can reach the limit too. In the same minute, `github.com` still answered.

## What it does

1. gas asks `https://github.com/gilador/gas/releases/latest`. GitHub redirects to `https://github.com/gilador/gas/releases/tag/v<version>`, and gas reads the version from that address
2. If the version is not newer than the installed one, gas is up to date. That is one request, as today
3. If it is newer, gas builds the installer's address from the version, because the file names are fixed, and fetches its `.sha256`. If the file is there, gas offers the update. If it is missing (404), the release has no installer for this system and gas offers nothing
4. If step 1 or 3 fails in another way, gas asks the API as today. If that fails too, the user sees today's messages, "GitHub is busy, try again at …" included

Nothing changes in the look of gas, how often it checks, how it downloads and verifies an update, or how a release is made.

## Rules

- The version is accepted only from an HTTPS address that is exactly `https://github.com/gilador/gas/releases/tag/v<version>`, with a plain version number
- Download addresses keep the fixed prefix and the checks of today
- Both addresses are fixed in every build (ADR 0031)
- Logs get only categories, no server text

## Approaches

1. **The release page's redirect, with the API as a backup.** Picked by the owner: no new server, no new release step, and `github.com` already serves the downloads. GitHub documents the link, but a change in how it redirects would send gas to the backup
2. **A small file on `gas.gor84.com`.** Full control, but every release must also update the site
3. **Leave it.** Shared networks can still run out

## Where

- `Sources/UsageCore/Update/ReleaseClient.swift`: shared, so both apps get it at once
- `scripts/e2e/update-feed.py`, its tests and the installer tests: the stand-in for GitHub answers the new address, and the tests expect it from builds that have this change
- An ADR for the new address, and What's new in both apps. README, website: checked, and changed only if they describe the check

## Tests

- Unit tests first: newer, same and older version, a missing installer, a wrong host, path or version in the redirect, and each failure that goes to the backup
- The end-to-end suites of both apps and the installer tests, before the pull request. The Mac ones run on the owner's Mac, only after asking

## Limits

- Copies already installed keep the old check until they update once
- `github.com` can also refuse too many requests. Its limit for this page is not published
