# 0020. A release is a draft until it has both apps

- **Status:** Accepted
- **Date:** 2026-12-17

## Context

The GitHub repo has immutable releases turned on: once a release is published, no file can be added to it, and its tag can't move. ADR 0017 puts the Mac files and the Windows files in one release, made by two machines: the Mac creates the release and a Windows PC adds its files later. `scripts/mac/release.sh` published the release at once, so GitHub refused the PC's upload.

## Decision

- `scripts/mac/release.sh` pushes the version bump, tags that commit `v<version>` and pushes the tag, then creates the release as a **draft** on that tag with the 3 Mac files. It does not publish and does not touch Homebrew.
- The Windows PC uploads its installer and `.sha256` to the draft (`scripts/windows/publish.ps1 -Tag v<version>`).
- `scripts/mac/finish-release.sh <version>` checks that the draft has exactly the 5 files and that the local pkg matches its checksum, publishes the draft as the latest release, and points the Homebrew cask at it.
- Publishing with only the Mac files (`--mac-only`) needs the owner's OK. So does a Windows-only release (`--win-only`), which is never marked as the latest, because the latest release must carry the pkg every Mac updates from.
- The next version counts on from the highest `v*` tag, so a release that is not the latest (for example a Windows-only `v1.0.40`) still uses up its number.

## Consequences

- Every installed copy and the Homebrew cask see a release only when it is complete, and the immutable release can't be left half-filled.
- A release takes one more step, on the Mac, after the PC's upload.
- The Mac owns publishing because it also updates the Homebrew tap from its local `.dmg`; `finish-release.sh` runs on the Mac that ran `release.sh`.
- A draft can sit unpublished. Until it is published, the previous release stays the latest one.
