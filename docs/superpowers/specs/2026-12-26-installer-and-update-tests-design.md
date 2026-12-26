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
- A run directly on a developer's machine, outside a virtual machine: the installers replace the real gas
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
| GitHub's Mac machines are the slow part. Of the 26 `ci-mac` jobs since December 23 that were not stopped early, 13 never got a machine and gave up after 15 minutes, and 4 waited 5 to 10 minutes. Windows machines started within 3 seconds | `gh api …/actions/runs/<id>/jobs` |
| [Tart](https://github.com/openai/tart) runs macOS virtual machines on Apple silicon, without a window if asked. OpenAI has maintained it since June 2026, before that Cirrus Labs did. The license is source-available, FSL-1.1-ALv2: free for any use except offering a competing product. Its ready-made macOS images are a 25 to 35 GB download and sign in to a desktop by themselves | [license](https://github.com/openai/tart/blob/main/LICENSE), [Tart's own site](https://tart.run/blog/), [Tart overview](https://cirunners.org/runners/tart/), [guide](https://www.starryhope.com/mac/tart-macos-linux-vms/), [GUI tests in Tart](https://github.com/jonnyzzz/tart-skills) |
| Apple's own advice for permissions in tests is a virtual machine that is approved once and then cloned | [Apple forum](https://developer.apple.com/forums/thread/834560) |
| The owner's Mac has Apple silicon. It runs macOS 27.0.1 and had 266 GB free | device info |
| The public Mac build has a PostHog key and would send a check-in from a test machine. The Windows app has no analytics | `scripts/mac/build-release.sh`, `Mac/App/AnalyticsService.swift` |
| Apple tightened `security add-trusted-cert`: from a script it can fail without a person's approval | [Apple forum](https://developer.apple.com/forums/thread/671582) |
| Windows' own TLS checks whether a certificate was revoked, and can refuse one that gives no place to check | [curl manual](https://man.archlinux.org/man/CURLOPT_SSL_OPTIONS.3.en) |

### Trial on GitHub's Windows machine, 2026-12-26

[Run 51991731768](https://github.com/gilador/gas/actions/runs/51991731768), `windows-2022`, public gas 1.0.44, unchanged. The machine started in 2 seconds and the whole job took about 2 minutes

| Question | Result |
| --- | --- |
| Does gas accept the test certificate? | Yes, when the certificate names a revocation list that the feed serves. Without one gas never reached the feed |
| Does the old gas find the made-up release? | Yes: `GET /repos/gilador/gas/releases/latest` with the user agent `gas/1.0.44`, and both downloads through the redirect |
| Can a test click there? | Yes. The desktop is a real one. The tray icon was clicked in the taskbar in one job and in the overflow in the other, and Update was found by its text and clicked |
| Is a bad download refused? | Yes: "Update failed: the checksum does not match", the updates folder was empty and the old gas kept running |
| How long does the silent install take? | 12 to 16 seconds. A test must wait for the installer itself, not for its child processes: gas is one of them on this machine and never ends |

### Trial in a virtual Mac on the owner's Mac, 2026-12-26

Host macOS 27.0.1, Tart 2.43.0, image `macos-tahoe-base` (macOS 26.6.2), public gas 1.0.44, unchanged. No window opened on the Mac. From clone to result: 4 minutes 21 seconds

| Question | Result |
| --- | --- |
| What does the setup cost? | 27.1 GB to download, once, in 34 minutes. About 28.6 GB of disk |
| How fast is a clean machine? | Usable in 26 seconds, signed in to a desktop |
| Can it be reached? | With `tart exec`. SSH from the Mac to the machine failed with "No route to host", cause not confirmed |
| Does it trust the test certificate? | Yes, `security add-trusted-cert` worked at once, without a click |
| Does the old gas find the made-up release? | Yes, 62 seconds after the install, with the user agent `gas/1.0.44` |
| Can a test click there? | Yes, when the script runs through SSH from the machine to itself, which the image already allows. Through `tart exec` directly it hangs on a permission prompt. The popup's buttons have no accessible names in 1.0.44, so Update was clicked by position |
| Is a bad download refused? | Yes: "Update failed: the checksum does not match", nothing was saved and 1.0.44 kept running |

The image has System Integrity Protection off, unlike a user's Mac. A fault that only shows with it on would be missed

## Approaches for the test feed

| | How | For | Against |
| --- | --- | --- | --- |
| **A. The test machine stands in for GitHub (picked)** | On the clean machine, the hosts file sends `api.github.com` and `github.com` to a small local HTTPS server, and the machine trusts a certificate made for that run | gas is not changed at all. The real previous release is tested, byte for byte. Works for every release from the first day | Needs admin rights and a trusted test certificate, so clean machines only. The Mac part must be proven |
| B. A test address inside gas | A Debug or hidden setting changes the feed | Simple to run | Weakens the fixed address, or tests a Debug build that no user has. Releases already out do not have it |
| C. Real GitHub only | Install an older public release and let it update to the newest public one | No certificate, no server | Tests only what is already published, so it finds a broken update too late |

A is the plan. If the spike shows that the virtual Mac refuses the certificate, the Mac uses C for the click-through, and the new `.pkg` is still tested by installing it over the running previous release. Windows is not affected by that

## Design

### The feed

`scripts/e2e/update-feed.py` serves the answers gas asks for: the latest-release JSON, the installer and its `.sha256`. Downloads go through one redirect, as on GitHub. It writes every request to a log. `eu.i.posthog.com` also points at it: a request for that host fails the run

On Windows a certificate authority is made for each run, valid for 7 days, and its key is deleted once the server certificate is signed. On the Mac the authority is made once inside the prepared virtual machine and never leaves it, because trusting it may need a person's click. Nothing outside that machine trusts it. The server certificate names a revocation list the feed serves over plain HTTP, so Windows can check it

The previous release is downloaded from the real GitHub **before** the hosts file changes. On Windows the hosts file and the trust are put back at the end, also after a failure. On the Mac the whole virtual machine is deleted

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

The owner chose this on 2026-12-26: the Mac on their own Mac, Windows on GitHub

**Mac: a virtual machine on the owner's Mac.** `scripts/mac/install-tests-vm.sh` clones a prepared machine for each journey, runs the journey inside it without a window, and deletes the clone. So every journey starts from a truly clean Mac, the owner's gas and settings are not touched, and the mouse and keyboard stay free. The prepared machine is made once, from a ready-made macOS 26 image

- **In a release:** the release skill runs it on the Mac files the release run built, before it asks for approval
- **Before a pull request that changes the Mac installer or the updater:** by hand, on files built from the branch

**Windows: `windows-2022` on GitHub,** through `.github/workflows/installers.yml`

- **In the release run,** also with `build_only`, on the exact files that will be published. The dry run stays as it is
- **On a pull request that changes the Windows installer, the updater or these tests,** on files built for the run with a higher version number
- **By hand,** with an older release to update from

### What a failure does to a release

At first the result is **reported, not blocking**: Windows runs next to the draft, the Mac starts as soon as its files are built, and the release skill reads both results before it asks the owner to approve. A red result, or a Mac test that could not run, is shown with its reason and the owner decides

After three releases in a row with a result that was right, a red result blocks: the workflow stops publishing on a red Windows result, and the skill does not ask for approval on a red Mac result. That is a separate, small pull request

## Phases

0. **Spike**, throwaway: the certificate, the hosts file and one click, in a virtual Mac and on a GitHub Windows machine
1. **Harness, I01 and I02**
2. **I03, I04 and I05**
3. **The release run**: the workflow is called from `release.yml`, the skill and an ADR
4. **Blocking**, after three good releases

Phases 1 to 3 are one pull request with both apps. The Windows side reuses the tray click of `Windows/Gas.E2E`, so it follows the pull request that brings it. The spike and the feed can start before that

## Risks

- **Clicks by position on the Mac** break when the popup's layout changes. They are needed only while the previous release has no control ids
- **The Mac half needs the owner's Mac to be on,** with room for the images. It breaks the rule of ADR 0021 that a release needs no Mac, but only for this test: a release can still go out without it if the owner says so
- **Old releases have no control ids,** so these tests find Update by its visible text on Windows and by its position on the Mac. Once a release with the ids is the previous one, they switch to ids
- **Time.** Estimate, not measured: 5 to 8 minutes per app. In the trial, one update test took 2 minutes on Windows and 4 on the Mac

## Not needed

- A What's new entry, a README or a website change: nothing a user sees changes
- A provider review (ADR 0004): no provider is added

## Open question

Should a failed installer test block a release from the first day? This design reports first and blocks after three releases
