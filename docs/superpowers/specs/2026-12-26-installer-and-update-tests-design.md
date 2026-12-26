# Installer and update tests for the Mac and Windows apps

Status: proposed, 2026-12-26. Not built

This is phase 3 of the end-to-end tests. It replaces the section "Installers and a real update (phase 3)" of `2026-12-25-e2e-tests-design.md` (on the branch `test/e2e-harness`) and designs the part that was open there: how an old gas finds a test build

## Why

Every installed gas updates itself from the newest release. If an installer or the updater breaks, users are stuck on a version that cannot fix itself, and a published release cannot be changed (ADR 0020). Today nothing installs the built files before they are published: the release workflow checks names, checksums, the Mac signature and the version, and stops there

## Goals

1. The files that will be published are installed and started on a clean machine, for both apps
2. The previous public release, unchanged, updates itself to the new build through its own Update button, and keeps the user's settings
3. A bad download never replaces a working gas
4. The result is known before the owner approves a release

## Non-goals

- The Gatekeeper and SmartScreen warnings. They depend on a browser download and a person's click, and stay a hand check
- The clicks and the password inside Apple's Installer window (see "The Mac step the test replaces")
- The Homebrew cask. `update-tap.sh` has its own tests and a dry run in the release workflow
- Updating from every old version. The previous release is enough at first; the workflow can be given an older one

## Anti-goals

- Any change to the app that lets it take updates from another address. No environment variable, setting, hidden flag or extra trusted key, in any build
- A run on a developer's machine: the installers replace the real gas
- A test run that reaches PostHog

## What was checked on 2026-12-26

| Fact | Where |
| --- | --- |
| The update address is fixed: `api.github.com/repos/gilador/gas/releases/latest`, and downloads must start with `https://github.com/gilador/gas/releases/download/` | `Sources/UsageCore/Update/ReleaseClient.swift` |
| On Windows every redirect must also be HTTPS | `UpdateFetch` in `Sources/UsageEngine/Updates.swift` |
| Both apps check for an update 60 seconds after start, then every 6 hours | `UpdateModel.start`, `UpdateSettings` |
| On Windows the engine runs the installer silently and gas restarts by itself. On the Mac gas only opens the `.pkg`, and the user clicks through Apple's Installer | `InstallerLauncher`, `UpdateModel.update` |
| **The release dry run builds nothing.** It only plans, so installer tests cannot gate it. The files first exist in the `mac` and `windows` jobs of the release run, also with `build_only` | `.github/workflows/release.yml` |
| The Windows test installer (`-TestBuild`) does not stop a running gas, does not start gas and has another app id, so it skips the parts most likely to break | `Windows/Installer/gas.iss` |
| An uninstall on Windows keeps the settings in `%LOCALAPPDATA%\gas`, on purpose. The Mac has no uninstaller | `README.md`, `gas.iss` |
| The `xcode-27` runner often does not arrive and the job fails after 15 minutes. Installing a built package needs no Xcode, and gas runs on macOS 14 and later | issue #34, `project.yml` |
| The public Mac build has a PostHog key and would send a check-in from a test machine. The Windows app has no analytics | `scripts/mac/build-release.sh`, `Mac/App/AnalyticsService.swift` |
| Apple tightened `security add-trusted-cert`: from a script it can fail without a person's approval | [Apple forum](https://developer.apple.com/forums/thread/671582) |
| Windows' own TLS checks whether a certificate was revoked, and can refuse one that gives no place to check | [curl manual](https://man.archlinux.org/man/CURLOPT_SSL_OPTIONS.3.en) |

Not known yet, and answered by the spike: whether a GitHub runner lets the test trust its own certificate and click in gas

## Approaches for the test feed

| | How | For | Against |
| --- | --- | --- | --- |
| **A. The test machine stands in for GitHub (picked)** | On the clean runner, the hosts file sends `api.github.com` and `github.com` to a small local HTTPS server, and the machine trusts a certificate made for that run | gas is not changed at all. The real previous release is tested, byte for byte. Works for every release from the first day | Needs admin rights and a trusted test certificate, so clean runners only. The Mac part must be proven |
| B. A test address inside gas | A Debug or hidden setting changes the feed | Simple to run | Weakens the fixed address, or tests a Debug build that no user has. Releases already out do not have it |
| C. Real GitHub only | Install an older public release and let it update to the newest public one | No certificate, no server | Tests only what is already published, so it finds a broken update too late |

