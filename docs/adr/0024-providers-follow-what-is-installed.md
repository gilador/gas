# 0024. Providers follow what is installed, and setup lists them all

- **Status:** Accepted
- **Date:** 2026-12-24

## Context

Each provider has an on/off flag. Claude and OpenAI were on by default and xAI was off. The setup window used the same flag to choose its rows, so a new user could not install the Grok CLI from there. A user with only Claude Code still saw OpenAI on the panel, asking for a sign-in.

## Decision

The flag decides only what gas shows and reads. It does not decide what setup offers. The rules are the same on the Mac and on Windows.

- **Setup lists every provider.** A provider that is off has a row too. If its tool is not installed, the row offers to set it up. If the tool is installed, the row says "Not used" and offers "Use". An off provider never makes the setup window open by itself.
- **A flag the user has not chosen follows what is installed.** gas stores it as on when it finds the provider's CLI, or when the provider already works. A provider works when gas has just read its usage, or was told by the server to wait. It also counts when gas found its sign-in, but the sign-in has expired or the network is down. Otherwise it stores it as off. gas marks such a flag as automatic, and checks it again at each launch, after the first refresh, and after a successful set-up. So a tool that was installed or removed since then is shown or hidden at the next launch.
- **Setting a tool up turns it on,** as soon as its CLI is found and before the sign-in. A failed install changes nothing.
- **The user's choice is never overwritten.** A choice is the toggle in Settings, "Use", "Don't use", or setting the tool up in gas. It removes the automatic mark. A stored flag without the mark is a choice too, so the flags people set in older versions stay as they are.
- **If every provider would be off, gas changes nothing.** On a new install without any tool the old defaults stay, and the setup window opens and asks. At a later launch the flags stay as they were.
- The last provider that is on still cannot be turned off.

## Consequences

- A new user sees only the tools they have, and can add any other one from the setup window.
- An existing user who never touched a flag gets the same treatment from the first launch after the update.
- A tool installed or removed outside gas shows up or goes away at the next launch, not while gas runs.
- A tool the user turned on or set up in gas stays on after it is removed, until the user turns it off.
- A removed tool that left its sign-in behind still counts as working, so it stays on until that sign-in is gone or the user turns it off.
- Each launch searches for the CLI of every provider that is not a choice and does not work. On the Mac a missing CLI costs a login shell, with a limit of 10 seconds. The searches run at the same time, after the first refresh, and nothing waits for them except the first-run setup check.
- Until the first refresh and the search for the CLIs are done, a new user can briefly see the old defaults.
- If the search misses an installed CLI and the provider does not work at that moment, it is off until the next launch that finds it.
