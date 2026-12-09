# CLAUDE.md – NanoKVM Client

Native Client für den Sipeed NanoKVM (nicht Pro). Ziel: macOS, iPadOS und iOS,
evtl. Android/Windows separat. Server-Code und Web-UI liegen im Fork github.com/JuergenLeber/NanoKVM
(`server/` in Go, `web/` in React/TS) – bei Protokollfragen dort nachsehen, nicht raten.

## Projekt

- XcodeGen: `project.yml` ist die Quelle, das `.xcodeproj` wird generiert (nicht einchecken).
  Neue Dateien unter `Sources/` werden nach `xcodegen generate` automatisch aufgenommen.
- Team-ID nur in `Config/Local.xcconfig` (gitignored, `scripts/setup-signing.sh`), nie in project.yml –
  Build-Settings in project.yml würden das xcconfig überstimmen.
- Bauen: `xcodegen generate && xcodebuild -project NanoKVMClient.xcodeproj -scheme NanoKVM -derivedDataPath build build`
- Swift 5-Modus, macOS 14+, SwiftUI + AppKit, `@Observable`. Keine Fremdabhängigkeiten bisher.
- `Sources/Shared` = plattformunabhängig (kein AppKit/UIKit!), `Sources/macOS` = AppKit-Schicht,
  `Sources/iOS` = UIKit-Schicht (iPhone + iPad, Target `NanoKVM-iOS`).
- App ist NICHT sandboxed (CGEventTap braucht Bedienungshilfen). Hardened Runtime an.
- UI-Texte auf Deutsch.

## NanoKVM-Protokoll (Stand Fork, Mai 2026)

- Login: `POST /api/auth/login` JSON `{username, password}`; password =
  `encodeURIComponent(CryptoJS.AES.encrypt(pw, "nanokvm-sipeed-2024"))` (OpenSSL "Salted__"-Format,
  EVP_BytesToKey/MD5, AES-256-CBC). Antwort `{code:0, msg, data:{token}}`.
  Siehe web/src/lib/encrypt.ts, server/utils/encrypt.go, server/service/auth/login.go.
- Auth für alles andere: Cookie `nano-kvm-token=<token>` (server/middleware/jwt.go).
- HID: WebSocket `GET /api/ws`, **binär**, Byte 0 = Typ (server/service/ws/client.go):
  - `0` Heartbeat (Web-UI alle 10 s)
  - `1` + 8 Byte Keyboard-Report `[mod, 0, k1..k6]` → /dev/hidg0
  - `2` + 6 Byte Absolut-Maus `[buttons, xLo, xHi, yLo, yHi, wheel]` (x/y 1…0x7FFF) → /dev/hidg2
  - `2` + 4 Byte Relativ-Maus `[buttons, dx, dy, wheel]` → /dev/hidg1
  - Maus-Buttons: links 0x01, rechts 0x02, Mitte 0x04, zurück 0x08, vor 0x10
  - Wheel: +1 = hoch, -1 = runter
  - Server sendet JSON-Textnachrichten `{type, data}` zurück (z. B. Capture-Status).
  - Achtung: Ältere Doku im Netz beschreibt ein JSON-Array-Format `[1, keycode, ctrl, …]` – veraltet.
- Video: `GET /api/stream/mjpeg` (multipart, boundary=frame); H.264: `/api/stream/h264` (WebRTC-Signalisierung
  über WebSocket, siehe web/src/pages/desktop/screen/h264-webrtc.tsx) und `/api/stream/h264/direct`.
- Text tippen: `POST /api/hid/paste` `{content, langue}`.

## Eingabe macOS

- `KeyCapture`: CGEventTap (cgSessionEventTap, headInsert) schluckt keyDown/keyUp/flagsChanged,
  solange die App aktiv ist; Fallback `NSEvent.addLocalMonitorForEvents`. Freigabe: ⌃⌥⎋.
- `MacKeymap`: kVK-Codes → HID-Usages, Modifier links/rechts über NX_DEVICE*-Bits in den Flags.
- Beim Ende des Abfangens immer `RemoteController.releaseAll()` → keine hängenden Tasten.

## Eingabe iPad

- `RemoteScreenUIView`: First Responder; `pressesBegan/Ended` → `UIKey.keyCode` ist schon die
  HID-Usage (`PadKeymap`). Leere `inputView` unterdrückt die Bildschirmtastatur, bis sie gewollt ist.
- Bildschirmtastatur (`UIKeyInput.insertText`) → `RemoteController.type` → `/api/hid/paste` (seriell).
- `UIApplicationSupportsIndirectInputEvents` muss an bleiben, sonst kein Rechtsklick per Trackpad.
