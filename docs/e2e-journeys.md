# End-to-end journeys

This is the list of what a person does in gas, each journey with a test that clicks through the real Mac app and one that clicks through the real Windows app, on demo data. A test carries its journey id in its name, `testJ02_…` on the Mac and `J02_…` on Windows. `scripts/check-e2e-parity.sh` fails when this list and the two suites disagree

| Id | Journey | Apps | Ids |
| --- | --- | --- | --- |
| J01 | First run with everything ready: the privacy notice shows once and closes (Mac only step), no setup window opens by itself, the panel is fully on a screen, Setup opened from the popup through Settings has one row per provider, and after a restart the notice stays closed | Both | `gas.menubar`, `privacy`, `privacy.close`, `panel`, `popup.settings`, `settings`, `settings.setup`, `setup`, `setup.row.<id>` |
| J02 | The popup shows the four providers in display order, each limit has its demo number and a reset line, and a click on Refresh changes the update time | Both | `gas.menubar`, `popup`, `popup.provider.<id>`, `popup.provider.<id>.limit.<limit>.value`, `popup.provider.<id>.limit.<limit>.reset`, `popup.updated`, `popup.refresh` |

## Control ids

An id is the same string in both apps and never holds account text. `<id>` is the provider id and `<limit>` is the limit id (`session`, `weekly_all` or `monthly`)

- `gas.menubar`: the menu bar item, Mac only
- `popup`: the popup
- `popup.provider.<id>`: one provider in the popup
- `popup.provider.<id>.limit.<limit>.value`: the number of one limit
- `popup.provider.<id>.limit.<limit>.reset`: the reset line of one limit
- `popup.updated`: the update time. In a demo run its value holds the time of the last fetch with milliseconds, so a test can see a refresh
- `popup.refresh`: the Refresh button
- `popup.settings`: the Settings button
- `popup.setup`: the Setup button of a provider that needs setup
- `popup.quit`: the Quit button
- `panel`: the floating panel
- `panel.provider.<id>`: one provider in the panel
- `settings`: the Settings window
- `settings.setup`: the button in Settings that opens Setup
- `setup`: the Setup window
- `setup.row.<id>`: one provider row in Setup
- `privacy`: the privacy notice, Mac only
- `privacy.close`: the button that closes the privacy notice, Mac only

## Demo numbers

| Provider | Limit | Percent used |
| --- | --- | --- |
| Claude | `session` | 72 |
| Claude | `weekly_all` | 41 |
| Codex | `session` | 91 |
| Codex | `weekly_all` | 88 |
| Grok | `monthly` | 23 |
| Gemini | `session` | 18 |
| Gemini | `weekly_all` | 52 |
