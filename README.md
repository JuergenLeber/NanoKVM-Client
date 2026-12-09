# NanoKVM Client (macOS, iPadOS, iOS)

Native SwiftUI-App für den Sipeed NanoKVM. Zeigt das Bild des Zielrechners und schickt **alle**
Tastendrücke weiter, auch Systemkürzel wie ⌘⇥, ⌘Space oder ⌘Q, die der Browser nicht durchlässt.

Status: minimales Grundgerüst, noch nicht kompiliert/getestet.

## Was drin ist

- Login wie das Web-UI (CryptoJS-kompatibel verschlüsseltes Passwort, JWT als Cookie `nano-kvm-token`)
- Video über MJPEG (`/api/stream/mjpeg`)
- Tastatur und Maus über den WebSocket `/api/ws` (binäre HID-Reports)
- Abfangen der Tastatur per CGEventTap (mit Bedienungshilfen-Freigabe), sonst Fallback ohne Systemkürzel
- Absolute Maus inkl. Rechts-/Mittelklick und Scrollen
- Toolbar: Tastatur abfangen/freigeben, Strg+Alt+Entf, Trennen
- Passwort im Schlüsselbund

## Bauen

```bash
brew install xcodegen
xcodegen generate          # erzeugt NanoKVMClient.xcodeproj aus project.yml
open NanoKVMClient.xcodeproj
```

Einmalig die Signatur einrichten: `scripts/setup-signing.sh` liest die Team-ID aus dem
„Apple Development“-Zertifikat im Schlüsselbund (oder `scripts/setup-signing.sh <TEAM_ID>`) und schreibt
sie nach `Config/Local.xcconfig` (nicht eingecheckt). Nicht im generierten Projekt in Xcode ändern –
das überschreibt der nächste `xcodegen generate`. Eine **stabile Signatur ist wichtig**: Mit
„Sign to Run Locally“ ändert sich die Signatur bei jedem Build, und macOS vergisst die
Bedienungshilfen-Freigabe. Für den Simulator ist kein Team nötig.

Von der Kommandozeile bzw. aus VSCode:

```bash
xcodegen generate
xcodebuild -project NanoKVMClient.xcodeproj -scheme NanoKVM -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/NanoKVM.app
```

Für VSCode: Extension **Swift** (swiftlang) für Sprachunterstützung, **SweetPad** zum Bauen und
Starten von Xcode-Projekten. Für saubere Autovervollständigung `xcode-build-server` einrichten
(`brew install xcode-build-server`, dann `xcode-build-server config -project NanoKVMClient.xcodeproj -scheme NanoKVM`).

## Bedienung

- Ins Bild klicken → Tastatur wird abgefangen. **⌃⌥⎋** (Ctrl+Option+Escape) gibt sie frei.
- Beim ersten Mal fragt macOS nach der Bedienungshilfen-Freigabe
  (Systemeinstellungen → Datenschutz & Sicherheit → Bedienungshilfen). Danach die App neu starten.
- Wechselt die App in den Hintergrund (Klick in ein anderes Fenster), endet das Abfangen automatisch
  und alle Tasten werden am Zielrechner losgelassen.

## Text und Passwörter senden

Knopf *Text/Passwort* (Mac: Toolbar; iPhone/iPad: Tastenleiste oder Menü *Weitere Tasten*):
Text verdeckt eingeben (iPhone/iPad: Autofill aus der Passwörter-App), Layout des Zielrechners
wählen, optional *Danach Enter drücken* – dann tippt der NanoKVM ihn Zeichen für Zeichen
(`/api/hid/paste`). Der Server überspringt Zeichen, die er im Layout nicht kennt, ohne Fehler –
deshalb prüft die App vorher und sperrt *Senden*, solange etwas nicht tippbar ist. Tottasten
(z. B. ^ ´ bei Deutsch) lösen eine Warnung aus. Nichts davon wird gespeichert. Ohne HTTPS geht
das Passwort unverschlüsselt durchs LAN.

## iPad und iPhone

Bauen: Schema **NanoKVM-iOS** in Xcode, oder von der Kommandozeile.

Simulator:

```bash
xcodebuild -project NanoKVMClient.xcodeproj -scheme NanoKVM-iOS \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build build
xcrun simctl install booted build/Build/Products/Debug-iphonesimulator/NanoKVM.app
```

Gerät (Signatur eingerichtet, siehe oben; Entwicklermodus am Gerät an unter
Einstellungen → Datenschutz & Sicherheit → Entwicklermodus):

