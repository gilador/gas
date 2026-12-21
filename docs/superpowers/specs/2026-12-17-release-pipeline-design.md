# Release pipeline for both apps

Status: proposed, waits for the owner's decision. Nothing in this spec is built yet. Revised on 2026-12-17 after the owner asked for the workflow to do the version bump, with a dry run first, driven by the `release` skill. Revised on 2026-12-21: the owner chose that the workflow pushes the bump commit to `main` (option A).

## Why

A release of gas must carry the Mac files and the Windows files (ADR 0017), and GitHub locks a release once it is published (ADR 0020). Today two machines build it by hand. On 2026-12-17 this went wrong four ways:

- The PC's upload to the published v1.0.39 was refused, because the release was already locked.
- What's new and the release notes on the Mac said "Now on Windows" before a Windows download existed.
- v1.0.40 had to be a Windows-only release that is not the latest, because every Mac reads `releases/latest` and needs the pkg there (`Sources/UsageCore/Update/ReleaseClient.swift`).
- Each release took several hand-offs between two agents and the owner.

The owner's goal, in his words: "plan the release pipeline for both platforms. Should support 1-3 releases a week, and with no costs, resulting a release for Windows and Mac."

## Goals

- One release with 5 files: `gas-<v>.pkg`, `gas-<v>.dmg`, `gas-<v>.pkg.sha256`, `gas-<v>-windows-x64.exe`, `gas-<v>-windows-x64.exe.sha256`. It is published only when all 5 are there and checked.
- The owner does two things per release: says yes to the version, the commit and the notes that a dry run shows, and approves the publish. No PC, no second agent, and no build on his Mac.
- Zero cost at 1 to 3 releases a week.
- Every rule of today stays: admins only, the owner's OK, the What's new check, tests on both systems, the PostHog key never exposed, ad-hoc signing, the Homebrew tap, release notes, nothing published by hand.

## Non-goals

- No paid signing: no Developer ID, no notarization, no Windows certificate.
- No change to how the apps find updates. Both still read `releases/latest`.
- No nightly or beta channel.
- This spec does not build the pipeline, and no release is run to write it.

## Anti-goals (a failure even if it works)

- A release that is public with fewer than 5 files, or a latest release without the pkg.
- The PostHog key in a log, in a pull-request build, or reachable from a fork.
- A credential on GitHub that can push to `main` without the owner's approval of that very run.
- A pipeline that costs money, or that needs the owner at two machines.
- A Mac build made with an older Xcode than the one the owner tested with, without anyone noticing.

## How a release works today

1. Mac: `scripts/mac/release.sh` checks admin rights, the key, a clean `origin/main` and What's new, runs `swift test`, pushes the version bump, builds the pkg, dmg and `.sha256`, pushes the tag and makes a draft.
2. PC: `scripts/windows/publish.ps1 -Tag v<v>` runs `swift test` and `dotnet test`, builds the installer and uploads 2 files. (The copy in the repo still refuses a draft; the fix is only on the PC.)
3. Mac: `scripts/mac/finish-release.sh` checks the 5 files, publishes as the latest and updates the Homebrew cask.

Hand-offs: owner → Mac agent → owner (yes) → owner → PC agent → owner → Mac agent.

## Facts checked on 2026-12-17

From GitHub's and Swift's own pages, and from the repo's settings through the API.

