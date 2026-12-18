import AppKit
import Carbon.HIToolbox

/// Desk's shortcuts from anywhere: Control-Shift-Command-D hides or shows
/// everything, -C the calendar, -N the sticky notes, -S shows the desktop
/// (that one can be turned off and changed in Desk's settings). Carbon's hot
/// keys need no permission (unlike watching every key press). Not
/// Control-Option: that is VoiceOver's modifier (VO-N opens its
/// Notifications menu, and VO-Command-C/-D/-H are its find commands), and a
/// hot key would take those keys from VoiceOver users.
@MainActor
enum HotKeys {
    nonisolated struct Combo: Equatable, Sendable { var keyCode: Int; var mods: UInt32 }

    private static var actions: [UInt32: () -> Void] = [:]
    private static var refs: [UInt32: EventHotKeyRef] = [:]
    private static var combos: [UInt32: Combo] = [:]
    private static var installed = false
    /// Desk's own fixed modifiers (Carbon form) and the menu's labels for them.
    nonisolated static let deskMods = UInt32(controlKey | shiftKey | cmdKey)
    static let menuModifiers: NSEvent.ModifierFlags = [.control, .shift, .command]

    /// Registers (or moves) a hot key. False when macOS refused it (another
    /// app holds it); the failure is logged.
    @discardableResult
    static func register(_ id: UInt32, keyCode: Int, mods: UInt32 = deskMods, _ action: @escaping () -> Void) -> Bool {
        install()
        unregister(id)
        actions[id] = action
        combos[id] = Combo(keyCode: keyCode, mods: mods)
        var ref: EventHotKeyRef?
        let hid = EventHotKeyID(signature: OSType(0x4445534B) /* DESK */, id: id)
        let err = RegisterEventHotKey(UInt32(keyCode), mods, hid, GetApplicationEventTarget(), 0, &ref)
        if err != noErr || ref == nil {
            Log.write("hotkey \(id): \(label(Combo(keyCode: keyCode, mods: mods))) not registered (\(err))")
            return false
        }
        refs[id] = ref
        return true
    }

    static func unregister(_ id: UInt32) {
        if let r = refs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
        actions[id] = nil
        combos[id] = nil
    }

    /// While the settings window records a new shortcut, Desk's own keys let
    /// the presses through to it; then they come back as they were.
    private static var paused: [UInt32: (Combo, () -> Void)] = [:]
    static func pauseAll() {
        for (id, c) in combos { if let a = actions[id] { paused[id] = (c, a) } }
        for id in Array(combos.keys) { unregister(id) }
    }
    static func resumeAll() {
        let p = paused
        paused = [:]
        for (id, (c, a)) in p { register(id, keyCode: c.keyCode, mods: c.mods, a) }
    }

    /// Whether a combination is free: not one of Desk's other keys, not one
    /// of macOS's own shortcuts (System Settings > Keyboard > Shortcuts), and
    /// accepted by a trial registration.
    static func isFree(_ c: Combo, except id: UInt32) -> Bool {
        if combos.contains(where: { $0.key != id && $0.value == c }) { return false }
        if paused.contains(where: { $0.key != id && $0.value.0 == c }) { return false }
        if systemHolds(c) { return false }
        var ref: EventHotKeyRef?
        let hid = EventHotKeyID(signature: OSType(0x4445534B), id: 99)
        let err = RegisterEventHotKey(UInt32(c.keyCode), c.mods, hid, GetApplicationEventTarget(), 0, &ref)
        if let ref { UnregisterEventHotKey(ref) }
        return err == noErr
    }