A is the plan. If the spike shows that the Mac runner refuses the certificate, the Mac uses C for the click-through, and the new `.pkg` is still tested by installing it over the running previous release. Windows is not affected by that

## Design

### The feed

`scripts/e2e/update-feed.py` serves the answers gas asks for: the latest-release JSON, the installer and its `.sha256`. Downloads go through one redirect, as on GitHub. It writes every request to a log. `eu.i.posthog.com` also points at it: a request for that host fails the run

A certificate authority is made for each run, valid for 7 days, and its key is deleted once the server certificate is signed. The certificate names a revocation list the feed serves over plain HTTP, so Windows can check it

The previous release is downloaded from the real GitHub **before** the hosts file changes. The hosts file and the trust are put back at the end, also after a failure

### The journeys

| Id | What happens | Apps |
| --- | --- | --- |
| I01 | **Fresh install.** On a machine without gas, the installer finishes, the right version runs once, its icon is there and the popup opens. The Mac does this for the `.pkg` and for the app copied from the `.dmg` | Both |
| I02 | **Install over a running gas.** With the previous release running, the new installer replaces it: the old process is gone, one new one runs, and the settings are kept | Both |
| I03 | **Update from inside gas.** The previous release shows "gas X is available", a click on Update brings the new version, the settings are kept, and the new version offers no update | Both |
| I04 | **Bad download.** The feed's installer does not match its checksum: gas says the update failed, no installer starts, and the old version keeps running | Both |
| I05 | **Uninstall.** The app folder, the Start menu entry and the launch-at-login entry are gone, and the settings are still there | Windows only: the Mac has no uninstaller |

"The settings are kept" means: extended panel on, usage shown as used and a panel position, none of them the default, are set before the step and read after it. On Windows I02 and I03 also check that Explorer started the new gas (ADR 0029)

### The Mac step the test replaces

After Update, gas opens the `.pkg` in Apple's Installer, which wants clicks and an admin password. The test checks that Installer opened, that the downloaded file is the published one, closes Installer, and installs **that same downloaded file** with `sudo installer`. So the package and its scripts are tested, and Apple's own window is not

### Where it runs

`.github/workflows/installers.yml`, one job per app, on `macos-26` and `windows-2022`

- **In the release run,** also with `build_only`, on the exact files that will be published. The dry run stays as it is
- **On a pull request that changes an installer, the updater or these tests,** on files built for the run with a higher version number and a made-up analytics key
- **By hand,** with an older release to update from

### What a failure does to a release

At first the result is **reported, not blocking**: it runs next to the draft and adds no wait, and the release skill reads it before it asks the owner to approve. A red result is shown with its reason and the owner decides

After three releases in a row with a result that was right, publishing waits for it and a red result blocks. That is a separate, small pull request

## Phases

0. **Spike**, throwaway: the certificate, the hosts file and one click, on both runners
1. **Harness, I01 and I02**
2. **I03, I04 and I05**
3. **The release run**: the workflow is called from `release.yml`, the skill and an ADR
4. **Blocking**, after three good releases

Phases 1 to 3 are one pull request with both apps. The Windows side reuses the tray click of `Windows/Gas.E2E`, so it follows the pull request that brings it. The spike and the feed can start before that

## Risks

- **The Mac runner may refuse the certificate or the clicks.** The spike answers both before anything is built. Fallbacks: approach C for the feed, XCUITest for the clicks
- **Old releases have no control ids,** so these tests find Update by its visible text. Once a release with the ids is the previous one, they switch to ids
- **Runner time.** Estimate, not measured: 5 to 8 minutes per app, next to the release's own work

## Not needed

- A What's new entry, a README or a website change: nothing a user sees changes
- A provider review (ADR 0004): no provider is added

## Open question

Should a failed installer test block a release from the first day? This design reports first and blocks after three releases
