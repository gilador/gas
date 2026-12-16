# 0015. The Mac app and the Windows app live in separate folders

- **Status:** Accepted
- **Date:** 2026-12-16

## Context

The owner wanted the platform split to be visible in the folder names once the Windows app was added.

## Decision

The Mac app lives in `Mac/` and the Windows app in `Windows/`. Shared Swift code stays in `Sources/`, because that is the SwiftPM convention.

## Consequences

The repo root shows which platform each folder belongs to. Paths to the Mac app and its widget gained a `Mac/` prefix, so older tags keep the old paths.