    private static func systemHolds(_ c: Combo) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let arr = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        for k in arr {
            guard (k[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = k[kHISymbolicHotKeyCode as String] as? Int,
                  let mods = k[kHISymbolicHotKeyModifiers as String] as? Int else { continue }
            let relevant = UInt32(controlKey | shiftKey | cmdKey | optionKey)
            if code == c.keyCode && UInt32(mods) & relevant == c.mods & relevant { return true }
        }
        return false
    }

    /// Carbon modifiers from a key press's flags.
    static func carbonMods(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        if f.contains(.command) { m |= UInt32(cmdKey) }
        return m
    }

    static func menuFlags(_ mods: UInt32) -> NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if mods & UInt32(controlKey) != 0 { f.insert(.control) }
        if mods & UInt32(optionKey) != 0 { f.insert(.option) }
        if mods & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if mods & UInt32(cmdKey) != 0 { f.insert(.command) }
        return f
    }

    /// A shortcut must hold Command, Control or Option (Shift alone would
    /// take a capital letter from every text field).
    static func usable(_ mods: UInt32) -> Bool {
        mods & UInt32(controlKey | optionKey | cmdKey) != 0
    }

    private static let named: [Int: (glyph: String, menu: String)] = [
        kVK_Return: ("\u{21A9}", "\r"), kVK_Tab: ("\u{21E5}", "\t"), kVK_Space: ("Space", " "),
        kVK_Delete: ("\u{232B}", "\u{8}"), kVK_ForwardDelete: ("\u{2326}", "\u{7F}"),
        kVK_LeftArrow: ("\u{2190}", "\u{F702}"), kVK_RightArrow: ("\u{2192}", "\u{F703}"),
        kVK_UpArrow: ("\u{2191}", "\u{F700}"), kVK_DownArrow: ("\u{2193}", "\u{F701}"),
        kVK_Home: ("\u{2196}", "\u{F729}"), kVK_End: ("\u{2198}", "\u{F72B}"),
        kVK_PageUp: ("\u{21DE}", "\u{F72C}"), kVK_PageDown: ("\u{21DF}", "\u{F72D}"),
        kVK_F1: ("F1", "\u{F704}"), kVK_F2: ("F2", "\u{F705}"), kVK_F3: ("F3", "\u{F706}"), kVK_F4: ("F4", "\u{F707}"),
        kVK_F5: ("F5", "\u{F708}"), kVK_F6: ("F6", "\u{F709}"), kVK_F7: ("F7", "\u{F70A}"), kVK_F8: ("F8", "\u{F70B}"),
        kVK_F9: ("F9", "\u{F70C}"), kVK_F10: ("F10", "\u{F70D}"), kVK_F11: ("F11", "\u{F70E}"), kVK_F12: ("F12", "\u{F70F}"),
    ]

    /// The key's own character on this keyboard layout ("s" for kVK_ANSI_S on
    /// a US layout, "o" on Dvorak), lower case.
    static func character(_ keyCode: Int) -> String {
        if let n = named[keyCode] { return n.menu }
        guard let src = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(src, kTISPropertyUnicodeKeyLayoutData) else { return "" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var dead: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var len = 0
        let err = data.withUnsafeBytes { raw -> OSStatus in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return -1 }
            return UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, chars.count, &len, &chars)
        }
        guard err == noErr, len > 0 else { return "" }
        return String(utf16CodeUnits: chars, count: len).lowercased()
    }

    /// The key equivalent a menu item shows for a combination.
    static func menuKey(_ c: Combo) -> String { character(c.keyCode) }

    /// "⌃⇧⌘S", as macOS writes shortcuts.
    static func label(_ c: Combo) -> String {
        var s = ""
        if c.mods & UInt32(controlKey) != 0 { s += "\u{2303}" }
        if c.mods & UInt32(optionKey) != 0 { s += "\u{2325}" }
        if c.mods & UInt32(shiftKey) != 0 { s += "\u{21E7}" }
        if c.mods & UInt32(cmdKey) != 0 { s += "\u{2318}" }
        if let n = named[c.keyCode] { return s + n.glyph }
        let ch = character(c.keyCode)
        return s + (ch.isEmpty ? "#\(c.keyCode)" : ch.uppercased())
    }

    private static func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hid = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hid)
            let id = hid.id
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKeys.actions[id]?() } }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
