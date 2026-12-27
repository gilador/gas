# 0031. The update test stands in for GitHub

- **Status:** Proposed
- **Date:** 2026-12-27

## Context

gas takes updates from one fixed address on GitHub, and a published release cannot be changed (ADR 0020). If an installer or the updater breaks, users stay on a version that cannot fix itself. Nothing installed the built files or updated to them before they were published. A test needs an old gas to find a build that is not public yet, and a test address inside gas would be a way to give users a false update.

## Decision

- The update address stays fixed in every build, Debug included. No setting, environment variable or extra key changes it.
- The test machine stands in for GitHub instead. Its hosts file sends GitHub's names to `scripts/e2e/update-feed.py`, and it trusts a certificate made for that run. The previous public release is installed unchanged and updates itself to the new build.
- The tests replace the installed gas, so they run only on throwaway machines and refuse to start anywhere else: a virtual Mac on the owner's Mac (`scripts/mac/install-tests-vm.sh`) and a GitHub Windows runner (`installers.yml`). GitHub's Mac runners often do not arrive for 15 minutes, so the Mac half does not use them.
- In a release the results are shown to the owner before they approve. They do not block yet.

## Consequences

- What is tested is what users have: the old release byte for byte, and the exact files about to be published.
- The Mac half needs the owner's Mac to be on and about 30 GB of its disk. A release can go out without it if the owner says so (ADR 0021 stays: the release itself needs no Mac).
- Apple's Installer window is not clicked. The test checks that it opens with the right file and then installs that file from the command line. Gatekeeper and SmartScreen stay hand checks.
- The virtual Mac has System Integrity Protection off, unlike a user's Mac.
- A change to the update addresses in gas also changes the feed and the hosts list.
