---
name: release
description: Use when the user asks to release, publish or ship a new version of gas. For repo admins only. Takes the latest main from GitHub, bumps the version, runs the tests, builds and signs ad-hoc, makes a draft GitHub release, and after the Windows PC has added its files publishes it as the release the in-app updater installs. Do it the same way every time.
---

# Release gas

A release is public: once published, every installed gas offers it as an update. Only repo admins release. Follow these steps the same way every time, and confirm the version with the user before step 4. The project rules are in `AGENTS.md`; why a release starts as a draft is in `docs/adr/0020-a-release-is-a-draft-until-it-has-both-apps.md`.

Published releases are immutable on GitHub: no file can be added afterwards. So the Mac makes a draft, the Windows PC adds its files to it, and the Mac publishes it when all 5 files are there.

1. **Changes are on GitHub.** The script releases `origin/main` only, from a clean working tree. If the user has local commits, push them first, after the user agrees.

2. **Dry run.** The `gh` account must have **admin** rights on the repo. If the active `gh` account does not, pass the token of one that does:

   ```bash
   GH_TOKEN="$(gh auth token --user <admin-account>)" scripts/mac/release.sh --dry-run
   ```

   With an admin account active, `scripts/mac/release.sh --dry-run` is enough. It prints `main <sha> (<n> commit(s) after <latest release>): <old> (<build>) → <new> (<build>)` and the release notes. The new version counts on from the highest version tag, also when that release is not the latest. To pick a version, add it: `scripts/mac/release.sh --dry-run 1.1.0`. To write the notes from an older tag (for example to repeat the notes of a release that never reached everyone), add `--notes-since <tag>`: `scripts/mac/release.sh --dry-run --notes-since v1.0.38`.

3. **Confirm.** Tell the user the new version, the commit, and the commits since the last release, and show the release notes the dry run printed. Wait for a yes.

4. **Draft.** Run the same command without `--dry-run` (keep `--notes-since` or the version if you used them). It takes a few minutes: it runs the tests, commits and pushes the version bump, tags that commit `v<version>` and pushes the tag, builds, signs ad-hoc, and creates a **draft** release with the pkg, the dmg and the `.sha256` file. It ends by printing the tag, the commit, the draft's URL and the next steps. The draft is not public yet.

5. **Windows files.** On the Windows PC, the user runs:

   ```powershell
   git fetch --tags; git checkout v<version>
   scripts\windows\publish.ps1 -Tag v<version>
   ```

   It uploads `gas-<version>-windows-x64.exe` and its `.sha256` to the draft. Wait until the user says it is done.

6. **Publish.** On the same Mac as step 4 (it needs `dist/`), with the same `GH_TOKEN` if you used one:

   ```bash
   scripts/mac/finish-release.sh --dry-run <version>
   scripts/mac/finish-release.sh <version>
   ```

   It checks that the draft has exactly the 5 files and that `dist/gas-<version>.pkg` matches its `.sha256`, publishes the release as the latest, and points the Homebrew cask at the new `.dmg`. If the Windows files are missing it stops. `--mac-only` publishes with only the 3 Mac files: use it only when the owner says so. `--win-only` publishes a draft with only the 2 Windows files, not as the latest and without Homebrew: use it only when the owner says so.

7. **Check.**

   ```bash
   gh api repos/gilador/gas/releases/latest --jq '[.tag_name, .draft, ([.assets[].name] | sort)]'
   ```

   The tag must be the new version, `draft` false, with 5 assets: `gas-<version>.dmg`, `gas-<version>.pkg`, `gas-<version>.pkg.sha256`, `gas-<version>-windows-x64.exe`, `gas-<version>-windows-x64.exe.sha256`. (Don't use unauthenticated `curl` on the API; it hits rate limits.)

   And the Homebrew cask points at it:

   ```bash
   gh api repos/gilador/homebrew-tap/contents/Casks/gas.rb --jq .content | base64 --decode | grep -E '^  (version|sha256) '
   ```

   `version` must be the new version, and `sha256` must match `shasum -a 256 dist/gas-<version>.dmg`. If not, run `scripts/mac/update-tap.sh <version>` (with the same `GH_TOKEN`).

8. **Report.** Give the release link. Installed copies offer the update within 6 hours, or at once with Settings → Check for updates.

**If something fails:** the scripts stop at the first error and say what to do.
- No admin rights, no new commits, or a dirty tree: fix the cause. Do not work around the check.
- What's new is not updated: add the entry in a pull request first. Add `--no-whats-new` only when the owner says no feature needs one.
- A release or tag for the version already exists: `release.sh` stops before it changes anything. If it is a draft waiting for the Windows files, go on with step 5.
- The push worked but the draft was not made: run the `scripts/mac/publish.sh [--notes-since <tag>] <version>` command that `release.sh` printed, after the fix.
- Never publish a draft by hand, and never delete or re-tag a published release, without the repo owner's OK.
