# 0026. The website is static files on GitHub Pages

- **Status:** Proposed
- **Date:** 2026-12-24

## Context

gas needs a page that says what it is, with a privacy page and terms the apps can link to.

## Decision

- The website lives in `site/` as plain static files, with no build step.
- GitHub Pages serves it at `https://gas.gor84.com/`, a subdomain of the owner's domain, set as the custom domain in the repo's Pages settings and deployed by the `pages` workflow. The address GitHub gives, `https://gilador.github.io/gas/`, redirects there.
- `/privacy/` and `/terms/` are fixed addresses, and their section ids are fixed, because the apps will link straight to a section.
- The site sets no cookies and runs no analytics. [ADR 0038](0038-the-website-counts-visits-without-cookies.md) replaces the "no analytics" part. Its fonts load from Google Fonts.
- Headings and standalone lines in the site copy have no closing period.

## Consequences

- Anyone can change a page by editing HTML, and there is nothing to install.
- The header, footer and page head are repeated in each page.
- Changing the domain changes the address the apps link to.
- The domain's DNS must keep pointing at GitHub Pages, and the domain should stay verified in the owner's GitHub account so nobody else can claim it.
- Renaming or removing a section id breaks links in installed apps.
