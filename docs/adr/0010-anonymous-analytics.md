# 0010. gas sends an anonymous daily heartbeat, and details only by opt-in

- **Status:** Accepted
- **Date:** 2026-12-07

## Context

GitHub download counts include in-app updates and can't tell how many people keep gas running. gas is open source and promises not to take extra secrets, so any analytics must be anonymous, visible in the code, and easy to turn off. A key shipped in an app can always be extracted, open source or not.

## Decision

- A heartbeat (`gas_active`: app version and macOS version) is sent at most once a day, on by default, and only after the user has seen a one-time privacy popup (separate from What's new, shown again only if what is collected changes). It can be turned off at any moment in Settings, with `defaults write com.gilad.agentusage analyticsDisabled -bool true`, or with `DO_NOT_TRACK=1`.
- Everything else (`gas_details`: settings, feature counts, provider error categories) is opt-in, off by default. The user is asked in the privacy popup and can change it at any moment in Settings.
- Events are closed types with allowlisted properties. They never carry personal data, account or usage values, server text, or anything derived from hardware. The ID is a random UUID.
- gas's own small client posts to PostHog's EU batch endpoint, a fixed HTTPS URL. No SDK. PostHog discards IPs and keeps no person profiles.
- The project key is added only by the release build, so source builds and forks send nothing. Extraction from a release is accepted: the key is write-only, and the worst case is fake events.
- `docs/telemetry.md` lists everything sent.

Spec: `docs/superpowers/specs/2026-12-07-anonymous-analytics-design.md`.

## Consequences

- The owner can count active installs and, from people who opt in, see which features are used.
- Adding a property means changing an event type and the telemetry doc. Tests fail if a property is not in the allowlist.
- Someone could send fake events with the extracted key. The fix is to filter them in PostHog or rotate the key in a release.
- Some users will object to any default-on network call. The documented off switch and the short event list are the answer.
