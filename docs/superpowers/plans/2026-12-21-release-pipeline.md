# Release pipeline Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One GitHub Actions workflow, started by the `release` skill with a dry run first, builds and tests both apps, makes a draft with all 5 files, and after the owner's approval pushes the version bump to `main`, publishes the release as the latest and updates Homebrew.

**Architecture:** The logic lives in small bash scripts under `scripts/` that run the same on a Mac, on Ubuntu and in Git Bash on Windows, with offline tests. The workflows only wire those scripts to runners, secrets and environments. The migration goes in four phases; each ends with something the owner can try without touching a release.

**Tech Stack:** GitHub Actions (`workflow_dispatch`, environments, artifacts), bash, `gh`, git; Xcode 27.3 on the `xcode-27` image; Swift for Windows on `windows-2022` via `compnerd/gha-setup-swift`; .NET 10 and Inno Setup from the image.

**Spec:** `docs/superpowers/specs/2026-12-17-release-pipeline-design.md`, with `docs/adr/0021-github-actions-builds-and-publishes-the-release.md`.

## Global Constraints

- Cost must stay zero: standard runners only (`ubuntu-latest`, `xcode-27`, `windows-2022`), never a `-large` or `-xlarge` label. Artifacts keep `retention-days: 1`.
- `pull_request_target` is never used. `ci.yml` names no environment and gets no secrets.
- Every job sets `permissions:` explicitly; the default is `contents: read`. Only `draft` (in `release.yml`) and `upload` (in `release-windows.yml`) have `contents: write`; `publish` writes with `RELEASE_TOKEN` only.
- Jobs that can write (`draft`, `publish`) use only GitHub's own `actions/*` actions. Every action, GitHub's own included, is pinned to a full commit SHA with the version in a trailing comment.
- `GAS_POSTHOG_KEY` is passed only in the `env:` of the one step that runs `scripts/mac/package.sh`. `RELEASE_TOKEN` exists only in the `publish` job. No script prints either one; no step uses `set -x`.
- Public builds are ad-hoc signed: `SIGN_IDENTITY=-`. A signature with a TeamIdentifier fails the release.
- The bump commit is authored as `${{ github.actor }} <${{ github.actor_id }}+${{ github.actor }}@users.noreply.github.com>` and its message is exactly `release: gas <version>`. It changes only the `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` lines of `project.yml`.
- The 5 file names are exactly: `gas-<v>.pkg`, `gas-<v>.dmg`, `gas-<v>.pkg.sha256`, `gas-<v>-windows-x64.exe`, `gas-<v>-windows-x64.exe.sha256`.
- A Windows-only release is published with `--latest=false` and never touches Homebrew.
- New shared scripts go in `scripts/`, Mac-only ones in `scripts/mac/` (AGENTS.md). Each takes its repo from `GAS_ROOT`, default the repo the script lives in, so tests can point it at a throwaway repo.
- AGENTS.md: no comments except one short WHY; `type(scope): summary` commit titles (`build(release)`, `build(ci)`, `test(release)`, `docs(release)`); tests first.
- No What's new entry: nothing users see changes. Each PR says so, and that the pipeline covers both apps (ADR 0017).
- Never run a real release, publish, `finish-release.sh` or `update-tap.sh` without `--dry-run`, create a tag, or push, without the owner's OK in chat. Trial runs use `mode: dry-run` or `build_only: true`.
- Pull requests: phase 1 and 2 share one PR, phase 3 is one PR, phase 4 is one PR (the owner is tired of small PRs).

## Review Focus

1. `main` moved while the release waited for approval: `publish` must stop before it pushes anything. Test in Task 8.
2. `publish` re-run after the bump was pushed: it must not push a second bump, and must go on to publish or to Homebrew. Test in Task 8.
3. The highest tag is a release that is not the latest (like Windows-only v1.0.40, with a higher build number in its `project.yml`): the next version and build must count on from it. Test in Task 4.
4. A draft with a missing, extra or wrongly named file, or a `.sha256` that does not match: stop before publishing. Test in Task 1.
5. A feature merged with What's new raised in one app only: the check must name the app that is behind. Test in Task 5.

