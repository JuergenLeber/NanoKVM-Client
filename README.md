# NanoKVM Client (macOS, iPadOS, iOS)

Native SwiftUI app for the Sipeed NanoKVM. Shows the target computer's screen and forwards **all**
keystrokes, including system shortcuts like ⌘⇥, ⌘Space or ⌘Q that a browser does not pass through.

Status: early version, works on Mac and iPad; not every feature has been tested on every platform yet.

## Features

- Login like the web UI (CryptoJS-compatible encrypted password, JWT as cookie `nano-kvm-token`)
- Video via H.264 (`/api/stream/h264/direct`, decoded in hardware with VideoToolbox) or MJPEG
  (`/api/stream/mjpeg`); switch in the View menu (Mac) or Settings (iPhone/iPad). Falls back to MJPEG
  automatically if the NanoKVM delivers no H.264 picture
- Automatic reconnect when the connection drops (growing delay up to 30 s; immediately after the Mac
  wakes or the iOS app returns to the foreground)
- Keyboard and mouse via the WebSocket `/api/ws` (binary HID reports)
- macOS: keyboard capture via CGEventTap (with Accessibility permission), otherwise a fallback without
  system shortcuts
- Absolute mouse including right/middle click and scrolling
- iPhone/iPad: touch, trackpad/mouse and hardware keyboard, key bar with sticky modifiers and shortcuts,
  pinch to zoom
- Zoom on the Mac too (trackpad pinch, ⌘+ / ⌘− / ⌘0)
- Send text and passwords to the target
- Mouse jiggler (off / relative / absolute) as the first toolbar item – only shown if the NanoKVM
  firmware offers it (`/api/vm/mouse-jiggler`); the icon shows whether it is active
