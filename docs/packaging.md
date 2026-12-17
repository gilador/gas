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
| `release.sh` | Releases the latest `main` as a draft GitHub release with the Mac files. See below. |
| `publish.sh` | Tags the pushed version bump and creates the draft release with the Mac files. `release.sh` runs it. |
| `finish-release.sh` | Publishes the draft once it has the Mac and Windows files, then runs `update-tap.sh`. |
| `update-tap.sh` | Points the Homebrew cask in `gilador/homebrew-tap` at a published release's `.dmg`. `finish-release.sh` runs it. |

Run `build-release.sh`, `make-dmg.sh`, or `make-pkg.sh` directly if you only need that one step.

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

Releases on GitHub are immutable once published, and every release carries both apps, so a release is a draft until it has the Mac and the Windows files (ADR 0020). In Claude Code, the `release` skill runs these steps for you.

1. `scripts/mac/release.sh --dry-run` runs the checks and prints the new version and the release notes, but changes nothing. The new version counts on from the highest version tag (1.0.25 → 1.0.26), or is the version you give. `--notes-since <tag>` writes the notes from that tag instead of from the latest release.
2. `scripts/mac/release.sh` takes the latest `main` from GitHub, runs the tests, commits and pushes the version bump, tags that commit `v<version>` and pushes the tag, builds and signs ad-hoc, and creates a draft release with the pkg, the dmg and the `.sha256` file. It prints the tag, the commit, the draft's URL and the next steps.
3. On the Windows PC, `scripts/windows/publish.ps1 -Tag v<version>` uploads the installer and its `.sha256` to the draft.
4. `scripts/mac/finish-release.sh <version>` (try `--dry-run` first) checks that the draft has the 5 files and that `dist/gas-<version>.pkg` matches its `.sha256`, publishes the release as the latest, and points the Homebrew cask in `gilador/homebrew-tap` at the new `.dmg` (`scripts/mac/update-tap.sh <version>`; if that step fails, the release stays out and the script prints the command to rerun). Run it on the Mac that ran `release.sh`. `--mac-only` publishes without the Windows files, only with the owner's OK. `--win-only` publishes a draft with only the Windows files, not as the latest and without Homebrew, only with the owner's OK.

## Make the draft by hand

1. Set `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`, commit, and push `main`.
2. Run `scripts/mac/package.sh all`. It writes the pkg, the dmg and `gas-<version>.pkg.sha256` to `dist/`.
3. Run `scripts/mac/publish.sh <version>`. It checks the checksum, tags the pushed commit `v<version>`, and creates the draft release with the three files. Then go on with steps 3 and 4 above.
   To use a gh account that is not the active one: `GH_TOKEN="$(gh auth token --user <account>)" scripts/mac/publish.sh <version>`.

gas checks the latest release on GitHub. It installs a release only if the release has both `gas-<version>.pkg` and `gas-<version>.pkg.sha256`.
