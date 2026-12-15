# Repository Guidelines

## Project Overview

AlexToolBox is a macOS 26+ menu-bar-only (`LSUIElement`) utility with three features in one SwiftUI popover:

- **Mouse** (`Sources/MouseControl`): maps Windows pointer acceleration (on/off + 1…11 speed) onto Apple HID pointer properties; optional mouse-wheel inversion.
- **Headset** (`Sources/HeadsetControl`): controls OPPO/OnePlus noise modes over the private melody RFCOMM/SPP protocol.
- **Usage** (`Sources/UsageControl`): reads OpenCode Go quota with an API Key stored in the login Keychain.

It is one SwiftPM executable with zero third-party dependencies. There is no CLI, CI, linter, or formatter. `README.md` is the authoritative user-facing behavior document; keep its documented limitations and privacy claims accurate, and preserve the code's `实测`/verified-vs-unverified comments.

## Architecture & Data Flow

```
MacouseSPI (C declarations, IOKit SPI)
  └── MouseControl (IOKit)
HeadsetControl (IOBluetooth, CoreBluetooth)
UsageControl (Security)
  └── all three ──> AlexToolBox (executable, SwiftUI)
```

- `AlexToolBoxApp.swift` is the `@main` scene: `MenuBarExtra(.window)` → `RootView`.
- `AppDelegate` sets the accessory activation policy and drives `AppModel.shared.start()/shutdown()`.
- `AppModel` (`@MainActor` singleton) owns the mouse service manager/applier, `MouseModel`, `HeadsetLink.shared`, and `UsageModel`.

Feature flows:

1. **Pointer:** `MouseSection` → `MouseModel` → `SettingsStore` (UserDefaults) → `PointerSettingsApplier` → `PointerServiceManager` → private `IOHIDServiceClientSetProperty`. Originals are snapshotted under `~/Library/Application Support/AlexToolBox/originals.plist` and restored on quit, or on next launch after a crash.
2. **Wheel inversion:** `MouseScrollInverter` installs a `CGEvent` tap and negates vertical deltas only when `scrollWheelEventIsContinuous == 0`. Trackpads and Magic Mouse continuous events are intentionally excluded.
3. **Headset:** `HeadsetLink` is a singleton with a 2-second supervisor loop. It finds paired devices by the melody SDP UUID, opens RFCOMM, then uses `OpoProtocol` TLV/frame encoding to set ANC and receive status. It handles sleep/wake, SDP refresh, and one post-wake ACL retry.
4. **Quota:** `UsageSection` → `UsageModel` → `OpenCodeGoUsageClient` (`URLSession`) → `OpenCodeGoUsageParser`; `KeychainStore` persists the API Key. Refresh timing is `UsageControl.RefreshCadence` (60s visible / 300s hidden, 60s tick): a stale snapshot refreshes the moment the panel opens, and the app keeps polling after it closes, so reopening never shows hours-old numbers. `LynShenModel` reuses the same cadence and caches device keys in memory so a refresh never re-reads the Keychain. `UsageQuotaCard` uses `TimelineView(.periodic(by: 30))` for reset countdowns.

## Key Directories

| Path | Purpose |
| --- | --- |
| `Sources/MouseControl/` | Pointer model, acceleration-table encoding, HID discovery/writes, snapshots, scroll inverter |
| `Sources/HeadsetControl/` | OPO protocol, RFCOMM lifecycle, SDP discovery, sleep/wake recovery |
| `Sources/UsageControl/` | OpenCode Go client/parser, typed errors, Keychain storage |
| `Sources/AlexToolBox/` | App entry, models, menu-bar UI, Liquid Glass views |
| `Sources/MacouseSPI/` | Private IOKit HID SPI declarations and link anchor |
| `Tests/` | `MouseControlTests`, `HeadsetControlTests`, `UsageControlTests` |
| `Resources/Info.plist` | Bundle metadata, `LSUIElement`, Bluetooth usage strings |
| `build.sh` | Release build → hand-made `.app` bundle → stable-identity signature (ad-hoc fallback) |

## Development Commands

```bash
# Tests (all three targets)
swift test
swift test --filter MouseControlTests
swift test --filter AccelerationTableTests/testEncodingLayout

# Release build + bundle + sign (stable identity, ad-hoc fallback)
./build.sh

# Run the built app
open build/AlexToolBox.app

# Release binary only
swift build -c release --product AlexToolBox
```

