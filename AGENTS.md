# gas — project rules

These rules apply to everyone who works on this repo, people and coding agents (Claude Code, Codex, Grok, and others). Follow them the same way every time.

## Build and test

- Layout: shared Swift logic in `Sources/`, the Mac app in `Mac/`, the Windows app in `Windows/` (it arrives with its own pull request).
- Release scripts for the Mac are in `scripts/mac/`, those for Windows go in `scripts/windows/`, and scripts both use stay in `scripts/`.
- Core logic is in the SwiftPM package `UsageCore`. Run its tests with `swift test`.
- Build the app with:
  ```bash
  xcodegen generate && xcodebuild -project AgentUsage.xcodeproj -scheme AgentUsageApp -destination 'platform=macOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
  ```
- To run a Debug test copy, sign it ad-hoc **without** the hardened runtime: `codesign --force --deep --sign - build/Build/Products/Debug/AgentUsageApp.app`. With `--options runtime`, dyld rejects the Debug dylib and the app crashes at launch.
- Write the test first for logic in `UsageCore`, watch it fail, then make it pass. Keep all tests passing.
- Before a pull request opens, the end-to-end suite of every app the change can reach has passed: `scripts/mac/e2e.sh` for `Mac/`, `scripts/windows/e2e.ps1` for `Windows/`, both for `Sources/`. Without a Windows machine, start the `e2e` workflow on your pushed branch. The Mac suite needs a Mac: without one, the pull request says that it did not run. Every pull request says which suites ran. Both take the mouse and keyboard, so ask before you run them on someone's machine.
- A fix for a bug that can be seen in the UI adds its journey to `docs/e2e-journeys.md` and a test in both apps (ADR 0032).
- A change to `scripts/mac/pkg/`, `scripts/mac/make-*.sh`, `Mac/App/UpdateModel.swift` or `Sources/UsageCore/Update/` runs `scripts/mac/install-tests-vm.sh run --build` before its pull request opens. It needs Tart and opens no window. The Windows half runs by itself on the pull request.
- Larger features get a spec in `docs/superpowers/specs/` and a plan in `docs/superpowers/plans/` before code.
- A change that users can see is not done until What's new covers it. Add the entry in the same branch, before the owner gets a test copy, without being asked. On the Mac it is `Mac/App/WhatsNew.swift`: the items of the next release, and `revision` raised once per release. Windows has its own list (`Sources/UsageEngine/WhatsNew.swift`). In both lists `latest` holds only what the next release adds: the first entry written after a release moves the previous `latest` into `history`, under the version it shipped in. A feature that needs no entry, such as a new icon, says so in its pull request.
- With every change, check whether it is significant enough to change `README.md` and the website in `site/` (live at `https://gas.gor84.com`, with its Privacy and Terms pages). A new provider, a new feature, a changed screen or a change in what gas reads or sends usually is. If it is, update both in the same branch, without being asked.
- The Mac and Windows apps stay in parity (ADR 0017). A feature is not done until both have it. A pull request that covers one app names the pull request that covers the other, or says why the feature fits only one.
- A decision that shapes how gas looks or works, or that is easy to undo by accident, gets an ADR in `docs/adr/` (see `docs/adr/index.md`). Read the related ADRs before changing such behavior.

## Code style

- No comments, except one short line that explains a non-obvious WHY. Never mention tasks or tickets in code.
- Match the code around your change.
- The repo has one README, `README.md` at the root. Other docs go in `docs/` with their own names, for example `docs/adr/index.md`.

## Commits and pull requests

- Commit messages and PR titles use `type(scope): summary`, for example `feat(settings): About section with a GitHub link` or `fix(panel): the floating panel can be dragged again`. Types: `feat`, `fix`, `docs`, `build`, `chore`, `refactor`, `test`, `release`.
- Branch from `origin/dev` and open every pull request to `dev`. GitHub suggests `main`, so set the base yourself. `main` moves only when a release is published (ADR 0035).
- Keep `dev` releasable: a feature that fails there is fixed or reverted.
- PRs are squash-merged, so the PR title becomes the commit on `dev`. Give it the same form.

## Security

- Never read, print, log or commit token values.
- Every provider meets the security baseline in `docs/adr/0004-provider-security-baseline.md`: no server text in logs or diagnostics, read-only credentials, a request floor, rate-limit waits per account, fixed HTTPS endpoints, and leak tests. Review a new provider against it before it ships. In the same review, check whether the provider gives limit resets; if it does, follow `docs/adr/0022-gas-can-ask-a-provider-cli-to-use-a-reset.md`. A provider without resets shows none.
- The credential stores of other tools are read-only for gas: Claude Code's Keychain entry, `~/.codex/auth.json`, `~/.grok/auth.json`, Antigravity (`agy`)'s `~/.gemini/antigravity-cli/antigravity-oauth-token` and Keychain entries (`gemini`/`antigravity-unified`, `gemini`/`antigravity`), and `~/.gemini/oauth_creds.json` (or Gemini CLI's Keychain entry). Never write them.
- Never commit secrets, signing keys or certificates. `scripts/sign-identity.local` and `*.p8` are git-ignored on purpose.
- Public builds are always signed ad-hoc, so no developer name or email is in the signature.

## Releases

Releases are public: every installed gas offers a new release as an update. Only **repo admins** release, and always the same way.

- Release only with the `release` workflow (`.github/workflows/release.yml`), started through the `release` skill (`.claude/skills/release/SKILL.md`). Other agents follow the same steps from that file. The scripts `scripts/mac/release.sh` and `scripts/mac/finish-release.sh` are only the way back if the workflow cannot run.
- Both apps share one version, one tag and one release. Every release carries the Mac files and the Windows files, also when only one app changed. Releases on GitHub are immutable once published, so a release stays a draft until it has both apps (ADR 0020).
- The PostHog key is the secret `GAS_POSTHOG_KEY` of the GitHub environment `release-build`. The build stops without it.
- A release must contain at least one new commit after the latest release. The plan stops when there is none.
- The plan stops when there are new features but the What's new revision of the Mac or the Windows app is the same. Use `no_whats_new` only with the owner's OK.
- The workflow releases the tip of `origin/dev` only, after its tests passed there, and moves `main` to it. Never release from another branch or with local changes, and never push to `main` by hand.
- Steps: dry run → tell the owner the version and the commit and wait for a yes → release run builds both apps and makes a draft with the 5 files → the owner approves → the workflow moves `main` to the released commit and its version bump, tags it, publishes the release as the latest, updates Homebrew and brings the bump back to `dev` → check that the GitHub API reports the new version as the latest with 5 assets.
- The Mac end-to-end suite (`scripts/mac/e2e.sh`, on the owner's Mac, after asking) and the installer tests (ADR 0031) report before each approval. The installer tests are the `installers` job for Windows and `scripts/mac/install-tests-vm.sh` on the owner's Mac. The owner decides on a red or missing one.
- `only: mac` or `only: windows` releases one app. Use it only with the owner's OK. A Windows-only release is never the latest and skips Homebrew.
- Never publish a release by hand, and never delete or re-tag a published release, without the repo owner's OK.