---

## File structure

| File | Responsibility |
| --- | --- |
| `scripts/tests/run.sh`, `scripts/tests/lib.sh`, `scripts/tests/stubs/gh` | Test runner, assertions and throwaway repos, a fake `gh` |
| `scripts/tests/test-*.sh` | One file per script under test |
| `scripts/check-release-files.sh` | The exact file set and both checksums |
| `scripts/set-version.sh` | Writes version and build into `project.yml` |
| `scripts/next-version.sh` | Works out the next version and build |
| `scripts/check-whats-new.sh` (changed) | Both What's new lists, `--skip` |
| `scripts/mac/update-tap.sh` (changed) | `--dry-run`, one-line base64 |
| `scripts/release-plan.sh` | All checks before a release; writes `plan.env` and `notes.md` |
| `scripts/mac/verify-app.sh` | Ad-hoc signature, key present, version, inside the dmg |
| `scripts/publish-release.sh` | Bump on `main`, publish, read back, Homebrew |
| `.github/workflows/release-windows.yml` | Phase 1 only: Windows files for the Mac's draft |
| `.github/workflows/ci.yml` | Tests and builds on pull requests and `main` |
| `.github/workflows/release.yml` | The release |
| `.claude/skills/release/SKILL.md`, `AGENTS.md`, `docs/packaging.md`, `scripts/release-notes.md` | The new way to release, in words |

---

## Phase 1: Windows on GitHub Actions (migration step 1)

### Task 1: Script tests and the release file check

**Files:**
- Create: `scripts/tests/run.sh`, `scripts/tests/lib.sh`, `scripts/tests/stubs/gh`, `scripts/tests/test-check-release-files.sh`, `scripts/check-release-files.sh`

**Interfaces:**
- Produces:
  - `scripts/tests/run.sh [name-filter]`: runs every `test_*` function of every `scripts/tests/test-*.sh` in a subshell, prints `ok`/`FAIL <name>` per test and a total, exits 1 on any failure.
  - `lib.sh`: `assert_eq <actual> <expected>`, `assert_contains <haystack> <needle>`, `assert_fails <cmd...>` (passes if the command exits non-zero, and keeps its stderr in `$LAST_ERR`), `new_repo <version> <build>` (a git repo in a temp dir with a minimal `project.yml` holding two targets with those values, a `Mac/App/WhatsNew.swift` and `Sources/UsageEngine/WhatsNew.swift` at revision 1, one commit; exports `GAS_ROOT`, cds into it), `new_origin` (a bare repo set as `origin` of the current repo, `main` pushed).
  - `stubs/gh`: logs `"$*"` as one line to `$GH_LOG`, then sources `$GH_HANDLER` and calls `gh_handle "$@"`; the test defines `gh_handle` and its exit code.
  - `scripts/check-release-files.sh [--only mac|windows] <dir> <version>`: exit 0 when `<dir>` holds exactly the expected names (5, or the 3 Mac or 2 Windows names with `--only`) and each `.sha256` matches its file; else exit 1 with one line naming the problem. Uses `shasum -a 256` when present, else `sha256sum`.

- [ ] **Step 1: Write the harness and the failing tests** in `test-check-release-files.sh`:
  - `test_accepts_the_five_files`: 5 files with right checksums → exit 0.
  - `test_refuses_a_missing_file`: no `.exe.sha256` → fails, `$LAST_ERR` contains `gas-1.0.42-windows-x64.exe.sha256`.
  - `test_refuses_an_extra_file`: also `notes.txt` → fails, names `notes.txt`.
  - `test_refuses_a_bad_checksum`: `.pkg.sha256` of other bytes → fails, names `gas-1.0.42.pkg`.
  - `test_refuses_a_sha256_naming_another_file`: the `.exe.sha256` line names `gas-1.0.41-windows-x64.exe` → fails.
  - `test_only_windows_accepts_two_files` and `test_only_mac_refuses_windows_files`.
