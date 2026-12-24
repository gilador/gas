# 0026. The website is static files on GitHub Pages

- **Status:** Proposed
- **Date:** 2026-12-24

## Context

gas needs a page that says what it is, with a privacy page and terms the apps can link to.

## Decision

- The website lives in `site/` as plain static files, with no build step.
- GitHub Pages serves it at the address GitHub gives, `https://gilador.github.io/gas/`, deployed by the `pages` workflow. There is no custom domain for now.
- `/privacy/` and `/terms/` are fixed addresses, and their section ids are fixed, because the apps will link straight to a section.
- The site sets no cookies and runs no analytics. Its fonts load from Google Fonts.
- Headings and standalone lines in the site copy have no closing period.

## Consequences

- Anyone can change a page by editing HTML, and there is nothing to install.
- The header, footer and page head are repeated in each page.
- A custom domain later changes the address the apps link to.
- Renaming or removing a section id breaks links in installed apps.
