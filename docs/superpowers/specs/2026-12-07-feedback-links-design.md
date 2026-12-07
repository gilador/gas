# Feedback links in Settings

## Why

The owner wants more GitHub stars. Sending people to GitHub to report a problem or suggest a feature puts them one click from the star button, and gives the project a public place for feedback.

## Decisions

- **Settings → About** gets three buttons:
  - **Report a problem** opens `https://github.com/gilador/gas/issues/new?template=bug_report.yml` with the gas and macOS versions pre-filled.
  - **Suggest a feature** opens the same page with `template=feature_request.yml`.
  - **★ Star on GitHub** opens `https://github.com/gilador/gas`.
- They open in the default browser. gas sends nothing: the user reviews and submits on GitHub.
- Pre-filled fields hold only the gas version and the macOS version (major.minor). No diagnostics, hostnames, paths or account data.
- `.github/ISSUE_TEMPLATE/bug_report.yml` and `feature_request.yml` give structured forms. The bug form asks for the provider, what happened and what was expected, and warns not to paste tokens or diagnostics with secrets. `config.yml` keeps blank issues allowed.
- If the user opted in to analytics details, `app_details` counts clicks on each button (`feedback_bug_clicks`, `feedback_feature_clicks`, `star_clicks`), so the owner can see whether the buttons lead to stars.

## Approaches

1. **GitHub links with templates (chosen).** No server, no token, no PII risk, and it sends people to the repo.
2. **In-app form posting to GitHub.** Needs a token in the app or a server. Rejected: secrets in the app, and it skips the repo page.
3. **Email link.** Feedback goes nowhere public and doesn't help stars. Rejected.

## Tests

- The URL builder produces the right template and query for each button, with percent-encoded versions and no other fields.
