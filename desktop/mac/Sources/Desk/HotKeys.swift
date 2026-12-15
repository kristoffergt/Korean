import AppKit
import Carbon.HIToolbox

/// Desk's two shortcuts from anywhere: Control-Option-C shows or hides the
/// calendar, Control-Option-N the sticky notes. Carbon's hot keys need no
/// permission (unlike watching every key press).
@MainActor
enum HotKeys {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var installed = false

    static func register(_ id: UInt32, keyCode: Int, _ action: @escaping () -> Void) {
        install()
        actions[id] = action
        var ref: EventHotKeyRef?
        let hid = EventHotKeyID(signature: OSType(0x4445534B) /* DESK */, id: id)
        let err = RegisterEventHotKey(UInt32(keyCode), UInt32(controlKey | optionKey), hid, GetApplicationEventTarget(), 0, &ref)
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