| Fact | Result | Source |
| --- | --- | --- |
| Standard GitHub-hosted runners are free and unlimited for public repos. Larger runners are billed. | Verified | docs.github.com: GitHub-hosted runners; GitHub Actions billing |
| Limits: 6 hours a job, 20 jobs at once on Free, 5 of them macOS. | Verified | docs.github.com: Actions limits |
| macOS images: `macos-26` (= `macos-latest`) has Xcode 26.0.1 to 26.6 only. The `xcode-27` image (macOS 27, arm64) has Xcode 27.0 to 27.3, default 27.1. `xcodegen` is not installed; Homebrew is. | Verified | actions/runner-images readmes |
| gas needs the macOS 26 SDK or newer (`#available(macOS 26.0, *)` in `Mac/App/GlassBackground.swift`). The owner builds with Xcode 27.3. | Verified | this repo, this Mac |
| Windows images (`windows-2022`, `windows-2025`): .NET 10 SDK, Inno Setup 6.7.1, `gh`, vswhere and the VC redist component are installed. Swift is not. | Verified | actions/runner-images readmes |
| Swift for Windows: 6.0 to 6.4.4 can be installed. `compnerd/gha-setup-swift` and `SwiftyLab/setup-swift` install a pinned version and set `SDKROOT` and `PATH`. | Verified | swift.org; the actions' READMEs |
| The static libraries that `build.ps1` links (`swift_static\windows\x86_64`) are in the default SDK from Swift 6.4. In 6.3 they are in `WindowsExperimental.sdk`. In 6.2 they do not exist. | Verified from the installer sources | swiftlang/swift-installer-scripts |
| A workflow started by a pull request from a fork gets no secrets, and its token is read-only. | Verified | docs.github.com: Events that trigger workflows |
| Environment secrets reach only jobs that name the environment, and only after a required reviewer approves. | Verified | docs.github.com: Deployments and environments |
| Environments with required reviewers, and limits on branches and tags, are free for public repos. A job waits up to 30 days. Self-approval is allowed unless turned off. | Verified | same page; Actions limits |
| Immutable releases: assets and the tag lock at publish. A draft can still change. GitHub's own order is draft → attach → publish. Title and notes stay editable. | Verified | docs.github.com: Immutable releases |
| A workflow's `GITHUB_TOKEN` with `contents: write` can create a draft, upload to it and publish it. It cannot write to another repo. | Verified | docs.github.com: REST permissions; GITHUB_TOKEN |
| Only people with write access can push a tag or start a workflow by hand. gas has one collaborator, the owner. | Verified | docs.github.com; repo API |
| `main` has a ruleset: pull request with 1 approval, signed commits, linear history. Admins bypass it. There is no tag ruleset. | Verified | repo API |
| Fine-grained tokens can be limited to one repo and can have no end date. | Verified | docs.github.com: Managing personal access tokens |

Not verified, and how the design copes:

| Open point | What the design does |
| --- | --- |
| Whether artifact storage is free for public repos. The docs speak only of private repos. | Build files are kept as artifacts for 1 day, about 150 MB. |
| Whether Xcode 27.3 on the `xcode-27` image is the same build as the owner's (its folder is named "Release Candidate"). | Step 2 prints `xcodebuild -version` and compares it with the owner's `27C47`. |
| Whether the workflow's own token can push to `main` past the ruleset. Reports say no. | The bump is pushed with the owner's own token, which passes as his admin bypass. |
| Whether two jobs can upload to one draft at the same time. | One job creates the draft with all 5 files. |
| Whether `swift build --static-swift-stdlib` with the flags of `build.ps1` works on a runner as on the PC, and the missing Python 3.10 and Windows SDK 22000 matter. | Step 1 has a trial run that touches no release. |
| How long the jobs take. One blog reports 90 seconds for the Swift install. | The minutes below are estimates. The trial runs give real numbers. |
| Approving from the GitHub phone app. Only a 2021 note says so. | The web page and the API are enough. |
| Which Swift version the PC uses. It is not in the repo. | The builder asks the Windows session and pins the same one. |

## Approaches

1. **Both apps built on GitHub Actions, and the workflow owns the version (recommended).** The `release` skill starts one workflow, first as a dry run. The workflow picks the version, tests and builds both apps on GitHub's machines, makes the draft with all 5 files in one step, waits for the owner's approval, publishes and updates Homebrew. Nothing runs on the Mac.
   - Good: one place does everything; a dry run first; no PC; a release can start from any machine; clean, repeatable builds; a failed release leaves nothing behind.
   - Costs: the PostHog key and a token that can push to `main` and to the tap repo live in GitHub; the Xcode and Swift versions are pinned in a file and must be raised by hand.
