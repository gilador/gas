# 0017. The Mac and Windows apps share one version, one release and the same features

- **Status:** Accepted
- **Date:** 2026-12-17

## Context

gas now has a Mac app and a Windows app over the same Swift logic. They could be released on separate tracks, each with its own version and tags, or together. The owner expects almost every feature to belong in both apps, and wants people to be able to say "gas 1.0.39" without naming a platform.

## Decision

- The two apps stay in feature parity. A feature is built for both, and each gets its What's new entry.
- They share one version number, one tag and one GitHub release. Every release carries the Mac files and the Windows files, also in the rare case that only one app changed.
- The release stays the "latest" release on GitHub, which every installed copy and the Homebrew cask read.

## Consequences

- One changelog and one version to talk about, and the latest release always has a download for everyone.
- A fix for one app also gives the other app's users an update with nothing new in it. This is accepted because it is rare.
- A feature that only fits one platform needs a stated reason in its pull request.
- Until one machine builds both, the Mac creates the release and the Windows PC adds its files a little later.
