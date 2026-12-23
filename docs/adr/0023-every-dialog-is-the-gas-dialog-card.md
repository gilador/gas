# 0023. Every dialog is the gas dialog card

- **Status:** Proposed
- **Date:** 2026-12-23

## Context

gas told the user about a critical limit or a new reset in its own dark glass card, but asked "Use a Codex reset?" and "Quit gas?" in a stock macOS alert. The two looked and behaved like dialogs of two different apps. A stock alert also becomes the key window, so a Return or Escape typed for another app can answer it, and a used reset cannot be undone (ADR 0022).

## Decision

Every dialog gas shows on the Mac is the gas dialog card, never a stock alert.

- **One look.** The gas app icon on top, then the title, the text and minimal text buttons. A card about one thing carries its symbol as a small badge on the icon. A card with two notices shows each symbol in front of its title. A notice has one button, `Copy that`. A confirmation has two: `Cancel` on the left, the action on the right.
- **No keyboard.** The card never becomes the key window and drops key events. There is no Return and no Escape.
- **One card at a time.** A confirmation takes the card. Notices that were showing, or arrive meanwhile, come back after the answer. A second confirmation replaces the first, which counts as cancelled.
- **Only a click confirms.** A confirmation is confirmed only by a click on its action button, which does nothing for the first 0.6 seconds so that a double-click cannot press it by accident. The second click of a double-click never confirms, and the 0.6 seconds start again when a gas menu closes, because the menu may have covered the button. A click is judged on when it was pressed, so a press that itself closes the menu still confirms, and a press without a mouse, such as VoiceOver's press action, never does. Replacing it or quitting gas never confirms, and if no card can be shown, nothing happens.

The rules for what the card shows are `DialogQueue` in `UsageCore`; the card is `NoticeDialog.swift` in the Mac app.

Windows differs in three ways, by the owner's choice (the exception to the parity of ADR 0017). It announces a new reset and a critical limit with a system notification, not a card. Its `Use reset` confirmation is its own dialog and keeps Escape to cancel; like the card, it never confirms on Enter and ignores early clicks. And a screen reader can confirm it: once the button is armed, a UI Automation Invoke counts as the click, while on the Mac an accessibility press can only cancel.

## Consequences

- Every dialog looks the same, and a new one needs only its words, its button and, if it fits, a symbol.
- The app keeps running while a confirmation is open, so usage can refresh and the account can change. Code that asks reads the current state again after the answer.
- A dialog cannot be answered from the keyboard, and a confirmation cannot be confirmed with VoiceOver's press action, only cancelled. The quit confirmation loses its Escape shortcut.
