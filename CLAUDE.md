# CLAUDE.md – NanoKVM Client

Native client for the Sipeed NanoKVM (not Pro). Targets: macOS, iPadOS and iOS,
maybe Android/Windows separately later. Server code and web UI are in the fork github.com/JuergenLeber/NanoKVM
(`server/` in Go, `web/` in React/TS) – look there for protocol questions, don't guess.

## Project

- XcodeGen: `project.yml` is the source, the `.xcodeproj` is generated (not checked in).
  New files under `Sources/` are picked up automatically after `xcodegen generate`.
- Team ID only in `Config/Local.xcconfig` (gitignored, `scripts/setup-signing.sh`), never in project.yml –
  build settings in project.yml would override the xcconfig.
- Build: `xcodegen generate && xcodebuild -project NanoKVMClient.xcodeproj -scheme NanoKVM -derivedDataPath build build`
- Swift 5 mode, macOS 14+ / iOS 17+, SwiftUI + AppKit/UIKit, `@Observable`. No third-party dependencies so far.
- `Sources/Shared` = platform-independent (no AppKit/UIKit!), `Sources/macOS` = AppKit layer,
  `Sources/iOS` = UIKit layer (iPhone + iPad, target `NanoKVM-iOS`).
- The Mac app is NOT sandboxed (CGEventTap needs Accessibility). Hardened Runtime on.
- Everything around the code is English: comments, README, docs, commit messages.
- UI is localized: English source strings in code, German in `Sources/Shared/Resources/Localizable.xcstrings`
  (permission texts: `Sources/iOS/Resources/InfoPlist.xcstrings`). SwiftUI literals are localized
  automatically; strings built as `String` need `String(localized:)`. After adding strings, sync the catalog
  (`xcrun xcstringstool sync … --stringsdata …`) and add the German translation.
- App icon is generated: `swift scripts/make-icon.swift` (don't edit the PNGs by hand).

## NanoKVM protocol (as of the fork, May 2026)

- Login: `POST /api/auth/login` JSON `{username, password}`; password =
  `encodeURIComponent(CryptoJS.AES.encrypt(pw, "nanokvm-sipeed-2024"))` (OpenSSL "Salted__" format,
  EVP_BytesToKey/MD5, AES-256-CBC). Response `{code:0, msg, data:{token}}`.
  See web/src/lib/encrypt.ts, server/utils/encrypt.go, server/service/auth/login.go.
- Auth for everything else: cookie `nano-kvm-token=<token>` (server/middleware/jwt.go).
- HID: WebSocket `GET /api/ws`, **binary**, byte 0 = type (server/service/ws/client.go):
  - `0` heartbeat (web UI every 10 s)
  - `1` + 8-byte keyboard report `[mod, 0, k1..k6]` → /dev/hidg0
  - `2` + 6-byte absolute mouse `[buttons, xLo, xHi, yLo, yHi, wheel]` (x/y 1…0x7FFF) → /dev/hidg2
  - `2` + 4-byte relative mouse `[buttons, dx, dy, wheel]` → /dev/hidg1
  - Mouse buttons: left 0x01, right 0x02, middle 0x04, back 0x08, forward 0x10
  - Wheel: +1 = up, -1 = down
  - The server sends JSON text messages `{type, data}` back (e.g. capture status).
  - Careful: older docs online describe a JSON array format `[1, keycode, ctrl, …]` – outdated.
- Video: `GET /api/stream/mjpeg` (multipart, boundary=frame); H.264: `/api/stream/h264` (WebRTC signaling
  via WebSocket, see web/src/pages/desktop/screen/h264-webrtc.tsx) and `/api/stream/h264/direct`.
  The app uses the direct one (`H264Stream`): WebSocket, one binary message per frame =
  `[keyframe 0/1][timestamp µs, 8 bytes LE][H.264 Annex B]`, SPS/PPS in-band with keyframes
  (server/service/stream/direct). New clients must wait for the next keyframe.
- Typing text: `POST /api/hid/paste` `{content, langue}` (langue "en"/"de"/"fr"). The server silently skips
  characters it cannot map – `TypingLanguage` mirrors the character sets from server/service/hid/paste.go.
- USB reconnect: `POST /api/hid/reset` (no body) – rebinds the USB controller (`S03usbdev restart_phy`),
  the host sees an unplug/replug of keyboard, mouse and virtual drive; answers after 1–3 s.
- ATX: `POST /api/vm/gpio` `{type: "power"|"reset", duration: ms}` (web UI: 800 ms short, 12 s force off),
  `GET /api/vm/gpio` → `{pwr, hdd}` LEDs (web UI polls every 5 s). Read failure = no ATX → buttons hidden.
- Mouse jiggler: `GET /api/vm/mouse-jiggler` → `{enabled, mode}`, `POST /api/vm/mouse-jiggler/` (note the
  trailing slash, that is how the route is registered) `{enabled, mode}`; mode "relative"/"absolute",
  off = enabled false. Firmware without it answers 404 → the app hides the control.

## Input on macOS

- `KeyCapture`: CGEventTap (cgSessionEventTap, headInsert) swallows keyDown/keyUp/flagsChanged
  while the app is active; fallback `NSEvent.addLocalMonitorForEvents`. Release: ⌃⌥⎋.
- `MacKeymap`: kVK codes → HID usages, left/right modifiers via the NX_DEVICE* bits in the flags.
- Always call `RemoteController.releaseAll()` when capturing ends → no stuck keys.

## Input on iPhone/iPad

- `RemoteScreenUIView`: first responder; `pressesBegan/Ended` → `UIKey.keyCode` already is the
  HID usage (`PadKeymap`). An empty `inputView` suppresses the on-screen keyboard until it is wanted.
- On-screen keyboard (`UIKeyInput.insertText`) → `RemoteController.type` → `/api/hid/paste` (serialized).
- `UIApplicationSupportsIndirectInputEvents` must stay on, otherwise no right click via trackpad.
- Two-finger gestures: the start decides zoom (pinch) vs. scroll on the target; scroll direction was
  verified on a device (fingers down = wheel down).
