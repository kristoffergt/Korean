import AppKit
import Carbon.HIToolbox

/// Desk's shortcuts from anywhere: Control-Shift-Command-D hides or shows
/// everything, -C the calendar, -N the sticky notes. Carbon's hot keys need
/// no permission (unlike watching every key press). Not Control-Option:
/// that is VoiceOver's modifier (VO-N opens its Notifications menu, and
/// VO-Command-C/-D/-H are its find commands), and a hot key would take
/// those keys from VoiceOver users.
@MainActor
enum HotKeys {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var installed = false
    /// The menu's labels for the same keys.
    static let menuModifiers: NSEvent.ModifierFlags = [.control, .shift, .command]

    static func register(_ id: UInt32, keyCode: Int, _ action: @escaping () -> Void) {
        install()
        actions[id] = action
        var ref: EventHotKeyRef?
        let hid = EventHotKeyID(signature: OSType(0x4445534B) /* DESK */, id: id)
        let err = RegisterEventHotKey(UInt32(keyCode), UInt32(controlKey | shiftKey | cmdKey), hid, GetApplicationEventTarget(), 0, &ref)
        if err != noErr { Log.write("hotkey \(id): not registered (\(err))") }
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
