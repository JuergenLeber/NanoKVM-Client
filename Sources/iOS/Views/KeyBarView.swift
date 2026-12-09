import SwiftUI

/// Operating system of the target – determines the key bar's labels and shortcuts.
enum TargetOS: String, CaseIterable, Identifiable {
    case windows, macOS

    static let defaultsKey = "targetOS"

    var id: String { rawValue }
    var title: String { self == .windows ? "Windows / Linux" : "macOS" }

    struct Shortcut: Identifiable {
        let title: String
        let modifiers: UInt8
        let key: UInt8
        /// Keep the modifier held briefly so repeated taps cycle on (app switcher).
        var holds = false
        var id: String { title }
    }

    /// Shortcuts that iPadOS keeps for itself or that are often needed without a hardware keyboard.
    var shortcuts: [Shortcut] {
        switch self {
        case .windows:
            return [
                Shortcut(title: "Alt+Tab", modifiers: HIDModifier.leftAlt, key: HIDUsage.tab, holds: true),
                Shortcut(title: "Win+D", modifiers: HIDModifier.leftGUI, key: HIDUsage.letterD),
                Shortcut(title: "Alt+F4", modifiers: HIDModifier.leftAlt, key: HIDUsage.f4),
                Shortcut(title: String(localized: "Task Manager"), modifiers: HIDModifier.leftCtrl | HIDModifier.leftShift, key: HIDUsage.escape),
                Shortcut(title: String(localized: "Ctrl+Alt+Del"), modifiers: HIDModifier.leftCtrl | HIDModifier.leftAlt, key: HIDUsage.delete)
            ]
        case .macOS:
            return [
                Shortcut(title: "⌘⇥", modifiers: HIDModifier.leftGUI, key: HIDUsage.tab, holds: true),
                Shortcut(title: "⌘C", modifiers: HIDModifier.leftGUI, key: HIDUsage.letterC),
                Shortcut(title: "⌘V", modifiers: HIDModifier.leftGUI, key: HIDUsage.letterV),
                Shortcut(title: "⇧⌘4", modifiers: HIDModifier.leftGUI | HIDModifier.leftShift, key: HIDUsage.digit4),
                Shortcut(title: "Spotlight", modifiers: HIDModifier.leftGUI, key: HIDUsage.space),
                Shortcut(title: "Mission Control", modifiers: HIDModifier.leftCtrl, key: HIDUsage.up),
                Shortcut(title: "⌘Q", modifiers: HIDModifier.leftGUI, key: HIDUsage.letterQ),
                Shortcut(title: String(localized: "Force Quit"), modifiers: HIDModifier.leftGUI | HIDModifier.leftAlt, key: HIDUsage.escape),
                Shortcut(title: String(localized: "Lock Screen"), modifiers: HIDModifier.leftCtrl | HIDModifier.leftGUI, key: HIDUsage.letterQ)
            ]
        }
    }

    var modifierKeys: [(title: String, bit: UInt8)] {
        switch self {
        case .windows:
            return [(String(localized: "Ctrl"), HIDModifier.leftCtrl), ("⇧", HIDModifier.leftShift),
                    ("Alt", HIDModifier.leftAlt), ("Win", HIDModifier.leftGUI)]
        case .macOS:
            return [("⌃", HIDModifier.leftCtrl), ("⇧", HIDModifier.leftShift),
                    ("⌥", HIDModifier.leftAlt), ("⌘", HIDModifier.leftGUI)]
        }
    }
}

/// Bar at the bottom: Esc/Tab, latching modifiers, arrow keys and shortcuts.
///
/// Modifiers: tap once = applies to the next key or click, twice = locked, three times = off.
/// This also covers combos without a button (e.g. ⇧ locked + Alt+Tab = cycle backwards) and
/// Ctrl/⌘+click.
struct KeyBarView: View {
    let remote: RemoteController
    @Binding var targetOS: TargetOS
    var onSendText: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                targetOSSwitch

                Button(action: onSendText) {
                    Label("Text/Password", systemImage: "key.horizontal").keyCap()
                }
                .buttonStyle(KeyCapStyle(state: nil))

                separator

                key("Esc") { remote.tap(HIDUsage.escape) }
                key("Tab") { remote.tap(HIDUsage.tab) }

                separator

                ForEach(targetOS.modifierKeys, id: \.bit) { modifier in
                    modifierKey(modifier.title, bit: modifier.bit)
                }

                separator

                key("←") { remote.tap(HIDUsage.left) }
                key("↑") { remote.tap(HIDUsage.up) }
                key("↓") { remote.tap(HIDUsage.down) }
                key("→") { remote.tap(HIDUsage.right) }

                separator

                ForEach(targetOS.shortcuts) { shortcut in
                    key(shortcut.title) {
                        if shortcut.holds {
                            remote.holdCombo(modifiers: shortcut.modifiers, key: shortcut.key)
                        } else {
                            remote.sendCombo(modifiers: shortcut.modifiers, key: shortcut.key)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .background(.bar)
    }

    /// Windows/Linux ↔ macOS switch – determines modifier labels and shortcuts.
    private var targetOSSwitch: some View {
        Picker("Target system", selection: $targetOS) {
            Image(systemName: "pc").tag(TargetOS.windows)
                .accessibilityLabel("Windows / Linux")
            Image(systemName: "apple.logo").tag(TargetOS.macOS)
                .accessibilityLabel("macOS")
        }
        .pickerStyle(.segmented)
        .fixedSize()
        .onChange(of: targetOS) { remote.releaseAll() }   // latched modifiers belong to the old system
    }

    private var separator: some View {
        Divider().frame(height: 24)
    }

    private func key(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).keyCap()
        }
        .buttonStyle(KeyCapStyle(state: nil))
    }

    private func modifierKey(_ title: String, bit: UInt8) -> some View {
        let state = remote.latches[bit]
        return Button {
            remote.cycleLatch(bit)
        } label: {
            HStack(spacing: 3) {
                Text(title)
                if state == .locked { Image(systemName: "lock.fill").imageScale(.small) }
            }
            .keyCap()
        }
        .buttonStyle(KeyCapStyle(state: state))
        .accessibilityValue(state == nil ? String(localized: "off") : state == .once ? String(localized: "once") : String(localized: "locked"))
    }
}

private extension View {
    func keyCap() -> some View {
        font(.callout.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 36)
    }
}

private struct KeyCapStyle: ButtonStyle {
    let state: RemoteController.ModifierLatch?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(state == .locked ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
            .background(background(pressed: configuration.isPressed),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func background(pressed: Bool) -> AnyShapeStyle {
        switch state {
        case .locked: return AnyShapeStyle(Color.accentColor)
        case .once: return AnyShapeStyle(Color.accentColor.opacity(0.35))
        case nil: return AnyShapeStyle(pressed ? Color.secondary.opacity(0.4) : Color.secondary.opacity(0.18))
        }
    }
}
