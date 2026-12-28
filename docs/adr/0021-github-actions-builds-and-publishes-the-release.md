# 0021. GitHub Actions builds both apps and publishes the release

- **Status:** Accepted
- **Date:** 2026-12-17
- **Changed by:** ADR 0035, the workflow runs from `dev` and moves `main`, and its token also has the Workflows permission

## Context

ADR 0017 puts the Mac files and the Windows files in one release, and ADR 0020 keeps that release a draft until it has both. Two machines still build it by hand: the Mac makes the draft, a Windows PC adds its files, the Mac publishes. Each release takes several hand-offs between two agents and the owner, and the PC must be on. Standard GitHub-hosted runners are free for public repos and can build both apps.

## Decision

- A release is one GitHub Actions workflow, started by hand through the `release` skill: first as a dry run that shows the version, the commit and the release notes and changes nothing, then, after the owner's yes, for that same commit.
- The workflow owns the version. It works out the next version and build number as `scripts/mac/release.sh` does today, builds both apps with them, and after the owner's approval pushes the commit `release: gas <version>` to `main`. The release is tagged on that commit.
- It runs the tests and builds the Mac files on a macOS runner and the Windows files on a Windows runner, each with a pinned toolchain. One job then creates the draft with all 5 files at once.
- Publishing waits for the owner's approval in a protected environment. The same job then pushes the bump, publishes the draft as the latest release, which is when GitHub creates the tag, and updates the Homebrew cask.
- The PostHog key, and one fine-grained token of the owner's for this repo and the tap repo (Contents only), are environment secrets that only release jobs from `main` can read, the token only after the owner approves the run. The token passes the ruleset on `main` as his admin bypass. Runs for pull requests get no secrets.
- Only the workflow publishes. A release of one app only (`only: mac`, `only: windows`) still needs the owner's OK, and a Windows-only release is still never the latest.

Spec: `docs/superpowers/specs/2026-12-17-release-pipeline-design.md`.

## Consequences

- A release needs two answers from the owner, no PC and no Mac. A draft is complete from the moment it exists.
- Until the owner approves, a release leaves no tag and no commit, so a failed or rejected one uses up no version number.
- `main` keeps its release commits and `project.yml` keeps following the releases, as today.
- A token that can push to `main` lives on GitHub. It is behind the owner's approval and has no Workflows permission; if it leaks, he revokes it.
- This changes who does what in ADR 0020; the rule that a release is a draft until it has both apps stays. ADR 0017's "until one machine builds both" is settled.
- The public Mac build comes from GitHub's Xcode, not the owner's. The Xcode and Swift versions are pinned and raised by hand.
- A release depends on GitHub Actions being up.