```bash
xcrun devicectl list devices                     # Geräte-ID ermitteln
xcodebuild -project NanoKVMClient.xcodeproj -scheme NanoKVM-iOS \
  -destination 'id=<GERÄTE-ID>' -derivedDataPath build \
  -allowProvisioningUpdates -allowProvisioningDeviceRegistration build
xcrun devicectl device install app --device <GERÄTE-ID> build/Build/Products/Debug-iphoneos/NanoKVM.app
```

`-allowProvisioningDeviceRegistration` meldet ein neues Gerät beim Team an und nimmt es ins
Provisioning-Profil auf. Ohne das schlägt die Installation fehl („This provisioning profile cannot be
installed on this device“). Immer die Version aus `Debug-iphoneos` installieren – die aus
`Debug-iphonesimulator` läuft nur im Simulator („Mismatched platform“).

- **Finger:** Tippen = Linksklick, Ziehen = Zeiger bewegen, Halten und Ziehen = Ziehen mit
  linker Taste, zwei Finger tippen = Rechtsklick, zwei Finger ziehen = Scrollen.
- **Zoom:** Zwei Finger spreizen/zusammenziehen (oder Trackpad-Pinch) zoomt bis 5×, danach
  verschiebt Ziehen mit zwei Fingern den Ausschnitt. Ob eine Zwei-Finger-Geste zoomt oder scrollt,
  entscheidet der Anfang: erst Abstand ändern = Zoom, erst gemeinsam bewegen = Scrollen am
  Zielrechner. Kommt Finger oder Zeiger an den Rand, wandert der Ausschnitt mit. Unten rechts
  zeigt eine Plakette den Faktor, Antippen passt das Bild wieder ein.
- **Trackpad/Maus:** Zeiger, Links-/Rechts-/Mittelklick und Scrollen direkt; der lokale Zeiger
  wird über dem Bild ausgeblendet.
- **Hardware-Tastatur:** wird immer weitergeleitet. iPadOS behält einige Kürzel selbst
  (⌘⇥, ⌘Leertaste, ⌘H, Globus-Kürzel); dafür gibt es das Menü *Sondertasten*.
- **Tastenleiste** (unten, ein-/ausblendbar): Esc, Tab, Pfeile, Modifier und Kürzel je nach
  *Zielsystem* (Umschalter PC/Apple ganz links in der Leiste): Windows/Linux z. B. Alt+Tab, Win+D, Task-Manager, Strg+Alt+Entf;
  macOS z. B. ⌘⇥, ⌘C, ⌘V, ⇧⌘4, Spotlight, Mission Control. Alt+Tab bzw. ⌘⇥ mehrmals tippen schaltet weiter,
  der Modifier wird erst nach 1 s losgelassen. Modifier-Tasten rasten ein: 1× = für die nächste
  Taste oder den nächsten Klick, 2× = fest (Schloss), 3× = aus. Wirkt auch mit der
  Hardware-Tastatur und der Maus (z. B. ⌘ einrasten + Klick).
- **Bildschirmtastatur:** Tippt über `/api/hid/paste`. Dafür muss unter *Einstellungen* das
  Layout des Zielrechners stimmen (Deutsch/Englisch/Französisch).

## Bekannte Punkte / nächste Schritte

- [ ] Kompilieren und am Gerät testen (Login, Video, Tasten, Maus)
- [ ] ISO-Tastatur: `MacKeyTranslator.swapISOKeys` prüfen (^ und < auf deutscher Tastatur)
- [ ] Mapping-Optionen: ⌘ → Strg für Windows/Linux-Ziele, Scrollrichtung
- [ ] F-Tasten: Ohne „F1, F2 usw. als Standard-Funktionstasten verwenden“ schickt macOS bei F1–F12
      Medien-Ereignisse statt Tasten – entweder Hinweis oder NX_SYSDEFINED-Events abfangen
- [ ] Text einfügen über `POST /api/hid/paste` (`{content, langue}`)
- [ ] Automatischer Reconnect (Video und WebSocket)
- [ ] H.264 mit VideoToolbox (`/api/stream/h264/direct` oder WebRTC über `/api/stream/h264`)
- [ ] Mehrere Geräte verwalten, Bonjour-Suche
- [ ] Menü-Befehle, Vollbild, lokalen Mauszeiger über dem Bild ausblenden
- [ ] Virtuelle Medien (ISO mounten), ATX-Power/Reset über die REST-API
