# Installer and update tests Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Before a release is approved, the exact files to be published are installed, updated to and removed on clean machines, for both apps

**Architecture:** On a clean machine the previous public release is installed unchanged. The hosts file sends GitHub's names to a local HTTPS feed with a certificate made for the run, so the old gas finds the new build through its own fixed address. The Mac journeys run in throwaway virtual machines on the owner's Mac, driven by bash. The Windows journeys run on a GitHub runner, driven by an xUnit project with FlaUI

**Tech Stack:** Python 3 standard library (the feed), openssl, bash, osascript, Tart, PowerShell, C# with xUnit and FlaUI, GitHub Actions

**Spec:** `docs/superpowers/specs/2026-12-26-installer-and-update-tests-design.md`

**Status:** draft, 2026-12-26. Task 1 is done: both trials worked, results in the spec. Phases 1 to 3 wait for the owner's go

## Global Constraints

- **No product code changes.** Nothing under `Sources/`, `Mac/App/`, `Windows/Gas/` or `Windows/Installer/` changes. If a test cannot pass without one, stop and ask the owner
- The journeys replace the installed gas, so they refuse to run without `GAS_INSTALL_TESTS=1` and a machine that is known to be disposable: on the Mac `sysctl -n kern.hv_vmm_present` must be 1, on Windows `GITHUB_ACTIONS` must be `true`
- On the owner's Mac nothing outside `build/install-tests/` and Tart's own folder is written, and no window opens during a run
- The previous release is downloaded with `gh release download` before the hosts file changes
- Hosts entries, both IPv4 and IPv6 loopback: `api.github.com`, `github.com`, `release-assets.githubusercontent.com`, `eu.i.posthog.com`
- A request for `eu.i.posthog.com` fails the run
- Test builds use `GAS_POSTHOG_KEY=e2e-not-a-key`. The real key is never given to these jobs
- No fixed sleeps. Wait for a condition: 10 s for the UI, 90 s for the first update check (gas checks 60 s after start), 120 s for an install
- Actions are pinned to the commit hashes `ci.yml` uses. `permissions: contents: read`
- Runner: `windows-2022`. No Mac job is added on GitHub
- No comments in code except one short line for a non-obvious why

## Review Focus

- The hosts file or the certificate stays changed after a failure, and later steps talk to the feed instead of GitHub. Task 4. On the Mac the clone is deleted
- A test passes because the previous release and the new build have the same version. Task 2, `test_refuses_a_version_that_is_not_newer`
- Two copies of gas run after an update. Task 3 and 4 count processes, not only look for one
- The update "works" because the test installed the file it built instead of the one gas downloaded. Task 5, by path and by the feed's log
- A release with `only: mac` or `only: windows` waits for the other app's test. Task 6
- A clone is left behind after a failure and fills the owner's disk. Task 3, `test_the_clone_is_deleted_after_a_failure`

---

## Phase 0: spike

### Task 1: Can these machines do this at all?

**Files:** for the Mac, scratch files outside the repo. For Windows, a throwaway branch `spike/installers` with `.github/workflows/spike-installers.yml`; a new workflow can't be started by hand until it is on `main`, so its trigger is `push` on that branch. Nothing merges

**On the owner's Mac.** Needs their yes first: it installs Tart with Homebrew and downloads a 25 to 35 GB image

