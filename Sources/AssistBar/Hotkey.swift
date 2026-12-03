import AppKit
import Carbon

/// A global shortcut: Carbon key code + modifier mask, plus the key's label for display.
struct HotkeyCombo: Equatable {
    var keyCode: Int
    var modifiers: Int
    var label: String

    static let `default` = HotkeyCombo(keyCode: kVK_Space, modifiers: optionKey, label: "Space")
    static let escape = HotkeyCombo(keyCode: kVK_Escape, modifiers: 0, label: "Esc")

    private static let keyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    var name: String {
        (modifiers & controlKey != 0 ? "⌃" : "") + (modifiers & optionKey != 0 ? "⌥" : "")
            + (modifiers & shiftKey != 0 ? "⇧" : "") + (modifiers & cmdKey != 0 ? "⌘" : "") + label
    }

    /// From a key press. Needs ⌘, ⌃ or ⌥ so a plain letter (or ⇧ + letter) can't become a global hotkey.
    init?(event: NSEvent) {
        let f = event.modifierFlags
        var m = 0
        if f.contains(.command) { m |= cmdKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.control) { m |= controlKey }
        guard m != 0 else { return nil }
        if f.contains(.shift) { m |= shiftKey }
        keyCode = Int(event.keyCode)
        modifiers = m
        label = Self.keyNames[keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "?"
    }

    init(keyCode: Int, modifiers: Int, label: String) { (self.keyCode, self.modifiers, self.label) = (keyCode, modifiers, label) }

    private static let key = "hotkeyCombo"
    static func stored() -> HotkeyCombo {
        guard let d = UserDefaults.standard.dictionary(forKey: key), let c = d["code"] as? Int, let m = d["mods"] as? Int,
              let l = d["label"] as? String else { return .default }
        return HotkeyCombo(keyCode: c, modifiers: m, label: l)
    }
    func store() { UserDefaults.standard.set(["code": keyCode, "mods": modifiers, "label": label], forKey: Self.key) }
}

final class Hotkey {
    var onPress: () -> Void = {}
    private var ref: EventHotKeyRef?
    private let id: UInt32

    init(id: UInt32 = 1) {
        self.id = id
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            let me = Unmanaged<Hotkey>.fromOpaque(userData!).takeUnretainedValue()
            var pressed = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &pressed)
            guard pressed.id == me.id else { return OSStatus(eventNotHandledErr) }  // several Hotkeys share one event target
            me.onPress()
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    /// Returns false when the combo is taken by another app.
    @discardableResult
    func register(_ p: HotkeyCombo) -> Bool {
        unregister()
        let hk = EventHotKeyID(signature: 0x48415642, id: id)  // 'HAVB'
        return RegisterEventHotKey(UInt32(p.keyCode), UInt32(p.modifiers), hk, GetApplicationEventTarget(), 0, &ref) == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}
