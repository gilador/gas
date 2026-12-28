# Dev branch Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Features merge to `dev`, every test runs there, and publishing a release is the only thing that moves `main`.

**Architecture:** `release.yml` runs from `dev` and plans its newest commit. `publish-release.sh` pushes that commit plus the version commit to `main` in one fast-forward. A new `sync-dev.sh` then brings the version commit back to `dev`.

**Tech Stack:** Bash, GitHub Actions, the script tests in `scripts/tests/`

**Spec:** `docs/superpowers/specs/2026-12-28-dev-branch-design.md`

## Global Constraints

- `main` stays the default branch and changes only when a release is published
- Never force-push `main` or `dev`
- The Windows installer tests and both Mac suites never block a release; the owner decides
- No comments in code, except one short line for a non-obvious why
- Run script tests with `scripts/tests/run.sh [filter]`; watch each new test fail first
- Tasks 1 to 5 are one pull request to `dev`, with the target check of Task 6 in it: the owner chose on 2026-12-28 to create `dev` first, so `main` is not touched. They touch no app code, so no end-to-end suite applies; the pull request says so
- Tasks 6 and 7 change GitHub itself and start only after the owner's go

## Review Focus

- `dev` gets a feature while a release waits for approval: the release still publishes the approved commit, and the feature stays on `dev` (Tasks 2, 3)
- `main` has a commit that `dev` lacks: the plan stops and names `scripts/sync-dev.sh` (Task 1)
- The publish job runs again after the push or after publishing: no second version commit (Task 2, existing tests)
- `dev` moves during the sync: it retries and loses no commit (Task 3)
- A push to `dev` during a release: it does not cancel the release's installer tests (Task 4)

---

### Task 1: The plan reads dev

**Files:** Modify `scripts/release-plan.sh`, `scripts/tests/lib.sh`; Test `scripts/tests/test-release-plan.sh`

**Interfaces:**
- Produces: `plan.env` as today, with `commit` = the tip of `origin/dev`; test helper `push_dev` in `lib.sh`, which pushes `HEAD` to `dev` on origin

- [ ] **Step 1: Tests.** In `setup`, origin `main` holds `v1.0.41` and origin `dev` holds the two newer commits. The handler prints `e2e-windows` with `$E2E` (default `success`). `test_refuses_a_stale_whats_new` pushes to `dev`. Rename `test_release_with_the_commit_of_main` and `test_release_refuses_when_main_moved` to say `dev`; the second asserts `dev has moved`. Add:
  - `test_plans_dev_and_not_main`: `plan.env` has `commit=$HEAD_SHA` while origin `main` is at `v1.0.41`
  - `test_refuses_when_main_is_not_in_dev`: a commit only on `main`; asserts `sync-dev.sh`
  - `test_refuses_red_windows_journeys`: `E2E=failure`; asserts `e2e-windows`
  - `test_only_mac_ignores_windows_journeys`: `E2E=failure --only mac` passes
- [ ] **Step 2:** `scripts/tests/run.sh test-release-plan` fails on the new tests
- [ ] **Step 3: Implement.** The planned commit is `origin/dev`. Fail unless `origin/main` is its ancestor: `main has commits that dev lacks, run scripts/sync-dev.sh first`. `REQUIRED` gains `e2e-windows` unless `--only mac`. The "has not run" message names the `ci` and `e2e` workflows on `dev`
- [ ] **Step 4:** the same command passes
- [ ] **Step 5: Commit** `build(release): the plan reads dev`

### Task 2: Publishing moves main to the tested commit

**Files:** Modify `scripts/publish-release.sh`; Test `scripts/tests/test-publish-release.sh`

**Interfaces:**
- Produces: the same command line. After it, `main` = version commit, whose parent is `<commit>`

- [ ] **Step 1: Tests.** In `setup`, origin `main` stays at `v1.0.41`, and `COMMIT` is on origin `dev` only. Existing tests that need `main` at `COMMIT` push it themselves. Add:
  - `test_moves_main_over_every_dev_commit`: `COMMIT` is three commits ahead; after publishing, origin `main^` = `COMMIT`
  - `test_dev_moving_does_not_stop_the_release`: a newer commit on `dev`; publishing passes, `main^` = `COMMIT`, the newer commit is not on `main`
  - `test_stops_when_main_has_a_commit_dev_lacks`: asserts `main moved`, `main` unchanged, no `release edit`
  - `test_published_release_with_main_behind_stops`: state `draft=0`, asserts `bump is not on main`
- [ ] **Step 2:** `scripts/tests/run.sh test-publish-release` fails on the new tests
- [ ] **Step 3: Implement.** Where the script requires `MAIN = COMMIT`, accept `MAIN` as an ancestor of `COMMIT` too. `published but the bump is not on main` covers both cases. After a failed push, "main moved" means `NOW` differs from the `MAIN` read at the start. The push stays a plain fast-forward
- [ ] **Step 4:** the same command passes, the old rerun tests included
- [ ] **Step 5: Commit** `build(release): publishing moves main to the tested dev commit`

### Task 3: The version commit comes back to dev

**Files:** Create `scripts/sync-dev.sh`, `scripts/tests/test-sync-dev.sh`

**Interfaces:**
- Produces: `scripts/sync-dev.sh`, no arguments, uses `GAS_ROOT`, and `GAS_BUMP_NAME` / `GAS_BUMP_EMAIL` when set, else the git identity. Exit 0 when `origin/main` is in `origin/dev`

