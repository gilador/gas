# 0033. A build is a dev build unless the release stamps it

- **Status:** Proposed
- **Date:** 2026-12-28

## Context

A test copy has the version number of the last release, so nobody could tell which of the two was running. Debug or Release does not answer it: the packaging scripts make Release builds on a developer's machine too.

## Decision

- Every build shows "Dev build" at the top of the popup and next to the version in Settings → About, in both apps. An official release shows nothing extra.
- Only the release steps set `GAS_OFFICIAL_RELEASE=1`. The Mac build then gets `GASOfficialRelease` in its `Info.plist`, the Windows build gets `GasOfficialRelease` in its assembly metadata.
- A `build_only` run of the release workflow and the installer tests on the Mac make dev builds, because nobody gets them as a release.
- The release checks the stamp before it makes a draft: `scripts/mac/verify-app.sh` on the Mac, `BuildOriginTests` on Windows.

## Consequences

- A forgotten stamp gives a wrong "Dev build", never a test copy that looks official.
- A copy built before this decision shows no mark, and neither does an older release.
- The mark says who built gas, not that the files are untouched. The checksum of a release does that.
