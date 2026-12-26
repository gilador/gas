# Installer and update tests Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Before a release is approved, the exact files to be published are installed, updated to and removed on clean machines, for both apps

**Architecture:** On a clean GitHub runner the previous public release is installed unchanged. The hosts file sends GitHub's names to a local HTTPS feed with a certificate made for the run, so the old gas finds the new build through its own fixed address. Bash drives the Mac, an xUnit project with FlaUI drives Windows, and one reusable workflow runs both

**Tech Stack:** Python 3 standard library (the feed), openssl, bash, osascript, PowerShell, C# with xUnit and FlaUI, GitHub Actions

**Spec:** `docs/superpowers/specs/2026-12-26-installer-and-update-tests-design.md`

**Status:** draft, 2026-12-26. Nothing is built. Waits for the owner's go for Task 1

## Global Constraints

- **No product code changes.** Nothing under `Sources/`, `Mac/App/`, `Windows/Gas/` or `Windows/Installer/` changes. If a test cannot pass without one, stop and ask the owner
- The tests refuse to run unless both `GITHUB_ACTIONS=true` and `GAS_INSTALL_TESTS=1` are set. They replace the installed gas
- The previous release is downloaded with `gh release download` before the hosts file changes
- Hosts entries, both IPv4 and IPv6 loopback: `api.github.com`, `github.com`, `release-assets.githubusercontent.com`, `eu.i.posthog.com`
- A request for `eu.i.posthog.com` fails the run
- Test builds use `GAS_POSTHOG_KEY=e2e-not-a-key`. The real key is never given to these jobs
- No fixed sleeps. Wait for a condition: 10 s for the UI, 90 s for the first update check (gas checks 60 s after start), 120 s for an install
- Actions are pinned to the commit hashes `ci.yml` uses. `permissions: contents: read`
- Runners: `macos-26` for the Mac tests, never `xcode-27`; `windows-2022` for Windows. Only building the Mac app needs `xcode-27`
- No comments in code except one short line for a non-obvious why

## Review Focus

- The hosts file or the certificate stays changed after a failure, and later steps talk to the feed instead of GitHub. Task 3 and 4
- A test passes because the previous release and the new build have the same version. Task 2, `test_refuses_a_version_that_is_not_newer`
- Two copies of gas run after an update. Task 3 and 4 count processes, not only look for one
- The update "works" because the test installed the file it built instead of the one gas downloaded. Task 5, by path and by the feed's log
- A release with `only: mac` or `only: windows` waits for the other app's test. Task 6

---

## Phase 0: spike

### Task 1: Can a runner do this at all?

**Files:** a throwaway branch `spike/installers` with `.github/workflows/spike-installers.yml`. A new workflow can't be started by hand until it is on `main`, so its trigger is `push` on that branch. Nothing merges

- [ ] **Step 1: Certificate, Mac.** On `macos-26`: make a certificate authority and a server certificate for `api.github.com`, add it with `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain ca.pem`, with a 60 s limit. If that is refused, try once with `sudo security authorizationdb write com.apple.trust-settings.admin allow` before it and `remove` after it
- [ ] **Step 2: Does gas accept it, Mac.** Install public 1.0.44 with `sudo installer`, change the hosts file, serve a release JSON for 9.9.9, start gas. Pass: the feed's log has `GET /repos/gilador/gas/releases/latest` with the user agent `gas/1.0.44`
- [ ] **Step 3: Clicks, Mac.** With `osascript` and System Events: click the menu bar item of the process `AgentUsageApp`, list the popup's buttons, click Update. If it is not allowed, try a small XCUITest bundle that opens the app by bundle id, with the Xcode that is on the image
- [ ] **Step 4: Certificate and gas, Windows.** On `windows-2022`: `Import-Certificate` into `Cert:\LocalMachine\Root`, check that port 443 is free, then the same as Step 2 with the public 1.0.44 installer run with `/VERYSILENT`. Try with and without the revocation list in the certificate, and record which one works
- [ ] **Step 5: Tray click, Windows.** Click the tray icon with FlaUI and read the popup's Update button
- [ ] **Step 6:** Write the five results into the spec's "What was checked" table, with the run's link, and delete the branch

