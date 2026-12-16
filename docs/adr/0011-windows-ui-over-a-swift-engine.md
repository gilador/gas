# 0011. The Windows app is a C# UI over a Swift engine process

- **Status:** Proposed
- **Date:** 2026-12-15

## Context

gas is a Swift app. Its logic (`UsageCore`) is almost plain Foundation and can build on Windows, but its UI is SwiftUI and AppKit and cannot. A Windows version needs a new UI. Writing the logic again in another language would give two copies of the providers, the security rules of ADR 0004 and every later feature.

## Decision

- On Windows, gas is two programs. `gas-engine.exe` is Swift: it runs `UsageCore` and owns the refresh timer, the state files, the settings and every usage decision. `Gas.exe` is C# (WPF): it draws the tray icon, the popup, the panel and the windows.
- `Gas.exe` starts the engine as a child process. They exchange one JSON message per line over the child's stdin and stdout. There is no port, socket or named pipe.
- The UI holds no usage logic. It shows the `state` the engine sends and sends the user's actions back. Text that depends on usage rules is formatted by the engine.
- No message carries a token, an account id or server text. A test fails if one does. This extends the leak tests of ADR 0004 to the process boundary.
- The engine's logic lives in a library, `UsageEngine`, with no Windows-only code, so its tests run on macOS too.

Spec: `docs/superpowers/specs/2026-12-15-windows-support-design.md`.

## Consequences

- A provider, a fix or a new rule is written once, in Swift, and both apps get it.
- The Windows build needs two toolchains (Swift and .NET), and the message format is a contract that both sides must keep. Fixture files checked by both test suites guard it.
- The Windows download is larger, because it bundles .NET and the Swift runtime.
- The Mac app still wires `UsageCore` itself, so app-level behavior (timers, alert state) exists twice: in the Mac app and in `UsageEngine`. Moving the Mac app onto the engine would remove that, and is left for later.
- A change to `UsageCore` can break the other system. It must pass the tests on both before it is pushed.