- [ ] **Step 1: Tests**
  - `test_fast_forwards_dev`: `dev` behind `main`; after it both are the same commit
  - `test_does_nothing_when_dev_has_main`: `dev` unchanged
  - `test_merges_when_dev_moved`: `dev` tip has the parents old `dev`, `main`, in that order, and the subject `chore: merge main into dev`
  - `test_retries_when_dev_moves_during_the_push`: a git wrapper as `wrap_git` in `test-publish-release.sh` adds a commit once; it passes and that commit is on `dev`
  - `test_a_conflict_leaves_dev_alone`: exit 1, asserts `merge main into dev by hand`, `dev` unchanged
- [ ] **Step 2:** `scripts/tests/run.sh test-sync-dev` fails
- [ ] **Step 3: Implement.** Merge in a detached temporary worktree, as `publish-release.sh` does. At most 3 tries, each from a fresh fetch. `chore:` keeps the merge out of the release notes
- [ ] **Step 4:** the same command passes
- [ ] **Step 5: Commit** `build(release): the version commit comes back to dev`

### Task 4: The workflows

**Files:** Modify `.github/workflows/ci.yml`, `e2e.yml`, `installers.yml`, `release.yml`, `scripts/mac/release.sh`

- [ ] **Step 1: `ci.yml`.** `push` is `branches: [dev]` without `paths-ignore`; `pull_request` keeps its list. The three artifact steps run when `github.event_name != 'pull_request'`, kept 7 days
- [ ] **Step 2: `e2e.yml`.** Add `push: branches: [dev]` and the concurrency group `e2e-${{ github.ref }}` with `cancel-in-progress: true`
- [ ] **Step 3: `installers.yml`.** Add `push: branches: [dev]`. No concurrency group: the release run calls this workflow on the same branch, and a push would cancel it
- [ ] **Step 4: `release.yml`.** `plan` runs if `github.ref == 'refs/heads/dev'` and checks out `dev`; the `commit` input says "the tip of dev". After "Publish", a step "Bring the version back to dev" runs `scripts/sync-dev.sh` with `RELEASE_TOKEN` as `GH_TOKEN`. "Link the release" runs before it, so a failed sync still shows the release
- [ ] **Step 5: `scripts/mac/release.sh`.** Work on a detached `origin/dev` in place of local `main`, stop if `origin/main` is not in it, push `HEAD:refs/heads/main`, and run `scripts/sync-dev.sh` after `publish.sh`. The dry run still changes nothing
- [ ] **Step 6: Verify.** `actionlint` on the four workflows, `bash -n scripts/mac/release.sh`, `scripts/tests/run.sh` all pass
- [ ] **Step 7: Commit** `build(ci): every test runs on dev, and a release starts from it`

### Task 5: The rules and docs

**Files:** Modify `AGENTS.md`, `.claude/skills/release/SKILL.md`, `docs/packaging.md`, `docs/adr/0021-github-actions-builds-and-publishes-the-release.md`, `docs/adr/index.md`; Create `docs/adr/0035-main-moves-only-with-a-release.md`

- [ ] **Step 1: `AGENTS.md`.** Branch from `origin/dev` and target `dev`; `main` moves only with a release; `dev` stays releasable, so a feature that fails there is fixed or reverted; the squash commit lands on `dev`; the workflow releases `origin/dev` only
- [ ] **Step 2: The `release` skill.** Runs start with `--ref dev`. Missing checks: start `ci` and `e2e` on `dev`. Before the release run, ask the owner for a Mac end-to-end run on the planned commit, about 5 minutes with their mouse and keyboard, and put its result or its absence in the approval message. Environments allow `dev`. In the failure table: `dev` moving no longer stops a release, a failed sync is fixed with `scripts/sync-dev.sh`, and a push refused for workflow files means the token needs Workflows permission and `publish` runs again with a new approval
- [ ] **Step 3: ADR 0035**, status Proposed, from the spec's Why, What it does and Good to know. ADR 0021 gets one line that points to it. 0033 and 0034 belong to #52 and #53; check the number is still free
- [ ] **Step 4: `docs/packaging.md`** describes the same path. `README.md` and `site/` need no change: users see nothing new
- [ ] **Step 5: Verify.** `git grep -n "origin/main\|--ref main"` shows no stale rule outside `docs/superpowers/`
- [ ] **Step 6: Commit** `docs(rules): features go to dev, main moves with a release`, push, open the pull request to `main`

### Task 6: The switch, after the owner merges Task 1 to 5

- [ ] **Step 1:** create `dev` at the tip of `main`
- [ ] **Step 2:** copy the ruleset `main` (id 25305387) to a ruleset `dev` for `refs/heads/dev`. Add the rule "Restrict updates" to `main`, admin bypass kept. If this session may not edit rulesets, the owner does it in the repo settings
- [ ] **Step 3:** the owner adds `dev` to the allowed branches of the environments `release-build` and `release`
- [ ] **Step 4:** set the base of every open pull request to `dev`, and tell the threads that own them
- [ ] **Step 5:** first pull request into `dev`: `.github/workflows/pr-target.yml`, on `pull_request` (opened, reopened, edited, synchronize) to `main`, one job that fails with `pull requests go to dev, main moves only with a release`

### Task 7: The proof

- [ ] **Step 1:** the merge of Task 6 Step 5 starts `ci`, `e2e` and `installers` on `dev`; all pass, and both test apps can be downloaded
- [ ] **Step 2:** a throwaway pull request to `main` turns the target check red; close it
- [ ] **Step 3:** a dry run from `dev` shows the next version and the commit of `dev`, and changes nothing. A What's new stop is also a correct answer: it depends on what is on `dev`
- [ ] **Step 4:** the first real release proves the push to `main` and the sync. Watch `publish` there