2. **Windows on GitHub Actions, the Mac built on the owner's Mac.** The Mac works as today. The tag starts a workflow that builds the installer and uploads it to the Mac's draft. The Mac then runs `finish-release.sh`.
   - Good: removes the PC and all the hand-offs around it with one small workflow; no secret on GitHub at all today (the Windows app sends no analytics yet); the Mac build uses the owner's own Xcode.
   - Costs: the Mac and an agent session must stay up about 25 minutes; the Mac build still depends on one machine's state.
   - This is also step 1 of the way to approach 1, so choosing 1 does not lose it.
3. **Two machines, fewer steps.** The Mac script starts the PC build itself over SSH, waits, then publishes.
   - Good: nothing on GitHub changes; no secrets leave the two machines.
   - Costs: the PC must be on and reachable; Windows needs an SSH server and a signed-in `gh`; every failure of the PC, the network or the shared drive stops a release.

How the version gets set, inside approach 1:

- **A. The workflow pushes the bump commit to `main` when the owner approves the publish (chosen by the owner, 2026-12-21).** `main` keeps its `release: gas <v>` commits and `project.yml` keeps following the releases, as today. The workflow's own token cannot push past the ruleset on `main`, so this needs a stored token of the owner's, which passes as his admin bypass. It sits in the `release` environment and can be read only after his approval. A failed or rejected release still leaves nothing, because the push happens only at publish.
- **B. A release pull request.** The workflow opens a PR with the bump, and merging it is the yes. No token that can push to `main`, but one more PR per release, and Actions must be allowed to open pull requests.
- **C. No bump commit.** The version lives only in the tag. No token and no PR, but `project.yml` on `main` stops following the releases and test builds must take their version from the newest tag.
- **A script on the Mac pushes the bump and the tag, and the tag starts the workflow** (the first draft of this spec). It keeps `project.yml` in step, but a release needs the Mac, and a failed build leaves a tag and a bump commit behind.

Dropped:

