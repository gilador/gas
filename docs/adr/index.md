# Architecture Decision Records

Each ADR records one decision: the context, what was decided, and what follows from it. ADRs are short and are not rewritten after they are accepted. A later decision that changes one gets its own ADR, and the old one's status becomes "Superseded by ADR-NNNN".

To add one, copy [`template.md`](template.md) to `NNNN-short-title.md` with the next number, and add it to the list below.

| ADR | Title | Status |
|---|---|---|
| [0001](0001-record-architecture-decisions.md) | Record architecture decisions | Accepted |
| [0002](0002-reset-and-refresh-time-format.md) | Reset and refresh times read as wall-clock times and countdowns | Accepted |
| [0003](0003-panel-moves-only-by-its-handle.md) | The floating panel moves only by its handle | Superseded by [0007](0007-panel-moves-from-anywhere.md) |
| [0004](0004-provider-security-baseline.md) | Every provider meets the same security baseline | Accepted |
| [0005](0005-grok-usage-over-http-not-the-cli.md) | Grok usage is read over HTTP with the CLI's access token, not by driving the CLI | Accepted |
| [0006](0006-recover-refreshes-after-network-reconnection.md) | Recover refreshes after network reconnection | Accepted |
| [0007](0007-panel-moves-from-anywhere.md) | The floating panel moves from anywhere on it | Accepted |
| [0008](0008-fast-sampling-near-empty.md) | A provider close to empty may be sampled every 2 minutes | Accepted |
| [0009](0009-reset-line-can-show-time-left.md) | The reset line can show the time left instead of the date | Accepted |
| [0010](0010-anonymous-analytics.md) | gas sends an anonymous daily check-in, and details only by opt-in | Accepted |
| [0011](0011-windows-ui-over-a-swift-engine.md) | The Windows app is a C# UI over a Swift engine process | Proposed |
| [0012](0012-minimized-floating-panel.md) | The floating panel has a minimized mode on Windows | Accepted |
| [0013](0013-launch-at-login-on-by-default.md) | gas launches at login by default | Accepted |
| [0014](0014-settings-sidebar-scrolls-one-page.md) | The Settings sidebar scrolls one page, and a clicked item stays highlighted | Accepted |
| [0015](0015-mac-and-windows-folders.md) | The Mac app and the Windows app live in separate folders | Accepted |
| [0016](0016-holiday-theme.md) | The floating panel wears a holiday hat on built-in dates | Accepted |
| [0017](0017-one-version-and-one-release-for-both-apps.md) | The Mac and Windows apps share one version, one release and the same features | Accepted |
| [0018](0018-windows-engine-starts-the-installer.md) | On Windows the engine starts the checked installer | Proposed |
| [0019](0019-minimized-panel-on-the-mac.md) | The floating panel has a minimized mode on the Mac too | Accepted |
| [0020](0020-a-release-is-a-draft-until-it-has-both-apps.md) | A release is a draft until it has both apps | Accepted |
| [0021](0021-github-actions-builds-and-publishes-the-release.md) | GitHub Actions builds both apps and publishes the release | Accepted |
| [0022](0022-gas-can-ask-a-provider-cli-to-use-a-reset.md) | gas can ask a provider's CLI to use a limit reset | Accepted |
| [0023](0023-every-dialog-is-the-gas-dialog-card.md) | Every dialog is the gas dialog card | Accepted |
| [0024](0024-providers-follow-what-is-installed.md) | Providers follow what is installed, and setup lists them all | Accepted |
| [0026](0026-the-website-is-static-files-on-github-pages.md) | The website is static files on GitHub Pages | Proposed |
| [0027](0027-gemini-usage-over-http-not-the-cli.md) | Gemini usage is read over HTTP with the CLI's OAuth token, not by driving the CLI | Accepted |
| [0028](0028-all-providers-refresh-together.md) | All providers refresh together, on one timer | Accepted |
| [0029](0029-explorer-starts-gas-after-an-install.md) | Explorer starts gas after an install on Windows | Proposed |
| [0030](0030-a-new-sign-in-refreshes-at-once.md) | A new sign-in refreshes the provider at once | Accepted |
| [0031](0031-the-update-test-stands-in-for-github.md) | The update test stands in for GitHub | Proposed |
| [0032](0032-user-journeys-are-tested-in-both-apps-before-a-pull-request.md) | User journeys are tested in both apps before a pull request | Proposed |
| [0033](0033-a-build-is-a-dev-build-unless-the-release-stamps-it.md) | A build is a dev build unless the release stamps it | Proposed |
| [0034](0034-codex-renews-its-own-sign-in.md) | gas lets Codex renew its own sign-in | Proposed |
| [0035](0035-main-moves-only-with-a-release.md) | `main` moves only with a release | Proposed |
| [0036](0036-a-cancelled-check-leaves-no-mark.md) | A cancelled check leaves no mark | Proposed |
| [0037](0037-the-update-check-reads-the-release-page.md) | The update check reads the release page | Proposed |
| [0038](0038-the-website-counts-visits-without-cookies.md) | The website counts visits without cookies | Proposed |
