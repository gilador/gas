# 0021. GitHub Actions builds both apps and publishes the release

- **Status:** Proposed
- **Date:** 2026-12-17

## Context

ADR 0017 puts the Mac files and the Windows files in one release, and ADR 0020 keeps that release a draft until it has both. Two machines still build it by hand: the Mac makes the draft, a Windows PC adds its files, the Mac publishes. Each release takes several hand-offs between two agents and the owner, and the PC must be on. Standard GitHub-hosted runners are free for public repos and can build both apps.

## Decision

- A release starts on the owner's Mac with `scripts/release.sh`: after the owner's yes it pushes the version bump to `main` and an annotated tag `v<version>` that carries the release notes. It builds nothing.
- The tag starts a GitHub Actions workflow. It runs the tests and builds the Mac files on a macOS runner and the Windows files on a Windows runner, each with a pinned toolchain. One job then creates the draft with all 5 files at once.
- Publishing waits for the owner's approval in a protected environment. The same job then publishes the draft as the latest release and updates the Homebrew cask.
- No workflow pushes to `main`. The PostHog key and the token for the tap repo are environment secrets that only release jobs can read; runs for pull requests get no secrets.
- Only the workflow publishes. A release of one app only (`only: mac`, `only: windows`) still needs the owner's OK, and a Windows-only release is still never the latest.

Spec: `docs/superpowers/specs/2026-12-17-release-pipeline-design.md`.

## Consequences

- A release needs two answers from the owner and no PC. A draft is complete from the moment it exists.
- This changes who does what in ADR 0020; its rule stays. ADR 0017's "until one machine builds both" is settled.
- The public Mac build comes from GitHub's Xcode, not the owner's. The Xcode and Swift versions are pinned and raised by hand.
- Two secrets live on GitHub. A release depends on GitHub Actions being up.
- When a release fails after its tag is pushed, the number is used up and the next release takes the next one.