**Gate:** the owner sees the results. If Step 1 or 2 fails on the Mac, the Mac half of Task 5 uses approach C of the spec. If Step 3 fails both ways, stop: I03 and I04 need another design on the Mac

---

## Phase 1: harness, I01 and I02

### Task 2: The feed and its certificate

**Files:**
- Create: `scripts/e2e/update-feed.py`, `scripts/e2e/make-feed-cert.sh`
- Test: `scripts/tests/test-update-feed.sh` (runs in `ci-scripts`)

**Interfaces:**
- `scripts/e2e/make-feed-cert.sh <out dir>` writes `ca.pem`, `ca.crl`, `server.pem`, `server.key`. Valid 7 days, server names are the four hosts above, extended key usage `serverAuth`, revocation list at `http://127.0.0.1:8080/ca.crl`. It deletes the authority's key before it exits. Runs in Git Bash on Windows too
- `scripts/e2e/update-feed.py --version V --installed OLD --files DIR --cert DIR --log FILE [--port 443] [--crl-port 8080] [--corrupt]`
  - `GET /repos/gilador/gas/releases/latest` on `api.github.com`: JSON with `tag_name: v<V>`, `html_url`, `draft: false`, `prerelease: false`, and one asset per file in `DIR`
  - `GET /gilador/gas/releases/download/v<V>/<name>` on `github.com`: 302 to `https://release-assets.githubusercontent.com/<name>`, which serves the file
  - `--corrupt` changes the last byte of the `.pkg` or `.exe` it serves, never the `.sha256`
  - Every other path is 404. The log has one line per request: `<host> <method> <path> <user agent>`
  - Exits 2 when `V` is not newer than `OLD`, or when a file for `V` or its `.sha256` is missing

- [ ] **Step 1: Failing tests**, on a free port with `curl --cacert ca.pem --resolve`: `test_latest_names_every_file`, `test_a_download_goes_through_one_https_redirect`, `test_corrupt_changes_the_installer_and_not_its_checksum`, `test_other_paths_are_not_found`, `test_every_request_is_logged_with_its_host`, `test_refuses_a_version_that_is_not_newer`, `test_refuses_a_folder_without_the_checksum`, `test_the_authority_key_is_gone`
- [ ] **Step 2: Run, expect failures.** `scripts/tests/run.sh update-feed`
- [ ] **Step 3: Implement** with `http.server` and `ssl` only
- [ ] **Step 4: Run** `scripts/tests/run.sh`; all pass
- [ ] **Step 5: Commit** `test(e2e): a local release feed for the update tests`

### Task 3: The Mac harness, I01 and I02

**Files:**
- Create: `scripts/mac/install-tests.sh`, `scripts/mac/gas-ui.sh`
- Test: `scripts/tests/test-install-tests.sh`

**Interfaces:**
- `scripts/mac/gas-ui.sh open-popup | wait-text <text> | click <button>`: exit 0 when done, 1 after 10 s (`--timeout <s>` changes it)
- `scripts/mac/install-tests.sh --new DIR --new-version V --old DIR --old-version V [--only I01]`: prints `ok I01` or `FAIL I01: <reason>` per journey, exit 1 on any failure. On a failure it saves a screenshot, the feed's log and `/var/log/install.log` in `build/install-tests/`
- Helpers inside it: `feed_start [--corrupt]`, `feed_stop`, `trust_add`, `trust_remove`, `hosts_add`, `hosts_restore`, `seed_settings`, `check_settings`, `remove_gas`. A `trap … EXIT` calls `feed_stop`, `hosts_restore` and `trust_remove`
- `seed_settings` writes to `com.gilad.agentusage` while gas is not running: `panelExtended` true, `usageDisplay` `used` (not the default), `desktopPanelOriginX` 120, `desktopPanelOriginY` 240, `setupShown` true, `analyticsDisabled` true