- [ ] **Step 2: Run** `scripts/tests/run.sh check-release-files` → every test FAILs (script missing).
- [ ] **Step 3: Implement** `scripts/check-release-files.sh` as specified.
- [ ] **Step 4: Run** `scripts/tests/run.sh` → all `ok`.
- [ ] **Step 5: Commit** `test(release): script tests and a check of the release files`.

### Task 2: Windows files built on GitHub Actions

**Files:**
- Create: `.github/workflows/release-windows.yml`

**Interfaces:**
- Consumes: `scripts/check-release-files.sh --only windows`, `scripts/windows/build.ps1` (unchanged).
- Produces: artifact `windows-files` (2 files); the workflow is reused as the fallback in Task 9.

- [ ] **Step 1: Pin Swift.** Ask the "gas Windows support" session (or the owner) for `swift --version` on the PC. Pin that exact version as `SWIFT_VERSION` in the workflow's `env:`. It must be 6.4.0 or newer: before 6.4 the static libraries `build.ps1` links are not in the default SDK. If the PC is older, stop and ask the owner which version to use.
- [ ] **Step 2: Write the workflow.**
  - Triggers: `push: tags: ['v*']`, and `workflow_dispatch` with input `tag` (string, required) and `upload` (boolean, default `false`).
  - Job `windows` on `windows-2022`, `permissions: contents: read`, `timeout-minutes: 60`: checkout the tag; `compnerd/gha-setup-swift` with `swift-version: swift-${SWIFT_VERSION}-release` and `swift-build: ${SWIFT_VERSION}-RELEASE`; `pwsh scripts\windows\build.ps1 -BuildRoot C:\gas-build`; upload `C:\gas-build\dist\gas-*-windows-x64.exe*` as `windows-files`.
  - Job `upload` on `ubuntu-latest`, `needs: windows`, `if:` a tag push or `inputs.upload`, `permissions: contents: write`: download `windows-files`; `check-release-files.sh --only windows`; wait up to 30 minutes, every 60 s, until `gh release view <tag>` reads as a draft (stop with a message if it is published or never appears); `gh release upload <tag> <2 files>`; read the release back and compare the sizes.
- [ ] **Step 3: Trial without upload** (after the PR is merged, so the workflow exists on `main`): `gh workflow run release-windows.yml -f tag=v1.0.41 -f upload=false`. Expected: green; the artifact's `.exe` installs on the PC and starts. Record the job's minutes.
- [ ] **Step 4: Fallback check.** Confirm with the Windows session that its `publish.ps1` change (accept a draft) is committed to the repo, so the PC can still upload if this workflow fails at the first real release.
- [ ] **Step 5: Commit** `build(release): build the Windows files on GitHub Actions`. This PR is the one for phases 1 and 2. In the first real release after it, the Mac agent waits for this run before `finish-release.sh`.

---

## Phase 2: CI on pull requests and `main` (migration step 2)

### Task 3: `ci.yml`

**Files:**
- Create: `.github/workflows/ci.yml`

**Interfaces:**
- Produces: check runs named exactly `ci-scripts`, `ci-mac`, `ci-windows` on every commit of `main`; Task 6 reads them.

- [ ] **Step 1: Write the workflow.** Triggers: `pull_request`, `push: branches: [main]`, `workflow_dispatch`. `permissions: contents: read`. `concurrency` per ref, cancel in progress.
  - `ci-scripts` on `ubuntu-latest`: `scripts/tests/run.sh`.
  - `ci-mac` on `xcode-27`: select Xcode `XCODE_VERSION: "27.3"` (`sudo xcode-select -s` the first `/Applications/Xcode_27.3*.app`), print `xcodebuild -version` to the step summary, `brew install xcodegen`, `scripts/tests/run.sh`, `swift test`, then the build command from AGENTS.md (no key, no signing).
  - `ci-windows` on `windows-2022`: the Swift setup of Task 2 (same `SWIFT_VERSION`), then `pwsh scripts\windows\build.ps1 -BuildRoot C:\gas-build` (tests, app, installer).
  - Only on `workflow_dispatch`: upload the Mac app (zipped with `ditto -c -k --keepParent`) and the Windows installer as artifacts.
