import AppKit
import ServiceManagement

/// "Open at login" (on unless switched off): Desk as the Mac's login item
/// (SMAppService.mainApp). Run from outside /Applications (a download, a
/// build folder), Desk offers once to move itself there first; refused or
/// failed, it registers from where it is. A test copy (bundle id ending in
/// .test) never registers and never offers the move.
@MainActor
enum LoginItem {
    static var isTestCopy: Bool { Bundle.main.bundleIdentifier?.hasSuffix(".test") == true }

    static var statusName: String {
        switch SMAppService.mainApp.status {
        case .enabled: "on"
        case .notRegistered: "off"
        case .requiresApproval: "waiting for approval in System Settings"
        case .notFound: "not found"
        @unknown default: "unknown"
        }
    }

    /// What the menu's checkmark shows.
    static var isOn: Bool {
        if isTestCopy { return Prefs.openAtLogin }
        let s = SMAppService.mainApp.status
        return s == .enabled || s == .requiresApproval
    }

    /// At launch: the move offer (true when this copy is about to quit for
    /// the moved one), then the login item as the switch says.
    static func launch() -> Bool {
        if isTestCopy { Log.write("login item: test copy, left alone"); return false }
        if Prefs.openAtLogin && offerMove() { return true }
        apply(Prefs.openAtLogin, reason: "launch")
        return false
    }

    static func apply(_ on: Bool, reason: String) {
        if isTestCopy { return }
        let service = SMAppService.mainApp
        let before = statusName
        do {
            if on, service.status != .enabled {
                try service.register()
            } else if !on, service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            Log.write("login item: \(on ? "register" : "unregister") failed (\(reason)): \(error.localizedDescription)")
        }
        let after = statusName
        if before != after || reason != "launch" {
            Log.write("login item: \(before) -> \(after) (\(reason), from \(Bundle.main.bundleURL.path))")
        }
    }

    /// Once: outside /Applications, ask to move there. Moved, the copy in
    /// /Applications opens and this one quits.
    private static func offerMove() -> Bool {
        let here = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let apps = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard !here.path.hasPrefix(apps.path + "/"), !Prefs.moveOffered else { return false }
        Prefs.moveOffered = true
        let a = NSAlert()
        a.messageText = L("Move Desk to Applications?")
        a.informativeText = L("Desk opens at login from the Applications folder.")
        a.addButton(withTitle: L("Move to Applications"))
        a.addButton(withTitle: L("Not now"))
        NSApp.activate()
        guard a.runModal() == .alertFirstButtonReturn else {
            Log.write("login item: move to Applications declined (\(here.path))")
            return false
        }
        let dest = apps.appendingPathComponent(here.lastPathComponent)
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: dest.path) { try fm.trashItem(at: dest, resultingItemURL: nil) }
            try fm.copyItem(at: here, to: dest)
        } catch {
            Log.write("login item: move to Applications failed: \(error.localizedDescription)")
            return false
        }
        Log.write("login item: moved to \(dest.path), opening it")
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: dest, configuration: cfg) { _, error in
            DispatchQueue.main.async {
                if let error {
                    Log.write("login item: the moved copy did not open: \(error.localizedDescription)")
                    apply(Prefs.openAtLogin, reason: "launch")
                } else {
                    // A download or a build folder: the old copy goes to the Bin.
                    try? FileManager.default.trashItem(at: here, resultingItemURL: nil)
                    NSApp.terminate(nil)
                }
            }
        }
        return true
    }
}

extension Prefs {
    /// "Open at login": on unless switched off.
    static var openAtLogin: Bool {
        get { d.object(forKey: "openAtLogin") as? Bool ?? true }
        set { d.set(newValue, forKey: "openAtLogin") }
    }
    /// The move to /Applications has been offered (once).
    static var moveOffered: Bool {
        get { d.bool(forKey: "moveOffered") }
        set { d.set(newValue, forKey: "moveOffered") }
    }
}