**Journeys:**
- **I01.** `remove_gas`, then `sudo installer -pkg gas-V.pkg -target /`. `/Applications/gas.app` has version V, exactly one `AgentUsageApp` process runs and belongs to the logged-in user, the menu bar item opens the popup. Again with `gas.app` copied from the `.dmg` with `ditto` and opened
- **I02.** Install the old `.pkg`, stop gas, `seed_settings`, start gas, note its process id. Install the new `.pkg`. The old id is gone, exactly one process runs, the version is V, `check_settings` passes

- [ ] **Step 1: Failing tests** for what needs no Mac: `test_refuses_outside_github_actions`, `test_refuses_without_the_switch`, `test_refuses_the_same_version_twice`, `test_the_hosts_file_is_restored_after_a_failure` (the path comes from `GAS_HOSTS_FILE` in the test)
- [ ] **Step 2: Run, expect failures.** `scripts/tests/run.sh install-tests`
- [ ] **Step 3: Implement**, then run on the runner through a `push` trigger on the work branch, removed before the pull request opens
- [ ] **Step 4: See each journey fail once:** I01 with the old `.pkg` given as the new one, I02 with `check_settings` expecting another panel position
- [ ] **Step 5: Commit** `test(e2e): the Mac installer is tested on a clean machine`

### Task 4: The Windows harness, I01 and I02

**Files:**
- Create: `Windows/Gas.InstallTests/Gas.InstallTests.csproj`, `InstalledGas.cs`, `Feed.cs`, `I01_FreshInstall.cs`, `I02_InstallOver.cs`
- Create: `scripts/windows/install-tests.ps1`

**Interfaces:**
- Not in `Gas.sln`. It links the tray-click file of `Windows/Gas.E2E` instead of copying it, and uses the same FlaUI version. No parallel tests
- `scripts/windows/install-tests.ps1 -New DIR -NewVersion V -Old DIR -OldVersion V [-Filter I01]`: the same two checks before it starts, sets up the certificate and the hosts file, runs `dotnet test`, and puts both back in a `finally`. Screenshots, the feed's log and the installers' `/LOG` files go to `<BuildRoot>\install-tests`
- `InstalledGas`: `Install(string setupExe)` (runs with `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG=<file>`, the arguments gas itself uses plus the log), `Uninstall()`, `Processes()`, `Version()` from `Gas.exe`, `SeedSettings()`, `CheckSettings()`, `OpenPopup()`, `ParentOf(Process)`
- `Feed`: `Start(bool corrupt = false)`, `Requests()`, `Dispose()`
- The real installer is used, not `-TestBuild`
- `SeedSettings` writes the same keys and values as on the Mac, except the analytics one, to `%LOCALAPPDATA%\gas\settings.json` while gas is not running

**Journeys:** I01 and I02 as on the Mac, for the one `.exe`. I01 also checks the Start menu entry and that `HKCU\…\Run\gas` points at the installed `Gas.exe`. I02 also checks that one `gas-engine.exe` runs and that the parent of the new `Gas.exe` is `explorer.exe` (ADR 0029)

- [ ] **Step 1.** The project and the script
- [ ] **Step 2.** I01 and I02, each seen failing once as in Task 3, Step 4
- [ ] **Step 3.** `build.ps1` still passes and does not run the new project
- [ ] **Step 4: Commit** `test(e2e): the Windows installer is tested on a clean machine`

---

## Phase 2: the update and the uninstall

### Task 5: I03, I04 and I05

**Files:**
- Modify: `scripts/mac/install-tests.sh`
- Create: `Windows/Gas.InstallTests/I03_Update.cs`, `I04_BadDownload.cs`, `I05_Uninstall.cs`

**I03, both apps.** Old version installed, settings seeded, feed started, gas started
- Within 90 s the popup shows `gas V is available`. Click Update
- Mac: the process `Installer` runs. `~/Library/Caches/com.gilad.agentusage/updates/gas-V.pkg` has the checksum of the published file. Quit Installer, then `sudo installer -pkg` on that same path
- Windows: nothing more is clicked. Within 120 s `Gas.exe` has version V
- Then: one process, version V, settings kept, the feed's log shows both downloads with the user agent of the **old** version for the check, and after the new version's own first check the popup offers no update

