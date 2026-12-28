# 0036. A cancelled check leaves no mark

- **Status:** Proposed
- **Date:** 2026-12-28

## Context

GitHub does not count a cancelled check as passed, so the public repository looked broken when it was not. Of the last 93 finished `ci-mac` jobs, 22 never got a Mac from GitHub, 17 were stopped by a newer run or by hand, and 2 were real failures. A merge to `dev` also stopped the checks of the commit before it, which could be the released one.

## Decision

- Each push to `dev` finishes its own `ci`, `ci-mac` and `e2e` runs. Only a pull request's new commit stops the older run.
- `ci-mac` is its own workflow, because GitHub can remove a whole run but not one job of it.
- The `clean-checks` workflow looks at every finished `ci`, `ci-mac`, `e2e` and `installers` run. One that got no machine restarts up to 3 times and is then removed. A cancelled one is removed.
- A run with a failed job, or with a job that ran out of time, always stays.

## Consequences

- A red mark means that something failed.
- The logs of a cancelled run are gone, also when a person cancelled it.
- A commit can end up with no Mac check at all. The release plan then stops with `check ci-mac has not run`.
- A check that waits for a Mac can show as failed for a moment between two attempts.
- GitHub runs `clean-checks` from `main`, so a change to it works only after the next release.
