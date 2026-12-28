# Packaging scripts

One command builds and packages gas.app:

```
scripts/mac/package.sh [dmg|pkg|all] [--identity "<codesign identity or SHA-1>"]
scripts/mac/package.sh --help
```

Targets (default `all`):
- `dmg` — `dist/gas-<version>.dmg`, a drag-to-/Applications disk image.
- `pkg` — `dist/gas-<version>.pkg`, an installer that puts the app in /Applications and launches it.
- `all` — builds both; the app is built and signed once and reused for both.

## Scripts

They live in `scripts/mac/`.

| Script | Does |
| --- | --- |
| `build-release.sh` | Builds a Release `gas.app` and signs it. Prints the signed app path. |
| `make-dmg.sh` | Wraps the app in a DMG. Builds it first, or reuses a built app path given as `$1`. |
| `make-pkg.sh` | Wraps the app in a `.pkg` installer. Builds it first, or reuses a built app path given as `$1`. |
| `package.sh` | The one entry point above: checks prerequisites, resolves signing, calls the scripts above. |
| `release.sh` | Releases the latest `dev` as a draft GitHub release with the Mac files. See below. |
| `publish.sh` | Tags the pushed version bump and creates the draft release with the Mac files. `release.sh` runs it. |
| `finish-release.sh` | Publishes the draft once it has the Mac and Windows files, then runs `update-tap.sh`. |
| `update-tap.sh` | Points the Homebrew cask in `gilador/homebrew-tap` at a published release's `.dmg`. `finish-release.sh` runs it. |

Run `build-release.sh`, `make-dmg.sh`, or `make-pkg.sh` directly if you only need that one step.

## Dev build or official release

gas shows "Dev build" in the popup and in Settings → About unless the build carries the release stamp. Only the release steps below set `GAS_OFFICIAL_RELEASE=1`, which adds it. Do not set it for a test copy (ADR 0033).

## Signing setup

The identity is picked in this order: `--identity` flag, `SIGN_IDENTITY` env var, `scripts/sign-identity.local`
(one line, git-ignored), else ad-hoc.

List available identities:

```
security find-identity -v -p codesigning
```

Ad-hoc is recommended for public builds. gas reads the Claude token through `/usr/bin/security`, so its own
signature does not change Keychain access. A certificate puts its name, often an email address, into every build
(`codesign -dv` shows it). To sign with one anyway, put its name or SHA-1 in `scripts/sign-identity.local`.

## What a friend needs to do

- macOS blocks the downloaded installer ("Apple could not verify … is free of malware"). Once: click Done,
  then System Settings → Privacy & Security → Security → "gas-1.0.1.pkg was blocked" → Open Anyway,
  and enter the Mac password. (macOS 15+ removed the right-click → Open shortcut.)
  Terminal alternative: `xattr -d com.apple.quarantine ~/Downloads/gas-<version>.pkg`.
- The installer clears the block on the app itself, so gas launches without a second warning.
- Claude Code signed in, for the Claude numbers.
- Codex CLI signed in, for the OpenAI numbers.

A Developer ID certificate + notarization (paid Apple Developer Program) removes the Open Anyway step (and enables macOS notifications).

## Release

Releases on GitHub are immutable once published, and every release carries both apps, so a release is a draft until it has the Mac and the Windows files (ADR 0020). One GitHub workflow, `release.yml`, builds both apps from the tip of `dev` and publishes. Nothing else moves `main` (ADR 0035). In Claude Code, the `release` skill runs these steps for you.

1. Dry run: `gh workflow run release.yml --ref dev -f mode=dry-run`. It checks everything and shows the new version, the commit and the release notes (the run's summary, and the `release-plan` artifact). It changes nothing. The new version counts on from the highest version tag (1.0.25 → 1.0.26), or is `-f version=…`. `-f notes_since=<tag>` writes the notes from that tag instead of from the latest release.
2. Release: `gh workflow run release.yml --ref dev -f mode=release -f commit=<commit from the dry run>`. It builds and tests the Mac app on a Mac runner and the Windows app on a Windows runner, checks the 5 files and makes a draft release. Then it waits.
3. Approval: the owner approves the run in GitHub (Actions, the run, Review deployments), or in chat through the skill. Then the workflow moves `main` to the released commit and its version bump, tags it `v<version>`, publishes the release as the latest, and points the Homebrew cask in `gilador/homebrew-tap` at the new `.dmg`. Last, `scripts/sync-dev.sh` brings the version bump back to `dev`.
4. Check: the latest release is the new version with 5 assets, and the cask has the new version and checksum.

The build stops without the PostHog key, the secret `GAS_POSTHOG_KEY` of the environment `release-build`. The environment `release` (the owner is its required reviewer) holds `RELEASE_TOKEN`, used only to publish. `only` (mac or windows) and `no_whats_new` are only for the owner's OK.

If the workflow cannot run, the way back is `scripts/mac/release.sh`, then `release-windows.yml` started by hand with `tag=v<version>` and `upload=true`, then `scripts/mac/finish-release.sh <version>`.

gas reads the latest version from the redirect of `https://github.com/gilador/gas/releases/latest`, and asks GitHub's API only when that gives no clear answer (ADR 0037). It installs a release only if the release has both `gas-<version>.pkg` and `gas-<version>.pkg.sha256`.
