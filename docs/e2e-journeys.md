# End-to-end journeys

This is the list of what a person does in gas, each journey with a test that clicks through the real Mac app and one that clicks through the real Windows app, on demo data. A test carries its journey id in its name, `testJ02_…` on the Mac and `J02_…` on Windows. `scripts/check-e2e-parity.sh` fails when this list and the two suites disagree

| Id | Journey | Apps | Ids |
| --- | --- | --- | --- |
| J01 | First run with everything ready: the privacy notice shows once and closes (Mac only step), no setup window opens by itself, the panel is fully on a screen, Setup opened from the popup through Settings has one row per provider, and after a restart the notice stays closed | Both | `gas.menubar`, `privacy`, `privacy.close`, `panel`, `popup.settings`, `settings`, `settings.setup`, `setup`, `setup.row.<id>` |
| J02 | The popup marks a build from source as a dev build, shows the four providers in display order, each limit has its demo number and a reset line, and a click on Refresh changes the update time | Both | `gas.menubar`, `popup`, `popup.provider.<id>`, `popup.provider.<id>.limit.<limit>.value`, `popup.provider.<id>.limit.<limit>.reset`, `popup.updated`, `popup.refresh`, `popup.devbuild` |
| J03 | Show remaining and time left until reset each change what the popup shows, and back. The pace forecast is not part of it: Windows cannot show one on demo data | Both | `settings.usageDisplay`, `settings.showResetCountdown`, `popup.provider.<id>.limit.<limit>.value`, `popup.provider.<id>.limit.<limit>.reset` |
| J04 | Turning a provider off removes it from the popup and the panel, and the last one cannot be turned off | Both | `settings.provider.<id>`, `popup.provider.<id>`, `panel.provider.<id>` |
| J05 | Extended, minimized and horizontal, alone and together, each change the panel, and it stays fully on a screen | Both | `settings.panelExtended`, `settings.panelMinimized`, `settings.panelHorizontal`, `panel` |
| J06 | The panel drags from anywhere on it and is at the same place after a restart | Both | `panel`, `panel.provider.<id>` |
| J07 | A click in the Settings sidebar scrolls to the section, and the item stays selected | Both | `settings.sidebar.<section>`, `settings.section.<section>` |
| J08 | Quit asks on the dialog card. Cancel keeps gas running, and a yes ends it | Both | `popup.quit`, `dialog`, `dialog.primary`, `dialog.secondary` |
| J09 | An unseen What's new shows its row in the popup, a click opens it, Earlier shows older items, and the row is gone after closing | Both | `popup.whatsnew`, `whatsnew`, `whatsnew.item.<n>`, `whatsnew.earlier`, `whatsnew.done` |
| J10 | The update banner shows each phase: available, downloading and failed | Both | `popup.update` |
| J11 | A reset shows its count, Use reset asks first, Cancel changes nothing, and the count drops after a yes | Both | `popup.provider.<id>.resets`, `popup.provider.<id>.useReset`, `dialog`, `dialog.primary`, `dialog.secondary` |
| J12 | The holiday decoration shows on a forced date and goes away with its setting | Both | `panel.holiday`, `settings.holidayDecoration` |
| J13 | Issue #1: while the critical dialog is open, a refresh still finishes | Mac only: Windows shows a notification and no dialog | `dialog`, `popup.refresh`, `popup.updated` |
| J14 | Issue #17: a larger menu bar size makes the menu bar item wider | Mac only: Windows sizes tray icons itself | `settings.menuBarFontSize`, `gas.menubar` |
| J15 | Renew OpenAI token automatically starts on, stays off after a restart, and cannot be switched while OpenAI is off. The renewal itself is not part of it: a demo run reads no sign-in and starts no Codex | Both | `settings.renewOpenAIToken`, `settings.provider.openai` |

## Adding a journey