- **The PC as a self-hosted runner.** Free, but GitHub advises against self-hosted runners on public repos, because a pull request could run code on the PC (from GitHub's security guide; not re-read today).

Recommended: approach 1, reached through approach 2. The owner can stop after step 1 if the Mac build should stay local.

## Design (approach 1)

```
owner: "release"
  └─ release skill: start the workflow, mode dry-run
       └─ GitHub: plan                      version, commit, notes        (about 1 min)
owner: "yes"
  └─ release skill: start the workflow, mode release, for that commit and version
       └─ GitHub: plan ── mac ─────┐
                      └── windows ─┴─ draft (5 files) ── WAIT ── bump on main ── publish ── Homebrew
owner: "Approve" (after trying the files, if he wants)        ▲
```

### The `release` skill

`.claude/skills/release/SKILL.md` stays the one way to release, and other agents follow the same file. Its steps become:

1. Start `release.yml` with `mode: dry-run` (`gh workflow run`), wait for it, and read the result.
2. Show the owner the version, the commit and the release notes. Wait for a yes.
3. Start `release.yml` with `mode: release`, the commit and the version the dry run showed. If `main` moved in between, the run stops and the skill starts over.
4. When the run waits for approval, give the owner the link to the draft. On his yes, approve the run (or he clicks Approve himself).
5. Check that `releases/latest` is the new version with 5 files and that the Homebrew cask points at it. Report the link.

The owner can also do steps 1 and 3 from the Actions page on GitHub, without any agent.

### `.github/workflows/release.yml`

Started only by hand (`workflow_dispatch`), so only by someone with write access. One release runs at a time.

Inputs: `mode` (`dry-run`, the default, or `release`), `commit` (needed for `release`), `version` (optional, like today's argument), `notes_since` (today's `--notes-since`), `no_whats_new` (`mac`, `windows` or `both`; today's `--no-whats-new`), `only` (`mac` or `windows`; today's `--mac-only` and `--win-only`), `build_only` (builds both apps and stops before the draft, for trying the pipeline).

| Job | Runs on | Does | Token | Secrets |
| --- | --- | --- | --- | --- |
| `plan` | Ubuntu | All of today's checks from `scripts/mac/release.sh`: the person who started the run is an admin; the commit is the head of `main`; there are commits after the latest release; What's new; no tag or release for the version; no other draft is waiting. New: CI is green for the commit. Works out the version (the highest tag plus one, or the input) and the release notes (`scripts/release-notes.sh`). Writes the version, the commit and the notes to the run's summary. **A dry run ends here and changes nothing.** | read | none |
| `mac` | `xcode-27` | Checks out the commit and writes the version into `project.yml` in the working copy. Selects the pinned Xcode. `brew install xcodegen`. `swift test`. `SIGN_IDENTITY=- scripts/mac/package.sh all`. Checks, on the app inside the built dmg (`package.sh` removes its working copy): the signature is ad-hoc with no team; the key is in `Info.plist` (without printing it); the version is right. The pkg matches its `.sha256`. Keeps the 3 files as an artifact. | read | PostHog key |
| `windows` | `windows-2022` | The same checkout and version. Installs the pinned Swift. `scripts\windows\build.ps1` (it runs `swift test` and `dotnet test`, builds, and makes the installer and its `.sha256`). Keeps the 2 files as an artifact. | read | none today |
| `draft` | Ubuntu | Takes both artifacts. Checks that there are exactly the 5 names and that both checksums match. Creates the draft for `v<version>` at the commit, with all 5 files and the notes from `plan`, in one command. | write | none |
| `publish` | Ubuntu | **Waits for the owner.** Then: downloads the draft's files and checks them again; checks that `main` is still at the commit (else stops, see failures); pushes the bump commit `release: gas <version>` on top of it, which changes only the two version lines in `project.yml`; points the draft at the bump commit; publishes as the latest, which is when GitHub creates the tag `v<version>` on the bump commit; reads `releases/latest` back (the tag, the commit, 5 files, locked); downloads the public dmg and runs `scripts/mac/update-tap.sh`; reads the cask back. | write | release token |

- The build jobs have a read-only token, and the jobs that can write use no outside actions. So an outside action can never write to the repo.
- Outside actions are pinned to a commit, not a version tag.
- The key is given only to the packaging step, not to the whole job.
- `publish` can be run again: if the bump commit is already on `main` it does not push it twice, and if the release is already out it goes on with the Homebrew step.
- The draft is made only when both builds passed, so a half-filled draft cannot exist.
- No tag and no commit exist until the owner approves. Before that moment a release can be given up without a trace.
- The files are built from the commit with the version written into `project.yml`, and the bump commit is exactly that change. So the tag points at the source the files were built from.
- `only: mac` publishes with the 3 Mac files as the latest. `only: windows` publishes the 2 Windows files, not as the latest, without Homebrew. Both need the owner's OK, as today, and he still approves the publish. With `only`, `plan` asks only for that app's CI jobs to be green.
- A `build_only` run also runs `update-tap.sh --dry-run`, so the Homebrew step is tried before a real release.

### The version

- As today: `plan` works out the version (the highest tag plus one, or the input) and the build number (`CURRENT_PROJECT_VERSION` plus one, counting on from the highest tag, as `scripts/mac/release.sh` does now).
- The build jobs write both into `project.yml` in their working copy (both `MARKETING_VERSION` entries, so `Windows/Directory.Build.props` and the scripts read it as before).
- `publish` pushes the same change as the commit `release: gas <version>` to `main`, after the approval. So `main` looks as it does today: feature pull requests, and a release commit between them. There is no release pull request.
- The push uses the release token (below), as the owner. It passes the ruleset on `main` through his admin bypass, as his own bump pushes do today. Pushes with that token start other workflows, so `ci.yml` runs on the bump commit; that is harmless.

### `.github/workflows/ci.yml`

On every pull request and every push to `main`: `swift test` on macOS, `swift test` and `dotnet test` on Windows, and a build of both apps without the key and without signing. No secrets. It makes ADR 0011's rule ("must pass the tests on both before it is pushed") automatic, and it is what `plan` asks for.

### Secrets and environments

| Environment | Who may use it | Required reviewer | Secret |
| --- | --- | --- | --- |
| `release-build` | branch `main` | none | `GAS_POSTHOG_KEY` |
| `release` | branch `main` | the owner | `RELEASE_TOKEN`: one fine-grained token of the owner's for two repos only, `gilador/gas` and `gilador/homebrew-tap`, with Contents read and write and nothing else, no end date |

- A pull request, from a fork or not, cannot reach either environment. `ci.yml` names none.
- `pull_request_target` is never used.
- The owner creates both secrets himself. No agent sees their values.
- `RELEASE_TOKEN` can push to `main` past the ruleset, so it is the strongest secret here. What keeps it safe: only the `publish` job names the `release` environment; that job runs only from `main`, and only after the owner approves that one run; the job uses no outside actions; the token has no Workflows permission, so it cannot change any workflow. If it ever leaks, the owner revokes it in his settings and makes a new one.
- `scripts/mac/update-tap.sh` already takes another account through `GH_TOKEN`. It has only ever run on macOS, so it gets two small changes: `base64` output on one line (GNU `base64` wraps it), and a `--dry-run` that shows the new cask and writes nothing.

### Pinned tools

- Mac: the `xcode-27` image and one Xcode version, the same as on the owner's Mac. When he moves to a new Xcode, the pin moves in a pull request. The `release` skill compares the Xcode on the Mac it runs on with the pin and says so when they differ.
- Windows: `windows-2022` (it has the Visual Studio 2022 parts and the Windows SDK that swift.org lists; Visual Studio on `windows-2025` is changing right now) and one Swift version, the same as on the PC.
- .NET 10 and Inno Setup come with the image.

### What the owner does

1. Says "release". About a minute later he reads the version, the commit and the notes from the dry run. Says yes.
2. About 25 minutes later GitHub tells him a release waits. He can download the files from the draft and try them. He clicks Approve, or tells the agent to approve.

### What ends up on GitHub

- Two workflow runs with their logs: the dry run and the release.
- One release, the latest, locked, with 5 files and GitHub's own attestation for them, and its tag `v<v>` on the released commit.
- A commit in the Homebrew tap that points the cask at the new dmg.
- The commit `release: gas <v>` on `main`, pushed by the workflow as the owner, as today.

## How the guarantees are kept

| Guarantee | Today | In the pipeline |
| --- | --- | --- |
| Admins only | The scripts check `gh`. | Only someone with write access can start the workflow, and the owner is the only one. `plan` stops unless the person who started the run is an admin. The only reviewer of `release` is the owner. |
| The owner's OK | A yes in the chat before `release.sh`. | The same yes, after the dry run, and the approval before publishing. Nothing public or lasting happens before the approval, the bump commit included. |
| What's new | `check-whats-new.sh`, Mac list only. | The same script in `plan`, now for both lists: `Mac/App/WhatsNew.swift` and `Sources/UsageEngine/WhatsNew.swift`. |
| Tests on both systems | `swift test` on the Mac; `swift test` and `dotnet test` on the PC, after the tag. | On every pull request, and again in the release run before any file is made. |
| PostHog key | A local file; the scripts never print it. | An environment secret that only release jobs started from `main` can read. Fork and pull-request runs get no secrets. GitHub hides it in logs, and the scripts still never print it. The local file is no longer needed for a release. |
| Ad-hoc signing | `SIGN_IDENTITY=-`. | The same, and the runner has no certificate at all. The job fails if the signature names a team. |
| Homebrew tap | `update-tap.sh` from the Mac. | The same script, in `publish`, with the dmg downloaded from the public release. |
| Release notes | `release-notes.sh` from commit titles. | The same script, run in `plan`. The release run stops if the commit is not the one the dry run showed, so the notes are the ones the owner read. |
| Nothing by hand | Only `finish-release.sh` publishes. | Only the `publish` job publishes. |
| Complete or not public | `finish-release.sh` counts 5 files. | `draft` creates all 5 at once; `publish` counts and checks them again. |
| A latest release always has the pkg | `--win-only` is never the latest. | The same rule in `only: windows`. |
| `origin/main` only, at least one new commit | The script checks both. | `plan` checks both. There is no working tree to be dirty. |

## Cost

- **Money: zero.** Standard runners are free and unlimited for public repos. No larger runners, no paid service, no certificates. If the repo ever became private, the macOS minutes would use up the free allowance fast.
- **Runner time for one release (estimates):** dry run 1, `plan` 1, `mac` 10 to 15, `windows` 15 to 25, `draft` 1, `publish` 2 minutes. About 30 to 45 runner minutes, and about 25 minutes from the yes to "waiting for approval".
- **At 1 to 3 releases a week:** about 0.5 to 2.5 runner hours a week, not billed. CI adds about 30 runner minutes for each push to a pull request, not billed.
- **The owner's time:** two answers. Today it is several hand-offs and a walk to the PC.

## Failure cases

| What happens | What it leaves | Recovery |
| --- | --- | --- |
| A build fails from a runner or network fault. | Nothing: no tag, no draft. | "Re-run failed jobs" on the same run. |
| A build fails because the code is wrong on one system. | Nothing. | Fix it in a pull request and release again. The version number is still free. CI on pull requests should make this rare. |
| The workflow itself is wrong. | Nothing, or a draft. | Fix the workflow on `main` and start it again. |
| `main` moved between the dry run and the release. | Nothing. | The release run stops in `plan`. The skill runs the dry run again and shows the new notes. |
| `main` moved while the release waited for approval. | A complete draft. | `publish` stops before the push: the files were built without the new commits. Delete the draft with the owner's OK and release again. |
| The bump was pushed, then publishing failed. | A bump commit on `main`, a draft. | Re-run `publish`; it sees the bump and does not push it again. |
| The owner does not approve, or rejects. | A complete draft that nobody outside can see. No tag. The latest release is unchanged. | Approve later (it waits 30 days), or delete the draft with the owner's OK; its number is free again. `plan` stops while a draft waits. |
| Publishing worked, the Homebrew step failed. | A public release, an old cask. | Re-run `publish`; it skips to Homebrew. Same as today's "run `update-tap.sh`". |
| A tag exists but no release (someone pushed a tag by hand). | A tag. | `plan` stops, because the version is taken. Release with the next number, or delete the tag with the owner's OK. The pipeline itself cannot cause this. |
| A bad release was approved. | A locked public release. | A new release with the fix, as today. Never delete or re-tag. |
| One app cannot be built and the other needs a fix now. | — | Start with `only: mac` or `only: windows`, with the owner's OK. Known limit, unchanged: installed Windows copies read `releases/latest`, so a Windows-only release reaches only people who download it by hand. |
| A fix for one app only, both can be built. | — | A normal release with both. The other app gets an update with nothing new (ADR 0017 accepts this). |
| GitHub Actions is down, or an image loses the pinned Xcode. | Nothing. | Wait, or raise the pin. Until step 4 the old scripts still work. |
| Two releases are started at once. | — | The workflow runs one release at a time; the second waits, and then stops in `plan` because a draft waits. |

## Migration

Each step is one pull request and can be tried without touching a release. The owner can stop after any step.

1. **Windows on GitHub Actions.** *Removes the PC, the Windows agent and both hand-offs around them. Needs no secret.*
   - A workflow with two jobs: `windows` (as above, but it builds the tag the Mac pushed) and `upload`, which waits for the Mac's draft and adds the 2 files to it. The Mac flow does not change; its agent waits for the run and then runs `finish-release.sh`.
   - Try it: start it by hand for an existing tag without the upload. Install the artifact on the PC and compare it with the PC's own build.
   - If the upload fails at the first real release, the release is still a draft: the PC adds the files as today. For that, the PC's change to `publish.ps1` (accept a draft) must be in the repo first; the Windows session owns it.
2. **CI for pull requests and `main`.** *Proves the Mac build on GitHub's machines and makes "tests on both systems" automatic.*
   - `ci.yml` as above. No secrets.
   - Try it: the pull request that adds it runs it. Compare `xcodebuild -version` with the owner's, and run the built app once from the artifact.
3. **The whole release on GitHub Actions.** *Removes the Mac from the release: no local build, no local bump, no wait at the Mac.*
   - The owner creates the two environments and the two secrets (about 10 minutes, once).
   - `release.yml` as above and the new `release` skill.
   - Try it: a dry run (changes nothing), then a `build_only` run; install the pkg and the installer it built. Then one real release with the approval step.
   - The way back, until step 4: release with `scripts/mac/release.sh` as before, let step 1's workflow add the Windows files, then `finish-release.sh`. Both ways bump `project.yml` the same way.
   - `AGENTS.md` (Releases), `docs/packaging.md` and ADR 0021 change in this pull request. `scripts/release-notes.md` gets the Windows install lines.
4. **Clean up**, after two good releases: remove `scripts/mac/release.sh`, `publish.sh`, `finish-release.sh`, `scripts/windows/publish.ps1` and step 1's workflow. The build scripts stay; the workflow and local test builds use them.

Steps 1 and 2 can share one pull request if the owner prefers fewer.

What stays manual:

- Saying "release", the yes, and the approval.
- What's new entries, and the owner's local test of every app change before a pull request.
- Raising the pinned Xcode and Swift versions.
- A release of one app only.
- Deleting a draft that was given up.

## Changes to rules and decisions

- ADR 0021 (proposed with this spec) moves the whole release, the version included, from the two machines to GitHub Actions. It changes the "who does what" of ADR 0020; it keeps the rule that a release is a draft until it has both apps.
- ADR 0017's "until one machine builds both" is settled by it.
- ADR 0010 stays true: the key is added only by the release build. Where the key is kept changes.
- `AGENTS.md` says "the script releases `origin/main` only, from a clean working tree" and names `release.sh` and `finish-release.sh`. Those lines change in step 3.

## Open questions for the owner

1. **One approval or two?** Do you want the approval before publishing (recommended at least for the first releases: it is the only moment to try the files GitHub built, and publishing cannot be undone), or is the yes after the dry run enough and the pipeline publishes by itself when all 5 files pass?
2. **Secrets on GitHub.** Approach 1 puts the PostHog key, and one token of yours that can push to `main` and to the tap repo, into GitHub environments, behind your approval. OK?
3. **One-app releases.** Keep `only: mac` and `only: windows` as options you must OK (recommended), or drop them so that every release has both apps, always?
4. **CI as a rule.** Once CI exists, should a pull request need green checks before it can merge? (You could still bypass it as admin.)

## Decided by the owner

- The workflow, started by the `release` skill with a dry run first, owns the version (2026-12-17).
- The workflow pushes the bump commit to `main`, with a stored token, after his approval (option A, 2026-12-21).
- All the way to approach 1: both apps built and published by GitHub Actions, through migration steps 1 to 4 (2026-12-21).

## Calls made in this spec

Small choices the owner did not make. Say so if one is wrong.

- One token for both the push to `main` and the tap, not two, so the pipeline keeps two secrets. A GitHub App is not used, because it is not verified that an App can be put on the ruleset's bypass list of a personal repo.
- The Windows job runs on `windows-2022`, not `windows-latest`.
- A feature needs a higher What's new revision in both apps, unless `no_whats_new` names one.
- A different Xcode on the Mac and in the pipeline is a warning, not a stop.
- GitHub creates the tag at publish, on the bump commit, so it is a plain tag, not an annotated one.
- The dry run is the `plan` job alone. It does not build.

## To verify while building

- That a draft's target commit can be changed before it is published, and that it gets its tag on that commit when it is published, also with immutable releases on.
- That the owner's fine-grained token passes the ruleset on `main` (pull request, signed commits) through his admin bypass when used from a workflow.
- That `gh` in a workflow sees a draft a user made, and can upload to it (step 1).
- That the workflow token can read a collaborator's permission for the admin check, and the CI result of a commit.
- That `hdiutil` works on the runner; add one retry if it reports a busy resource.
- That the `xcode-27` runner is billed as a standard runner: the billing page must show 0 after the first run.
- The real minutes of each job.

After the owner's decision, the next document is the plan in `docs/superpowers/plans/`.