- [x] **Step 1: Room.** Check macOS 13 or later and at least 100 GB free. With less, stop and say so
- [x] **Step 2: The machine.** `brew install openai/tools/tart` (the publisher's own tap, not the old `cirruslabs/cli` one; `brew info` must name `github.com/openai/tart`), `tart clone ghcr.io/cirruslabs/macos-tahoe-base:latest gas-install-base`, start it with `--no-graphics`, and reach it over SSH. Record the download size, the disk it takes and the time from clone to SSH. Check that `sysctl -n kern.hv_vmm_present` prints 1 inside and 0 on the Mac
- [x] **Step 3: Certificate.** Inside: make an authority and a server certificate for `api.github.com`, add it with `sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain ca.pem`, with a 60 s limit. If it is refused, open the machine's window once, approve it there and check that a clone keeps it
- [x] **Step 4: Does gas accept it.** Install public 1.0.44 with `sudo installer`, change the hosts file, serve a release JSON for 9.9.9, start gas. Pass: the feed's log has `GET /repos/gilador/gas/releases/latest` with the user agent `gas/1.0.44`
- [x] **Step 5: Clicks.** Over SSH, with `osascript` and System Events: click the menu bar item of the process `AgentUsageApp`, list the popup's buttons, click Update. If a permission is missing, approve it once in the window and check that a clone keeps it. If that fails, try a small XCUITest bundle that opens the app by bundle id

**On GitHub's Windows machine**

- [x] **Step 6: Certificate and gas.** `Import-Certificate` into `Cert:\LocalMachine\Root`, check that port 443 is free, then the same as Step 4 with the public 1.0.44 installer run with `/VERYSILENT`. Try with and without the revocation list in the certificate, and record which one works
- [x] **Step 7: Tray click.** Click the tray icon with FlaUI and read the popup's Update button
- [x] **Step 8:** Write the results into the spec's "What was checked" table and delete the branch. Keep `gas-install-base` only if the owner goes on with phase 1

**Gate:** the owner sees the results. If Step 3 or 4 fails, the Mac half of Task 5 uses approach C of the spec. If Step 5 fails every way, stop: I03 and I04 need another design on the Mac

---

## Phase 1: harness, I01 and I02

### Task 2: The feed and its certificate

**Files:**
- Create: `scripts/e2e/update-feed.py`, `scripts/e2e/make-feed-cert.sh`
- Test: `scripts/tests/test-update-feed.sh` (runs in `ci-scripts`)

**Interfaces:**
- `scripts/e2e/make-feed-cert.sh [--ca DIR] <out dir>` writes `ca.pem`, `ca.crl`, `server.pem`, `server.key`. Valid 7 days, server names are the four hosts above, extended key usage `serverAuth`, revocation list at `http://127.0.0.1:8080/ca.crl`. It deletes the authority's key before it exits, unless `--ca` names an existing authority to sign with (the one inside the Mac machine). Runs in Git Bash on Windows too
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
- Create: `scripts/mac/install-tests-vm.sh` (on the owner's Mac), `scripts/mac/install-tests-guest.sh` and `scripts/mac/gas-ui.sh` (inside the machine)
- Test: `scripts/tests/test-install-tests-vm.sh`, `scripts/tests/test-install-tests-guest.sh`, with a stub `scripts/tests/stubs/tart`

**Interfaces:**
- `scripts/mac/install-tests-vm.sh prepare`: makes `gas-install-base` from the image pinned by digest, creates the authority inside it and trusts it, and grants what Task 1 found is needed. When a person must approve something it opens the window and says what to click
- `scripts/mac/install-tests-vm.sh run (--files DIR | --run ID | --build) --version V [--from TAG] [--only I01]`
  - `--files` uses built files, `--run` downloads the artifact `mac-files` of a release run, `--build` builds the branch in a temporary git worktree with `GAS_POSTHOG_KEY=e2e-not-a-key`
  - Downloads the previous release (`--from`, or the latest) on the Mac, before any machine starts
  - For each journey: clone `gas-install-base` to `gas-install-<journey>-<pid>`, start it with `--no-graphics` and the files shared read-only, run the guest script with `tart exec` (not SSH from the Mac, which failed in the trial), copy its results to `build/install-tests/`, stop and delete the clone in a `trap … EXIT`
  - Prints `ok I01` or `FAIL I01: <reason>` per journey. Exit 0 when all pass, 1 on a failed journey, 3 when it could not run (no Tart, no prepared machine, no room), so the release skill can tell the two apart
- `scripts/mac/install-tests-guest.sh <journey> --new DIR --new-version V --old DIR --old-version V`: one journey. On a failure it saves a screenshot, the feed's log and `/var/log/install.log`
- The guest script calls `gas-ui.sh` through `ssh admin@localhost`: that session may control System Events in this image, `tart exec` may not and hangs on a prompt
- `scripts/mac/gas-ui.sh open-popup | wait-text <text> | click <button>`: exit 0 when done, 1 after 10 s (`--timeout <s>` changes it). A button without a name, as in releases up to 1.0.45, is clicked by its place in the popup
- Helpers in the guest script: `feed_start [--corrupt]`, `feed_stop`, `hosts_add`, `seed_settings`, `check_settings`. Nothing is put back: the clone is deleted
- `seed_settings` writes to `com.gilad.agentusage` while gas is not running: `panelExtended` true, `usageDisplay` `used` (not the default), `desktopPanelOriginX` 120, `desktopPanelOriginY` 240, `setupShown` true, `analyticsDisabled` true, `privacyNoticeSeenRevision` 1000 (without it the privacy window opens)

**Journeys:**
- **I01.** `sudo installer -pkg gas-V.pkg -target /`. `/Applications/gas.app` has version V, exactly one `AgentUsageApp` process runs and belongs to the logged-in user, the menu bar item opens the popup. Again in a second clone, with `gas.app` copied from the `.dmg` with `ditto` and opened
- **I02.** Install the old `.pkg`, stop gas, `seed_settings`, start gas, note its process id. Install the new `.pkg`. The old id is gone, exactly one process runs, the version is V, `check_settings` passes

- [ ] **Step 1: Failing tests** for what needs no Mac: `test_the_guest_refuses_outside_a_virtual_machine`, `test_the_guest_refuses_without_the_switch`, `test_refuses_the_same_version_twice`, `test_the_clone_is_deleted_after_a_failure`, `test_the_base_machine_is_never_run_or_deleted`, `test_exits_3_when_tart_is_missing`, `test_exits_1_when_a_journey_fails`
- [ ] **Step 2: Run, expect failures.** `scripts/tests/run.sh install-tests`
- [ ] **Step 3: Implement**, `prepare`, then `run --build` on the owner's Mac with their OK
- [ ] **Step 4: See each journey fail once:** I01 with the old `.pkg` given as the new one, I02 with `check_settings` expecting another panel position
- [ ] **Step 5: Commit** `test(e2e): the Mac installer is tested on a clean machine`

### Task 4: The Windows harness, I01 and I02

**Files:**
- Create: `Windows/Gas.InstallTests/Gas.InstallTests.csproj`, `InstalledGas.cs`, `Feed.cs`, `I01_FreshInstall.cs`, `I02_InstallOver.cs`
- Create: `scripts/windows/install-tests.ps1`

**Interfaces:**
- Not in `Gas.sln`. It links `Windows/Gas.E2E/Desktop.cs` (`TrayIcon`, the icon's position; on `claude/project-thread-6818k0` until it is merged) instead of copying it, with its own short click loop: `Shell_NotifyIconGetRect` returns 1 with the arrow's position for a hidden icon, so only a negative result is a failure and a second click follows, and uses the same FlaUI version. No parallel tests
- `scripts/windows/install-tests.ps1 -New DIR -NewVersion V -Old DIR -OldVersion V [-Filter I01]`: the same two checks before it starts, sets up the certificate and the hosts file, runs `dotnet test`, and puts both back in a `finally`. Screenshots, the feed's log and the installers' `/LOG` files go to `<BuildRoot>\install-tests`
- `InstalledGas`: `Install(string setupExe)` (runs with `/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG=<file>`, the arguments gas itself uses plus the log; waits for the installer process only, 120 s, never for its children), `Uninstall()`, `Processes()`, `Version()` from `Gas.exe`, `SeedSettings()`, `CheckSettings()`, `OpenPopup()` (the icon can be in the taskbar or in the overflow), `ParentOf(Process)`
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
- Modify: `scripts/mac/install-tests-guest.sh`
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
- [ ] **Step 4.** Five runs in a row of the whole suite for both apps: five passes. Note the time in the spec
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
  - `workflow_call`: `version`. Uses the artifact `windows-files` of the calling run
  - `workflow_dispatch`: `from` (a release tag, empty for the latest)
  - `pull_request` with paths: `scripts/windows/make-installer.ps1`, `scripts/windows/install-tests.ps1`, `scripts/e2e/**`, `Windows/Installer/**`, `Windows/Gas.InstallTests/**`, `Sources/UsageCore/Update/**`, `Sources/UsageEngine/Updates.swift`, `.github/workflows/installers.yml`
- It has one job, on `windows-2022`. Without a calling run it builds the Windows app first: the version is the latest release's with the last number plus one, set with `scripts/set-version.sh` in the runner only
- `release.yml`: a job `installers` with `needs: [plan, windows]`, `uses: ./.github/workflows/installers.yml`, on `release` mode, also with `build_only`. It is skipped with `only: mac`. `draft` and `publish` do **not** need it yet
- `SKILL.md`, between steps 3 and 4: when the `mac` job is done, run `scripts/mac/install-tests-vm.sh run --run <id> --version <version>` on the Mac (not with `only: windows`). Then wait for it and for the `installers` job, and put both results in the message that asks for approval. Exit 3 is reported as "the Mac installer was not tested" with the reason
- `AGENTS.md`, under "Releases": one line, the installer tests report before each approval, and the owner decides on a red one. Under "Build and test": a change to `scripts/mac/pkg/`, `make-*.sh`, `Mac/App/UpdateModel.swift` or `Sources/UsageCore/Update/` runs `install-tests-vm.sh run --build` before its pull request opens
- `docs/e2e-journeys.md`: a second table with I01 to I05. The parity script reads only `J` rows, so it does not change
- ADR: the update address stays fixed in every build; the test machine stands in for GitHub; the tests run on disposable machines only, the Mac's on the owner's Mac because GitHub's Mac machines are slow to arrive

- [ ] **Step 1.** The workflow. Its own pull request triggers it: the job passes
- [ ] **Step 2.** `release.yml` and `scripts/tests/run.sh`
- [ ] **Step 3.** `SKILL.md`, `AGENTS.md`, the journey list, the ADR and its index
- [ ] **Step 4: Commit** `build(release): the installers are tested before a release is approved`
- [ ] **Step 5: After the merge, with the owner's OK:** a release run with `build_only`. It publishes nothing. The Windows job and the Mac run pass on the real files

**Pull request:** `test(e2e): installers and a real update, tested on clean machines`. It says that no What's new entry is needed

---

## Phase 4: blocking

### Task 7: A red result blocks

After three releases in a row whose installer result was right, and with the owner's yes

- [ ] `publish` gets `installers` in its `needs` and requires its success, or a skip with `only: mac`. `SKILL.md` no longer asks for approval after a red Mac result; exit 3 still goes to the owner. Then the row "The installer test fails" goes into the failure table of `SKILL.md`: a runner fault is re-run, a real failure is fixed in a pull request and released again
- [ ] Commit `build(release): a failed installer test stops a release`
