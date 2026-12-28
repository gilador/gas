# 0035. `main` moves only with a release

- **Status:** Proposed
- **Date:** 2026-12-28

## Context

Every feature was merged to `main`, and a release was built from `main`. No branch held all the finished features together before that, so they could be tested together only after they were on the branch that releases come from.

## Decision

- Every pull request goes to `dev`. A check fails on a pull request to `main`.
- Each push to `dev` runs all tests that GitHub can run: the unit tests and builds of both apps, the Windows journeys and the Windows installer tests. It also keeps both test apps for 7 days.
- The release workflow runs from `dev` and releases its tip. After the owner's approval it moves `main` to that commit plus the version bump, in one fast-forward push. Nothing else moves `main`, and there is no separate step to promote `dev`.
- `scripts/sync-dev.sh` then brings the version bump back to `dev`, with a merge commit if `dev` has moved on.
- Red unit tests, builds or Windows journeys stop a release. The Mac journeys and the installer tests are reported, and the owner decides.
- `main` stays the default branch.

Spec: `docs/superpowers/specs/2026-12-28-dev-branch-design.md`.

## Consequences

- `main` holds exactly what users have. A failed or rejected release leaves it untouched.
- The push to `main` carries the workflow changes made on `dev`, so the release token has the Workflows permission besides Contents. A leaked token could change workflows too. It stays readable only in a run the owner approved.
- `dev` can move while a release waits for approval. The approved commit is released.
- An urgent fix goes through `dev` too, so `dev` must stay releasable.
- The website is published from `main`, so a change to it goes live with the next release.
- GitHub suggests `main` as the base of a new pull request. The check catches it.
