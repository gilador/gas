# 0021. GitHub Actions builds both apps and publishes the release

- **Status:** Proposed
- **Date:** 2026-12-17

## Context

ADR 0017 puts the Mac files and the Windows files in one release, and ADR 0020 keeps that release a draft until it has both. Two machines still build it by hand: the Mac makes the draft, a Windows PC adds its files, the Mac publishes. Each release takes several hand-offs between two agents and the owner, and the PC must be on. Standard GitHub-hosted runners are free for public repos and can build both apps.

## Decision

- A release is one GitHub Actions workflow, started by hand through the `release` skill: first as a dry run that shows the version, the commit and the release notes and changes nothing, then, after the owner's yes, for that same commit.
- The workflow owns the version. It works out the next version, writes it into `project.yml` only in its own working copy, and names the release with it. No version bump is committed to `main`, and no workflow pushes to `main`. The build number is the number of commits on `main`.
- It runs the tests and builds the Mac files on a macOS runner and the Windows files on a Windows runner, each with a pinned toolchain. One job then creates the draft with all 5 files at once.
- Publishing waits for the owner's approval in a protected environment. The same job then publishes the draft as the latest release, which is when GitHub creates the tag, and updates the Homebrew cask.
- The PostHog key and the token for the tap repo are environment secrets that only release jobs can read; runs for pull requests get no secrets.
- Only the workflow publishes. A release of one app only (`only: mac`, `only: windows`) still needs the owner's OK, and a Windows-only release is still never the latest.

Spec: `docs/superpowers/specs/2026-12-17-release-pipeline-design.md`.

## Consequences

- A release needs two answers from the owner, no PC and no Mac. A draft is complete from the moment it exists.
- Until the owner approves, a release leaves no tag and no commit, so a failed or rejected one uses up no version number.
- `project.yml` on `main` no longer follows the releases. Test builds take their version from the newest tag, and the source at a tag carries another version than the tag's name.
- This changes who does what in ADR 0020, and its rule about counting on from a pushed bump; the rule that a release is a draft until it has both apps stays. ADR 0017's "until one machine builds both" is settled.
- The public Mac build comes from GitHub's Xcode, not the owner's. The Xcode and Swift versions are pinned and raised by hand.
- Two secrets live on GitHub. A release depends on GitHub Actions being up.