1. Add a row with the next number, what the user does and sees, the apps, and the ids it uses. A journey for one app gives the reason, such as `Mac only: <reason>`
2. Give each new control the same id in both apps and add it to the list below: `accessibilityIdentifier` on the Mac, `AutomationProperties.AutomationId` on Windows
3. Write `testJ<nn>_…` in `Mac/E2E` and `J<nn>_…` in `Windows/Gas.E2E`. Find controls by id and wait for a condition, never for a fixed time
4. Break what the journey checks on purpose and see each test fail
5. Run `scripts/check-e2e-parity.sh`, then `scripts/mac/e2e.sh J<nn>` and `scripts/windows/e2e.ps1 -Filter J<nn>`

## Installer journeys

These run the real installers on throwaway machines, with the previous public release and a stand-in for GitHub (ADR 0031). On the Mac `scripts/mac/install-tests-vm.sh run --build` runs them in virtual machines, on Windows the `installers` workflow does. `scripts/check-e2e-parity.sh` does not read this table

| Id | Journey | Apps |
| --- | --- | --- |
| I01 | Fresh install: the right version runs once, its icon is there and the popup opens. On the Mac from the `.pkg` and from the `.dmg`; on Windows gas is also in the Start menu and starts at login | Both |
| I02 | Install over a running gas: the old one is gone, one new one runs and the settings are kept | Both |
| I03 | Update from inside gas: the previous release offers the new version, Update installs it, the settings are kept, the new gas asks the release page and no update is offered after | Both |
| I04 | Bad download: gas says the checksum does not match, nothing is saved or started, and the old version keeps running | Both |
| I05 | Uninstall: the app, the Start menu entry and the login entry are gone, and the settings stay | Windows only: the Mac has no uninstaller |

## Control ids

An id is the same string in both apps and never holds account text. `<id>` is the provider id and `<limit>` is the limit id (`session`, `weekly_all` or `monthly`)

- `gas.menubar`: the menu bar item, Mac only
- `popup`: the popup
- `popup.provider.<id>`: one provider in the popup
- `popup.provider.<id>.limit.<limit>.value`: the number of one limit
- `popup.provider.<id>.limit.<limit>.reset`: the reset line of one limit
- `popup.updated`: the update time. In a demo run its value holds the time of the last fetch, with milliseconds on the Mac and whole seconds on Windows, so a test can see a refresh
- `popup.refresh`: the Refresh button
- `popup.settings`: the Settings button
- `popup.setup`: the Setup button of a provider that needs setup
- `popup.quit`: the Quit button
- `popup.whatsnew`: the What's new button, there while something is unseen
- `popup.devbuild`: the "Dev build" mark, there in every build that is not an official release
- `popup.update`: the message of the update banner. In a demo run its value is the phase: `available`, `downloading`, `failed`, or `installing`, Windows only
- `popup.provider.<id>.resets`: the reset badge. In a demo run its value is what it shows: `1`, or `1+` for more than one
- `popup.provider.<id>.useReset`: the Use reset button
- `panel`: the floating panel
- `panel.provider.<id>`: one provider in the panel
- `panel.holiday`: the hat of the holiday decoration, there only while it is drawn
- `settings`: the Settings window
- `settings.setup`: the button in Settings that opens Setup
- `settings.sidebar.<section>`, `settings.section.<section>`: a sidebar item and the header of its section. `<section>` is `general`, `display`, `providers`, `notifications`, `floatingPanel`, `about`, or `privacy`, Mac only
- `settings.<setting>`: a control, named after the setting it changes: `usageDisplay`, `showResetCountdown`, `showTimeToEmpty`, `panelMinimized`, `panelExtended`, `panelHorizontal`, `holidayDecoration`, `renewOpenAIToken`, and `menuBarFontSize`, Mac only
- `settings.provider.<id>`: the switch of a provider
- `dialog`: the dialog card
- `dialog.message`: its text
- `dialog.primary`: its action button, or the only button of a notice
- `dialog.secondary`: its Cancel button
- `whatsnew`: the title of What's new, in the popup or its own window
- `whatsnew.item.<n>`: one item, from 0, the latest first and then the history
- `whatsnew.earlier`: the button that shows the history
- `whatsnew.done`: the button that closes it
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