- [ ] **Step 2: Run** it on its own PR. Expected: all three green. Compare the printed Xcode build with the owner's `27C47` and write both in the PR description.
- [ ] **Step 3: Try the apps:** start it by hand on the PR branch, download both artifacts, run each once (the Mac app ad-hoc signed per AGENTS.md).
- [ ] **Step 4: Commit** `build(ci): tests and builds of both apps on every pull request`. Open the PR for phases 1 and 2 (asks the owner first).
- [ ] **Step 5: Owner, after merge:** Settings → Rules → `main` → add "Require status checks to pass" with `ci-scripts`, `ci-mac`, `ci-windows`.

---

## Phase 3: The whole release on GitHub Actions (migration step 3)

### Task 4: Version and build

**Files:**
- Create: `scripts/set-version.sh`, `scripts/next-version.sh`, `scripts/tests/test-version.sh`

**Interfaces:**
- Produces:
  - `scripts/set-version.sh <version> <build>`: replaces the value of every `MARKETING_VERSION:` and `CURRENT_PROJECT_VERSION:` line in `$GAS_ROOT/project.yml`; fails if the file then has no line or a different value on any of them; never touches other lines. Portable `sed` into a temp file (BSD, GNU, Git Bash).
  - `scripts/next-version.sh [version]`: prints exactly two lines, `version=<v>` and `build=<n>`, with the rule of `scripts/mac/release.sh` lines 261–274 (count on from the higher of `project.yml` and the highest `v*` tag; build is the higher of the two builds plus one; a given version must match `^[0-9]+(\.[0-9]+){1,3}$`).

- [ ] **Step 1: Write the failing tests:**
  - `test_set_version_changes_only_version_lines`: `new_repo 1.0.41 45`; `set-version.sh 1.0.42 46`; `git diff --numstat` shows 4 lines changed in `project.yml` only, and both targets read `1.0.42` / `46`.
  - `test_set_version_refuses_a_bad_version`: `set-version.sh 1.0 x` fails, file unchanged.
  - `test_next_version_counts_on`: repo at 1.0.41/45, tag `v1.0.41` → `version=1.0.42`, `build=46`.
  - `test_next_version_counts_on_from_a_higher_tag_that_is_not_latest`: `project.yml` on HEAD at 1.0.39/43, tag `v1.0.40` on a commit whose `project.yml` is 1.0.40/44 → `1.0.41`, `45`.
  - `test_next_version_takes_a_given_version`: `next-version.sh 1.1.0` → `version=1.1.0`, build as above.
- [ ] **Step 2: Run** `scripts/tests/run.sh version` → FAIL.
- [ ] **Step 3: Implement** both scripts.
- [ ] **Step 4: Run** `scripts/tests/run.sh` → all `ok`.
- [ ] **Step 5: Commit** `build(release): scripts that work out and write the version`.

### Task 5: What's new for both apps

**Files:**
- Modify: `scripts/check-whats-new.sh`
- Create: `scripts/tests/test-check-whats-new.sh`

**Interfaces:**
- Produces: `scripts/check-whats-new.sh [--skip mac|windows|both] <from-ref> <to-ref>`. With a `feat` commit in the range, both `Mac/App/WhatsNew.swift` and `Sources/UsageEngine/WhatsNew.swift` must have a higher `static let revision` at `<to-ref>` than at `<from-ref>` (a file missing at `<from-ref>` counts as 0). `--skip` leaves one or both out. Two arguments, as `scripts/mac/release.sh` calls it today, still work.

- [ ] **Step 1: Write the failing tests:**
  - `test_no_feature_passes`: only `fix:` commits → exit 0.
  - `test_feature_with_both_raised_passes`.
  - `test_feature_with_only_mac_raised_names_windows`: fails, `$LAST_ERR` contains `Sources/UsageEngine/WhatsNew.swift`.
  - `test_skip_windows_passes_with_only_mac_raised`.
  - `test_windows_list_missing_at_from_ref_counts_as_zero`.