- "Power and USB" menu (power icon, green while the target's power LED is on; without the ATX cable the LED reads as off): reconnect USB
  (`/api/hid/reset`, replugs keyboard, mouse and virtual drive) and – if the NanoKVM has the ATX
  connection – power button (short / 12 s force off) and reset button (`/api/vm/gpio`), each with a
  confirmation
- Password stored in the Keychain
- UI in English and German (follows the system language)

## Building

```bash
brew install xcodegen
xcodegen generate          # creates NanoKVMClient.xcodeproj from project.yml
open NanoKVMClient.xcodeproj
```

Set up signing once: `scripts/setup-signing.sh` reads the team ID from the "Apple Development"
certificate in the Keychain (or use `scripts/setup-signing.sh <TEAM_ID>`) and writes it to
`Config/Local.xcconfig` (not checked in). Do not change signing in the generated project in Xcode –
the next `xcodegen generate` overwrites it. A **stable signature matters**: with "Sign to Run Locally"
the signature changes on every build and macOS forgets the Accessibility permission. The simulator
needs no team.

From the command line or VS Code:

```bash
xcodegen generate
xcodebuild -project NanoKVMClient.xcodeproj -scheme NanoKVM -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/NanoKVM.app
```

For VS Code: the **Swift** extension (swiftlang) for language support, **SweetPad** to build and run
Xcode projects. For proper code completion set up `xcode-build-server`
(`brew install xcode-build-server`, then `xcode-build-server config -project NanoKVMClient.xcodeproj -scheme NanoKVM`).

## Usage (Mac)

- Click into the picture → the keyboard is captured. **⌃⌥⎋** (Ctrl+Option+Escape) releases it.
- The first time, macOS asks for the Accessibility permission
  (System Settings → Privacy & Security → Accessibility). Restart the app afterwards.
- When the app goes to the background (click into another window), capturing ends automatically
  and all keys are released on the target.
- **Zoom:** pinch on the trackpad (around the pointer, up to 5×), two-finger double tap toggles
  fit/2×, or View → Zoom In/Out/Fit to Window (⌘+ / ⌘− / ⌘0) and the toolbar buttons. While the
  keyboard is captured, ⌘+ etc. go to the target – use the trackpad or toolbar then. When zoomed,
  the view pans along as the pointer nears an edge; the badge at the bottom right shows the factor
  and fits the picture again on click. Scrolling still goes to the target.

## Sending text and passwords

Button *Text/Password* (Mac: toolbar; iPhone/iPad: key bar or the *More Keys* menu): enter the text
hidden (iPhone/iPad: AutoFill from the Passwords app), choose the target's keyboard layout, optionally
*Press Enter afterwards* – the NanoKVM then types it character by character (`/api/hid/paste`). The
server silently skips characters it does not know for the layout, so the app checks beforehand and
disables *Send* while anything cannot be typed. Dead keys (e.g. ^ ´ on German) trigger a warning.
Nothing is stored. Without HTTPS the password travels through the LAN unencrypted.

## iPad and iPhone

Build: scheme **NanoKVM-iOS** in Xcode, or from the command line.

Simulator:

```bash
xcodebuild -project NanoKVMClient.xcodeproj -scheme NanoKVM-iOS \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build build
xcrun simctl install booted build/Build/Products/Debug-iphonesimulator/NanoKVM.app
```

Device (signing set up, see above; Developer Mode enabled on the device under
Settings → Privacy & Security → Developer Mode):

```bash
xcrun devicectl list devices                     # find the device ID
xcodebuild -project NanoKVMClient.xcodeproj -scheme NanoKVM-iOS \
  -destination 'id=<DEVICE-ID>' -derivedDataPath build \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
xcrun devicectl device install app --device <DEVICE-ID> build/Build/Products/Debug-iphoneos/NanoKVM.app
```

`-allowProvisioningDeviceRegistration` registers a new device with the team and adds it to the
provisioning profile. Without it the installation fails ("This provisioning profile cannot be
installed on this device"). Always install the build from `Debug-iphoneos` – the one from
`Debug-iphonesimulator` only runs in the simulator ("Mismatched platform").

- **Fingers:** tap = left click, drag = move pointer, hold and drag = drag with the left button,
  two-finger tap = right click, two-finger drag = scroll.
- **Zoom:** pinch (or trackpad pinch) zooms up to 5×; afterwards a two-finger drag pans the view.
  Whether a two-finger gesture zooms or scrolls is decided at its start: distance changes first =
  zoom, fingers move together first = scroll on the target. When a finger or the pointer gets near
  the edge, the view pans along. A badge at the bottom right shows the factor; tapping it fits the
  picture again.
- **Trackpad/mouse:** pointer, left/right/middle click and scrolling directly; the local pointer is
  hidden over the picture.
- **Hardware keyboard:** always forwarded. iPadOS keeps a few shortcuts for itself
  (⌘⇥, ⌘Space, ⌘H, Globe shortcuts); the key bar covers those.
- **Key bar** (bottom, can be hidden): Esc, Tab, arrows, modifiers and shortcuts depending on the
  *target system* (PC/Apple switch at the left end of the bar): Windows/Linux e.g. Alt+Tab, Win+D,
  Task Manager, Ctrl+Alt+Del; macOS e.g. ⌘⇥, ⌘C, ⌘V, ⇧⌘4, Spotlight, Mission Control. Tapping
  Alt+Tab or ⌘⇥ repeatedly cycles on; the modifier is released only after 1 s. Modifier keys latch:
  once = for the next key or click, twice = locked (lock icon), three times = off. Also works with
  the hardware keyboard and the mouse (e.g. latch ⌘ + click).
- **On-screen keyboard:** types via `/api/hid/paste`. The target's layout under *Settings* must match
  (German/English/French).

## Mac release (Developer ID, notarized)

Daily builds use development signing. For a Mac build that others can open without a Gatekeeper
warning:

```bash
# once: app-specific password from account.apple.com → Sign-In and Security
xcrun notarytool store-credentials nanokvm-notary --apple-id <APPLE_ID> --team-id <TEAM_ID>

scripts/release-mac.sh                 # archive, Developer ID, notarize, staple
scripts/release-mac.sh --skip-notarize # sign only, to try out the export
```

The result is `build/release/NanoKVM-<version>.dmg` and `.zip`. The version comes from
`MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `project.yml`. Xcode creates the Developer ID
certificate on the first export if needed.

## Localization

English is the source language. Translations live in string catalogs:
`Sources/Shared/Resources/Localizable.xcstrings` (UI) and `Sources/iOS/Resources/InfoPlist.xcstrings`
(permission texts). Xcode adds new strings to the catalog when building in the IDE; from the command
line, sync them with `xcrun xcstringstool sync <catalog> --stringsdata <file.stringsdata> …` using the
`.stringsdata` files from the build directory.

## App icon

Drawn in code: `swift scripts/make-icon.swift` renders the iOS icon (1024 px, full bleed) and the macOS
icon set (rounded square with margin and shadow) into the asset catalogs.

## Known issues / next steps

- [ ] ISO keyboard: verify `MacKeyTranslator.swapISOKeys` (^ and < on German keyboards)
- [ ] Mapping options: ⌘ → Ctrl for Windows/Linux targets
- [ ] Function keys: without "Use F1, F2, etc. keys as standard function keys", macOS sends media
      events for F1–F12 instead of keys – either add a hint or capture NX_SYSDEFINED events
- [ ] Manage multiple devices, Bonjour discovery
- [ ] macOS: menu commands, full screen, hide the local pointer over the picture
- [ ] Virtual media (mount ISO)
