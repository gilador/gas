# 0038. The website counts visits without cookies

- **Status:** Proposed
- **Date:** 2026-12-30

## Context

The website ran no analytics (ADR 0026), so nobody could tell whether a post about gas brought visitors, or whether those visitors went on to download it.

## Decision

- The home page sends a page view and download clicks to the PostHog project gas already uses. This replaces the "runs no analytics" line of ADR 0026. The rest of ADR 0026 stands.
- The site still sets no cookies and stores nothing in the browser. The visit ID lives in the page's memory, so there is no consent banner.
- One small script of our own sends the events, with no SDK. Do Not Track and Global Privacy Control stop it.
- The PostHog project key is in the script. It is write-only, and every visitor's browser receives it anyway. The apps still get theirs only from the release build (ADR 0010).
- `docs/telemetry.md` and the privacy page list what is sent.

## Consequences

- The owner can see which sites and campaign tags bring visits, and how many visits lead to a download click.
- Unique and returning visitors can't be counted: a reload is a new visit.
- Ad blockers drop some events, so the real numbers are higher.
- A download click is not a download. GitHub counts the files.
- A new property means changing the script, the telemetry doc and the privacy page.