- [ ] **Step 2: Run** → the new ones FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `scripts/tests/run.sh` → all `ok`.
- [ ] **Step 5: Commit** `build(release): the What's new check reads both apps`.

### Task 6: The checks before a release

**Files:**
- Create: `scripts/release-plan.sh`, `scripts/tests/test-release-plan.sh`

**Interfaces:**
- Consumes: `next-version.sh`, `check-whats-new.sh`, `scripts/release-notes.sh`, check-run names from Task 3.
- Produces: `scripts/release-plan.sh --mode dry-run|release --out <dir> [--commit <sha>] [--version <v>] [--notes-since <tag>] [--no-whats-new mac|windows|both] [--only mac|windows]`. Reads `GAS_REPO` (default `gilador/gas`) and `GITHUB_ACTOR`. Writes `<dir>/plan.env` (`version=`, `build=`, `commit=`, `latest_tag=`, `only=`) and `<dir>/notes.md`. Exits 1 with one line at the first failed check.

Checks, in this order (the stop messages say what to do, like today's `release.sh`):
1. `GITHUB_ACTOR` is an admin: `gh api repos/$GAS_REPO/collaborators/$GITHUB_ACTOR/permission --jq .permission` is `admin`.
2. The commit is `origin/main` (`--commit` is required in `release` mode and must equal it; in `dry-run` it is `origin/main`).
3. At least one commit after the latest release (`gh release view --json tagName`).
4. `check-whats-new.sh` from the latest release's commit, with `--skip` from `--no-whats-new`.
5. CI is green on the commit: `gh api repos/$GAS_REPO/commits/<sha>/check-runs` has `ci-scripts` and `ci-mac` and `ci-windows` with conclusion `success`; with `--only mac` only `ci-scripts` and `ci-mac`, with `--only windows` only `ci-scripts` and `ci-windows`.
6. No tag `v<version>` on origin and no release for it.
7. No draft release waits (`gh api repos/$GAS_REPO/releases --jq '[.[] | select(.draft)] | length'` is 0).
Then the notes: `release-notes.sh <notes-since or latest tag> <commit>`.

- [ ] **Step 1: Write the failing tests** (each with `new_repo`, `new_origin`, the fake `gh`):
  - `test_dry_run_writes_version_commit_and_notes`: all checks pass → `plan.env` has `version=1.0.42`, the commit, and `notes.md` contains the `feat` title.
  - `test_refuses_a_non_admin`: permission `write` → fails, contains `admin`.
  - `test_release_refuses_when_main_moved`: `--commit` of the previous commit → fails, contains `main`.
  - `test_refuses_red_ci`: `ci-windows` `failure` → fails, contains `ci-windows`.
  - `test_only_mac_ignores_windows_ci`: `ci-windows` `failure`, `--only mac` → passes.
  - `test_refuses_while_a_draft_waits`.
  - `test_refuses_with_no_new_commits`.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `scripts/tests/run.sh` → all `ok`.
- [ ] **Step 5: Commit** `build(release): the checks before a release in one script`.

### Task 7: Homebrew step that runs on Linux, and the app check

**Files:**
- Modify: `scripts/mac/update-tap.sh`
- Create: `scripts/mac/verify-app.sh`, `scripts/tests/test-update-tap.sh`

**Interfaces:**
- Produces:
  - `scripts/mac/update-tap.sh [--dry-run] <version>`: as today, plus `--dry-run` prints the new `version` and `sha256` lines and writes nothing; the `content` it sends is base64 on one line (`| tr -d '\n'`); it decodes with `base64 --decode` on both systems.
  - `scripts/mac/verify-app.sh <dmg> <version>`: mounts the dmg read-only (`hdiutil attach -nobrowse -readonly`, one retry after 5 s), and fails unless: `codesign -dv` shows `Signature=adhoc` and no `TeamIdentifier` other than `not set`; `Info.plist` has a non-empty `GASAnalyticsKey` (prints only `analytics key: present`); `CFBundleShortVersionString` is `<version>`. Always detaches.

- [ ] **Step 1: Write the failing tests** for `update-tap.sh` (fake `gh` serving a cask, `dist/gas-1.0.42.dmg` of known bytes):
  - `test_dry_run_prints_the_new_lines_and_writes_nothing`: output has `version "1.0.42"` and the dmg's sha; `$GH_LOG` has no `-X PUT`.
  - `test_sends_one_line_base64`: real run → the `content=` value in `$GH_LOG` has no newline and decodes to a cask with the new lines.
  - `test_already_current_writes_nothing`.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement** both scripts.
- [ ] **Step 4: Run** `scripts/tests/run.sh` → all `ok`. Then, on the Mac, `scripts/mac/package.sh dmg` with a test key in `GAS_POSTHOG_KEY` and `scripts/mac/verify-app.sh dist/gas-<v>.dmg <v>` → passes and prints no key; with `SIGN_IDENTITY` unset and no key → fails on the key.
- [ ] **Step 5: Commit** `build(release): the Homebrew step runs on Linux, and a check of the built app`.

### Task 8: Publish

**Files:**
- Create: `scripts/publish-release.sh`, `scripts/tests/test-publish-release.sh`

**Interfaces:**
- Consumes: `set-version.sh`, `check-release-files.sh`, `update-tap.sh`.
- Produces: `scripts/publish-release.sh [--only mac|windows] <version> <build> <commit>`. Uses `GH_TOKEN` and the git credentials of the checkout. Exits 1 with one line at the first problem.

Order:
1. Download the draft's assets into a temp dir (`gh release download v<v>`) and run `check-release-files.sh` on them. Stop if the release is missing.
2. Find the bump commit. If `origin/main` is `<commit>`: make it (`set-version.sh`, commit with the author and message of the Global Constraints, `git push origin HEAD:main`). If `origin/main`'s parent is `<commit>`, its message is `release: gas <v>` and its tree equals `<commit>` plus `set-version.sh`: reuse it. Otherwise stop: "main moved while the release waited; delete the draft with the owner's OK and release again".
3. If the release is a draft: `gh release edit v<v> --target <bump> --draft=false` with `--latest`, or `--latest=false` for `--only windows`. If it is already published: check that its tag points at the bump commit.
4. Read back: for a normal or Mac-only release, `releases/latest` has tag `v<v>`, the expected assets and `immutable: true`; for Windows-only, `releases/latest` is not `v<v>`.
5. Unless `--only windows`: `gh release download v<v> -p gas-<v>.dmg -D dist`, `scripts/mac/update-tap.sh <v>`, read the cask back (version and sha256).

- [ ] **Step 1: Write the failing tests** (`new_repo`, `new_origin`, fake `gh` keeping release state in a file):
  - `test_pushes_the_bump_and_publishes_as_latest`: origin `main` has one new commit `release: gas 1.0.42` whose diff is only the version lines; `$GH_LOG` has `release edit v1.0.42 --target <bump> --draft=false --latest`, then the tap `PUT`.
  - `test_stops_before_pushing_when_main_moved`: origin `main` one commit past `<commit>` → fails, contains `main moved`; origin unchanged; no `release edit` in `$GH_LOG`.
  - `test_rerun_after_the_push_does_not_bump_twice`: bump already on origin → exactly one `release:` commit, publishes.
  - `test_rerun_after_publishing_goes_on_with_homebrew`: release already published on the bump → no `release edit`, the tap `PUT` is there.
  - `test_windows_only_is_not_latest_and_skips_homebrew`: `--latest=false`, no tap call.
  - `test_refuses_a_draft_with_a_wrong_file`.
- [ ] **Step 2: Run** → FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `scripts/tests/run.sh` → all `ok`.
- [ ] **Step 5: Commit** `build(release): publish pushes the bump, publishes and updates Homebrew`.

### Task 9: `release.yml`

**Files:**
- Create: `.github/workflows/release.yml`
- Modify: `.github/workflows/release-windows.yml` (triggers: `workflow_dispatch` only, so a tag made at publish never starts it)

**Interfaces:**
- Consumes: every script above; check runs of Task 3.
- Produces: the run the `release` skill drives. Artifacts: `release-plan` (`plan.env`, `notes.md`), `mac-files`, `windows-files`.

- [ ] **Step 1: Write the workflow.**
  - `on: workflow_dispatch` with inputs `mode` (choice `dry-run`|`release`, default `dry-run`), `commit`, `version`, `notes_since`, `no_whats_new` (choice `''`|`mac`|`windows`|`both`), `only` (choice `''`|`mac`|`windows`), `build_only` (boolean). `run-name: release ${{ inputs.mode }} ${{ inputs.version }}`. `concurrency: { group: release, cancel-in-progress: false }`. `env:` `XCODE_VERSION: "27.3"` and the `SWIFT_VERSION` of Task 2.
  - `plan` (ubuntu, `contents: read`, `actions: read`, `checks: read`): full-history checkout of `main`; `scripts/release-plan.sh` with the inputs; write `plan.env` and `notes.md` to the step summary; upload `release-plan`; outputs `version`, `build`, `commit`. Stops the run after this job when `mode` is `dry-run`.
  - `mac` (`xcode-27`, `contents: read`, `environment: release-build`, `if:` not dry-run and `only != 'windows'`): checkout `commit`; `scripts/set-version.sh`; select Xcode; `brew install xcodegen`; `swift test`; `SIGN_IDENTITY=- scripts/mac/package.sh all` with `GAS_POSTHOG_KEY` in that step's `env:` only; `scripts/mac/verify-app.sh`; upload `mac-files`.
  - `windows` (`windows-2022`, `contents: read`, `if:` not dry-run and `only != 'mac'`): checkout `commit`; `bash scripts/set-version.sh`; Swift setup; `build.ps1`; upload `windows-files`.
  - `draft` (ubuntu, `contents: write`, `needs: [plan, mac, windows]`, `if: !failure() && !cancelled()` and not dry-run): download the file artifacts into `files/`; `check-release-files.sh` (with `--only`); if `build_only`: copy the dmg to `dist/` and run `scripts/mac/update-tap.sh --dry-run`, then stop; else `gh release create v<v> files/* --draft --target <commit> --title "gas <v>" --notes-file notes.md`.
  - `publish` (ubuntu, `contents: read`, `environment: release`, `needs: [plan, draft]`, not dry-run, not `build_only`): checkout `main` with `token: ${{ secrets.RELEASE_TOKEN }}` and full history; `GH_TOKEN: ${{ secrets.RELEASE_TOKEN }}`; `scripts/publish-release.sh` with `--only`, version, build, commit; write the release link to the summary.
- [ ] **Step 2: Lint** with `actionlint` (`brew install actionlint`) → no findings.
- [ ] **Step 3: Owner setup** (once; he does it, the agent gives the clicks): Settings → Environments → `release-build` (deployment branches: `main`; secret `GAS_POSTHOG_KEY`) and `release` (required reviewer: gilador, "Prevent self-review" off, deployment branches: `main`; secret `RELEASE_TOKEN`: a fine-grained token, repositories `gilador/gas` and `gilador/homebrew-tap`, permission Contents read and write only, no expiration).
- [ ] **Step 4: Trial after merge:** `gh workflow run release.yml -f mode=dry-run` → green, the summary shows the next version, the commit and the notes, nothing changed (`gh release list` and `git ls-remote --tags` as before). Then `-f mode=release -f commit=<head> -f build_only=true` → green; the owner installs the pkg and the installer from the artifacts; the `update-tap.sh --dry-run` output is right; the billing page shows 0. Record each job's minutes in the PR.
- [ ] **Step 5: Commit** `build(release): one workflow builds both apps, drafts, and publishes after approval`.

### Task 10: The release skill and the docs

**Files:**
- Modify: `.claude/skills/release/SKILL.md`, `AGENTS.md` (Releases section and the scripts line), `docs/packaging.md` (Release section), `scripts/release-notes.md`

**Interfaces:**
- Consumes: `release.yml` inputs and artifacts (Task 9).

- [ ] **Step 1: Rewrite the skill** with the five steps of the spec ("The `release` skill"), as commands:
  - Dry run: `GH_TOKEN="$(gh auth token --user gilador)" gh workflow run release.yml -f mode=dry-run [-f version=…] [-f notes_since=…]`; find the run with `gh run list --workflow release.yml --event workflow_dispatch --limit 1 --json databaseId,createdAt`; `gh run watch <id> --exit-status`; `gh run download <id> -n release-plan`.
  - Compare `xcodebuild -version` on this Mac with `XCODE_VERSION` in `release.yml`; say so if they differ.
  - Show `plan.env` and `notes.md`; wait for a yes.
  - Release run with `-f mode=release -f commit=<commit from plan.env>` and the same options.
  - When the run waits: give the draft's link; approve only on the owner's own "approve" in chat, with `gh api -X POST repos/gilador/gas/actions/runs/<id>/pending_deployments -F 'environment_ids[]=<id of release>' -f state=approved -f comment="approved in chat"`.
  - Check: the two commands of today's step 7 (latest release with 5 assets, the cask).
  - Failure table from the spec, short. `only` and `no_whats_new` only with the owner's OK. Never publish, delete or re-tag by hand.
- [ ] **Step 2: Update `AGENTS.md`** Releases section to the new steps (dry run → yes → release run → approval → check), keeping every rule; and **`docs/packaging.md`** Release section the same; keep "Make the draft by hand" out.
- [ ] **Step 3: Add the Windows lines to `scripts/release-notes.md`**, after the Mac steps: `**Windows**`, then "Download the `-windows-x64.exe` below and run it. It isn't signed, so Windows may show "Windows protected your PC": click **More info**, then **Run anyway**." Show the owner the wording before the commit.
- [ ] **Step 4: First real release**, with the owner, through the skill. Expected: the end state of the skill's check step. The way back if it fails before the approval: release with `scripts/mac/release.sh`, start `release-windows.yml` by hand with `upload=true`, then `finish-release.sh`.
- [ ] **Step 5: Commit** `docs(release): release with the workflow, through the release skill`, then open the phase 3 PR (asks the owner first).

---

## Phase 4: Clean up (migration step 4)

### Task 11: Remove the two-machine release

Start only after two releases made by `release.yml` and the owner's OK.

**Files:**
- Delete: `scripts/mac/release.sh`, `scripts/mac/publish.sh`, `scripts/mac/finish-release.sh`, `scripts/windows/publish.ps1`, `.github/workflows/release-windows.yml`
- Modify: `docs/packaging.md` (script table), `docs/adr/0020-a-release-is-a-draft-until-it-has-both-apps.md` (status: "Amended by 0021")

- [ ] **Step 1:** `grep -rn "release.sh\|publish.sh\|finish-release\|publish.ps1\|release-windows" --exclude-dir=.git .` → only the files above, the spec, the plan and the ADRs.
- [ ] **Step 2:** Delete and update.
- [ ] **Step 3:** `scripts/tests/run.sh` → all `ok`; CI green on the PR.
- [ ] **Step 4: Commit** `chore(release): remove the two-machine release scripts`; open the PR (asks the owner first).

---

## To verify while building (from the spec, with the task that settles it)

- A draft's target can change before publishing, and its tag is made on that commit, with immutable releases on: Task 9, `build_only` cannot show it, so Task 10's first release is the test; `publish-release.sh` reads the tag back.
- The owner's token passes the ruleset on `main` through his admin bypass from a workflow: first real release (Task 10). If refused, stop and tell the owner; nothing is public yet, only the draft.
- `GITHUB_TOKEN` with `contents: read` can read the collaborator permission, the check runs and the drafts list (Task 9 dry run). If the drafts list is empty because of the read token, give `plan` `contents: write` (it uses no outside action except `actions/checkout`).
- `hdiutil` on the runner: Task 9's `build_only` run.
- The `xcode-27` runner costs nothing: the billing page after Task 9's trial.
- The real minutes of each job: written in the PRs of Tasks 2, 3, 9.