**I04, both apps.** The same start with `--corrupt`. After Update the popup shows `Update failed: the checksum does not match`. No `Installer` process on the Mac and no `gas-V-windows-x64.exe` process on Windows, the updates folder has no installer, and the old process still runs with the same id

**I05, Windows.** Uninstall silently with the command in gas's uninstall registry entry. The app folder, `gas.lnk`, the `Run` value and both processes are gone. `%LOCALAPPDATA%\gas\settings.json` is still there with the seeded values

- [ ] **Step 1.** I03 on Windows, then on the Mac. See it fail once with the feed stopped
- [ ] **Step 2.** I04 on both. See it fail once without `--corrupt`
- [ ] **Step 3.** I05. See it fail once with the uninstall left out
- [ ] **Step 4.** Five runs in a row of the whole suite on both runners: five passes. Note the time in the spec
- [ ] **Step 5: Commit** `test(e2e): the previous release updates itself to the new build`

---

## Phase 3: the release run

### Task 6: The workflow, the release and the decision record

**Files:**
- Create: `.github/workflows/installers.yml`
- Modify: `.github/workflows/release.yml`, `.claude/skills/release/SKILL.md`, `AGENTS.md`, `docs/e2e-journeys.md`
- Create: `docs/adr/<next free number>-the-update-test-stands-in-for-github.md`; modify `docs/adr/index.md`

**Interfaces:**
- `installers.yml` triggers:
  - `workflow_call`: `version`, `only`. Uses the artifacts `mac-files` and `windows-files` of the calling run
  - `workflow_dispatch`: `from` (a release tag, empty for the latest)
  - `pull_request` with paths: `scripts/mac/pkg/**`, `scripts/mac/make-*.sh`, `scripts/mac/build-release.sh`, `scripts/mac/*install-tests.sh`, `scripts/mac/gas-ui.sh`, `scripts/windows/make-installer.ps1`, `scripts/windows/install-tests.ps1`, `scripts/e2e/**`, `Windows/Installer/**`, `Windows/Gas.InstallTests/**`, `Sources/UsageCore/Update/**`, `Sources/UsageEngine/Updates.swift`, `Mac/App/UpdateModel.swift`, `.github/workflows/installers.yml`
- Without a calling run it builds both apps first: the version is the latest release's with the last number plus one, set with `scripts/set-version.sh` in the runner only
- `release.yml`: a job `installers` with `needs: [plan, mac, windows]`, `uses: ./.github/workflows/installers.yml`, on `release` mode, also with `build_only`. With `only` it runs that app's half. `draft` and `publish` do **not** need it yet
- `SKILL.md`, step 4: read the result of both installer jobs before asking for approval, wait for them when they still run, show a red one with its reason, and ask for approval only with that result in the message
- `AGENTS.md`, under "Releases": one line, the installer tests report before each approval, and the owner decides on a red one
- `docs/e2e-journeys.md`: a second table with I01 to I05. The parity script reads only `J` rows, so it does not change
- ADR: the update address stays fixed in every build; the test machine stands in for GitHub; the tests run on clean runners only

- [ ] **Step 1.** The workflow. Its own pull request triggers it: both jobs pass
- [ ] **Step 2.** `release.yml` and `scripts/tests/run.sh`
- [ ] **Step 3.** `SKILL.md`, `AGENTS.md`, the journey list, the ADR and its index
- [ ] **Step 4: Commit** `build(release): the installers are tested before a release is approved`
- [ ] **Step 5: After the merge, with the owner's OK:** a release run with `build_only`. It publishes nothing. Both installer jobs pass on the real files

**Pull request:** `test(e2e): installers and a real update, tested on clean machines`. It says that no What's new entry is needed

---

## Phase 4: blocking

### Task 7: A red result blocks

After three releases in a row whose installer result was right, and with the owner's yes

- [ ] `publish` gets `installers` in its `needs` and requires its success; the row "The installer test fails" goes into the failure table of `SKILL.md`: a runner fault is re-run, a real failure is fixed in a pull request and released again
- [ ] Commit `build(release): a failed installer test stops a release`
