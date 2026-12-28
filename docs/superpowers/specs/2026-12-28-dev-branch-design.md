# A dev branch before main

**Status:** approved by the owner on 2026-12-28. Plan: `docs/superpowers/plans/2026-12-28-dev-branch.md`

## Why

Every feature merges straight to `main`. There is no one branch that holds all the finished features together, so the only way to test them together is to merge to `main`, which is also the branch a release is built from. The owner wants to test everything together first, and wants a push to `main` to mean a release.

## What it does

```
feature branch → pull request → dev → all tests → release run → your approval → main + tag + release
```

- **`dev`** collects every feature. Pull requests go there
- **`main`** moves only when a release is published. It always holds exactly what users have
- **Promotion is the release.** After the owner approves, the release run moves `main` to the tested `dev` commit plus its version commit, as one push. A rejected or failed release leaves `main` untouched

## Approaches

1. **The release run promotes `dev` to `main`.** Picked: one approval, and a push to `main` cannot happen without a release
2. **A pull request from `dev` to `main`, then a release as today.** Familiar, but `main` holds unreleased code between the two steps, and a squash merge folds all the features into one commit, which breaks the release notes and the What's new check
3. **A branch for each release, `main` stays the working branch.** Tests a fixed set of features, but `main` keeps moving with every feature, which is what the owner wants to end

## Tests

| Test | When | A red result stops the release |
|---|---|---|
| Unit tests and builds, both apps | each pull request, each push to `dev` | yes |
| Windows end-to-end tests | each push to `dev`, on GitHub | yes |
| Windows installer tests | each push to `dev`, and on the real files in the release run | no, the owner decides, as today |
| Mac end-to-end tests | before a release, on the owner's Mac, after asking | no, the result is in the approval message |
| Mac installer tests | in the release run, in the virtual Mac, as today | no, the owner decides, as today |

- The first three run in parallel on GitHub. Recent runs took 4 to 15 minutes each
- Every push to `dev` runs them all, also one that changes only docs, so the newest `dev` commit always has a result
- Each push also keeps a Mac app and a Windows installer of `dev` for 7 days, to try by hand
- The rule to run the end-to-end tests before a pull request opens stays (ADR 0032)

## What changes

- **Tests:** `ci.yml`, `e2e.yml` and `installers.yml` run on a push to `dev`. `ci.yml` stops running on `main`, where every commit was already tested
- **Release:** `release.yml` runs from `dev`. `release-plan.sh` plans the newest `dev` commit, requires `main` to be part of it, and requires the Windows end-to-end result too. `publish-release.sh` moves `main` forward to that commit plus the version commit
- **After a release:** the same job brings the version commit back to `dev`, with a merge if `dev` has moved on. New features can merge to `dev` while a release waits for approval; today that stops the release
- **The way back:** `scripts/mac/release.sh` follows the same path
- **Rules on GitHub:** `dev` gets the rules `main` has today. On `main`, only an admin can push, which covers the release run
- **Docs:** `AGENTS.md`, the `release` skill, `docs/packaging.md` and a new ADR that amends 0021. A check fails on every pull request that targets `main`

## What stays

- `main` stays the default branch, so visitors see the README of the released gas. The cost: GitHub suggests `main` for a new pull request, which the check catches
- Versions, the draft, the approval, the 5 files and Homebrew
- Squash merges into `dev`, so the release notes keep one line for each feature

## Good to know

- `gas.gor84.com` is published from `main`, so a website change goes live with the next release. Today it goes live at once. The `pages` workflow can still be started by hand, but it publishes what is on `main`
- An urgent fix goes through `dev` too, so `dev` must stay releasable: a feature that fails there is fixed or reverted. A separate hotfix path is not part of this
- `main` already holds five commits after 1.0.45 (#42, #43, #48, #49, #51). `dev` starts from there, and "main is what users have" is true from the next release

## Steps, each with the owner's go

1. **Build:** the workflow, script and doc changes with their script tests, in one pull request. It is the last one that targets `main`. The check for the target comes right after the switch, as the first pull request into `dev`
2. **Switch:** create `dev` from `main`, set the two rule sets, and move the open pull requests (today #47, #52, #53) to `dev`. #52 also edits `release.yml`, so one of the two needs a merge
3. **Owner, in the repo settings:** allow `dev` in the environments `release-build` and `release`. They allow only `main` today, according to the release skill
4. **Prove it:** a push to `dev` runs every test, then a release dry run, which publishes nothing

## Not proven yet

The release token has no Workflows permission. Today it pushes only the version commit. From now on its push to `main` also carries workflow changes that `dev` already has, and GitHub may refuse that. It cannot be tried ahead of time: the token is readable only in a release run the owner approved. A refusal is safe, because the push comes before publishing: `main` stays, the draft waits. The owner then adds the permission to the token and the `publish` job runs again.