- Use the **Xcode** toolchain with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` for both build and test. CLT on this machine lacks `libSwiftUIMacros.dylib`; `swift test` may still build the executable.
  `build.sh` exports `DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}`.
- `build.sh` writes `build/AlexToolBox.app`; `.build/` and `build/` are ignored. Replacing `/Applications/AlexToolBox.app` is a manual step, not part of the script.
- Always launch the **bundle** (`open build/AlexToolBox.app`), not `swift run` or the bare binary: the hand-made bundle supplies `Info.plist`, bundle identity, Bluetooth strings, and TCC context.
- There is no lint/format target; match existing 4-space Swift style and comments.

## Code Conventions & Common Patterns

- **Layering:** pure models/protocols/parsers live in the three library targets; AppKit/SwiftUI lifecycle and UI state live in `Sources/AlexToolBox`. Keep hardware and network access out of views.
- **Language:** comments and user-visible strings are Chinese; identifiers, commit messages, and this file are English. Preserve `实测` markers—they encode hardware-verified behavior and crash/silent-failure knowledge.
- **Dependency injection:** prefer initializer seams used by tests: `SettingsStore(defaults:)`, `KeychainStore(service:account:)`, `OpenCodeGoUsageClient(timeout:now:)`.
- **State:** app-layer models are `ObservableObject`/`@MainActor` with `@Published private(set)` where possible. UI bindings animate first, then call the model action (`MouseSection`).
- **Async:** use structured `Task` loops with cancellation. `UsageModel.refresh` uses a monotonic `refreshID` so stale/cancelled responses never commit. Do not run concurrent RFCOMM opens.
- **UI:** Liquid Glass (`glassEffect`, `GlassEffectContainer`, `.buttonStyle(.glass/.glassProminent)`), spring/snappy animations, `matchedGeometryEffect` for the section pill, `contentTransition(.numericText)`. Root popover is fixed at **356×274**; new controls must fit.
- **Errors:** typed errors expose Chinese `LocalizedError` text; return typed statuses rather than silently swallowing hardware failures. Avoid logging secrets.

### Critical invariants

- **Never write system scroll settings** (for example `com.apple.swipescrolldirection`). Inversion is event-tap-only; trackpad events must remain untouched.
- **Never write the built-in trackpad.** The target filter, built-in heuristic, and `HIDPointerAccelerationType != "HIDMouseAcceleration"` pre-write check are all load-bearing.
- **Do not parallelize or shorten RFCOMM retries.** Three attempts, 1/2s backoff, 30s cooldown, 20s ACL cooldown, and the single `openTask`/`connectTask` exist because failed opens tear down the ACL and repeated attempts can evict the headset.
- **Do not log or persist the API Key outside the Keychain.** Keep the ephemeral URL session and no-redirect delegate; the Bearer token must never follow a redirect.
- **Pointer writes are irreversible without a snapshot.** Any new managed HID key must be added to `PointerPropertyKey.managed` and `defaultRestoreValue`.
- **Acceleration-table endianness:** only `signature` is native-endian; all other fields are big-endian; 16.16 fixed values use `AccelerationTable.fixed`.
- **`HeadsetLink.stop()` is terminal-ish:** it removes `NSWorkspace` observers. It is only appropriate on app termination; a restart without re-registering loses sleep/wake handling.
- **Do not assign `HeadsetLink.mode` optimistically.** The headset reports normalized submodes; update it only from status/event frames.
- **`MacouseSPI` callback parameter is `void *` on purpose.** Typing it as `IOHIDServiceClientRef` makes the Swift trampoline retain the non-retainable token and crash.
- **Legacy names are load-bearing.** Keep `MacouseSPI`, `melodyUUID`/“melody”, and the test defaults suite `dev.alexblock.macouse.tests`; renaming them can break symbol lookup, SDP service identity, or test isolation.

## Important Files

| File | Why it matters |
| --- | --- |
| `Package.swift` | Target graph, macOS 26 floor, Swift 6.2 tools, language mode v5 |
| `README.md` | Authoritative user-facing behavior and limitations |
| `Sources/AlexToolBox/AlexToolBoxApp.swift` | `MenuBarExtra` scene and status icon |
| `Sources/AlexToolBox/AppDelegate.swift` | Accessory policy, startup, termination |
| `Sources/AlexToolBox/AppModel.swift` | App-wide lifecycle, snapshot restore, wake re-apply, shutdown |
| `Sources/AlexToolBox/RootView.swift` | Fixed-size popover, section switcher, entrance animation |
| `Sources/AlexToolBox/MouseSection.swift`, `MouseModel.swift` | Mouse UI/bindings and pointer/scroll state |
| `Sources/MouseControl/MouseScrollInverter.swift` | Discrete-wheel event tap and accessibility status |
| `Sources/MouseControl/PointerSettingsApplier.swift` | Target filtering, apply chain, snapshot/restore; absent properties restore with documented defaults, never `NULL` |
| `Sources/MouseControl/AccelerationTable.swift` | Mixed-endian HID table encoding and curves |
| `Sources/HeadsetControl/HeadsetLink.swift` | Discovery, RFCOMM lifecycle, retries, sleep/wake |
| `Sources/HeadsetControl/OpoProtocol.swift` | Byte-exact OPO commands, bitmasks, frame decoder |
| `Sources/UsageControl/OpenCodeGoUsageClient.swift` | HTTP, redirect/cache/cookie hardening |
| `Sources/UsageControl/OpenCodeGoUsage.swift` | Flexible parser, clamping, errors |
| `Sources/UsageControl/KeychainStore.swift` | Keychain service/account and error mapping |
| `Sources/MacouseSPI/include/MacouseSPI.h` | Private IOKit SPI declarations; derived from LinearMouse's MIT-licensed `IOKitSPIMac.h`; keep attribution |
| `Resources/Info.plist` | `dev.alexblock.alextoolbox`, macOS 26, Bluetooth strings, `LSUIElement`; bump version together with `OpenCodeGoUsageClient`'s hardcoded User-Agent |
| `build.sh` | Toolchain selection, bundle assembly, stable-identity signing |

## Runtime/Tooling Preferences

- **Platform:** macOS 26.0 minimum; Swift tools 6.2; Swift language mode v5. Liquid Glass APIs are unguarded, so lowering the deployment target is a compile break.
- **Toolchain:** Xcode (`/Applications/Xcode.app/Contents/Developer`); SwiftPM only, no Bun/Node/package-manager dependencies. Builds are arm64-only.
- **Bundle:** hand-assembled by `build.sh`; `Info.plist` is copied verbatim and `Contents/Resources` stays empty. Adding resources requires editing `build.sh`, not `Package.swift`. Keep `dev.alexblock.alextoolbox` in sync across `Info.plist`, `build.sh`, os_log subsystem, and Keychain service.
- **Signing:** `build.sh` signs with the first codesigning identity in the login keychain (`CODESIGN_IDENTITY` overrides) and only falls back to ad-hoc (`codesign --sign -`) when none exists. The identity is what keeps Keychain ACLs and TCC grants across rebuilds: an ad-hoc designated requirement is the cdhash, so it changes every build and every rebuild re-prompts; a certificate pins it to `identifier "dev.alexblock.alextoolbox" and certificate leaf = H"…"`. Do not reintroduce an unconditional `--sign -`. No entitlements, hardened runtime, notarization, or universal binary; the Data Protection keychain (`kSecUseDataProtectionKeychain`) needs an entitlement and must stay unused. If a grant is still stale: `tccutil reset <service> dev.alexblock.alextoolbox`.
- **Permissions:** Bluetooth usage strings are in `Info.plist`. Wheel inversion requires **Accessibility** (`AXIsProcessTrusted`); the app only *infers* missing **Input Monitoring** from zero visible HID services and deep-links to settings.
- **Artifacts:** `.build/` and `build/` are ignored; do not commit generated bundles or DerivedData.

## Testing & QA

- Framework: XCTest across three targets (`swift test`). No coverage threshold or CI. Tests use no mocks, sleeps, async expectations, or skips.
- **Covered:** acceleration-table bytes/driver math/notch multipliers/target selection, scroll event filtering/inversion, OPO byte-exact frames/LEB128/fragmentation/submode mapping, quota parsing/HTTP mapping, Keychain round-trip.
- **Isolation:** UserDefaults tests use a named suite and remove its persistent domain; Keychain tests use a UUID-scoped service and delete it (they hit the real login keychain); parser tests inject `now`; no network, IOKit, or IOBluetooth hardware.
- **Golden-model tests:** assert against captured wire bytes or an independent decoder/driver-math implementation, never an encoder against its own decoder. Use explicit `accuracy:` for every float assertion.
- **Untested by design:** live IOKit service enumeration/writes/restore, event-tap creation/TCC, all of `HeadsetLink`, UI rendering/animations, and `UsageModel`'s network loop. These require hardware/manual checks. `SnapshotStore` has a temp-URL seam but no test; `OpenCodeGoUsageClient` has no injected URLSession, so do not hit the live endpoint to add one.
- **Manual checks:** confirm pointer writes with `log show --last 5m --predicate 'eventMessage CONTAINS "Acceleration key"'` (suggested predicate); inspect headset logs with `log show --last 5m --info --predicate 'subsystem == "dev.alexblock.alextoolbox" AND category == "link"'`; verify wheel inversion with a real wheel and confirm trackpad scrolling is unchanged.
- Add tests in the owning target. Prefer exact fixtures and injected clocks/defaults over sleeps or mocks. Do not add hardware-dependent tests to the default suite.
