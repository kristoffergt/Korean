import AppKit
import Carbon.HIToolbox

/// The first-run window: sign in, and the switches with the recommended ones
/// on. Shown once, the first time Desk opens (Prefs.setupDone); "Settings..." in
/// the menu brings it back. Nothing asks macOS for a permission until
/// Continue: then Snap files to dates runs its first Finder read (macOS asks
/// to let Desk control Finder) and Mac calendars opens the chooser (whose
/// own step asks for the calendars). Closing the window keeps the settings
/// as they are.
@MainActor
final class SetupPanel: NSObject, NSWindowDelegate {
    struct Choice {
        var calendar: Bool; var notes: Bool; var files: Bool; var macCalendars: Bool; var login: Bool
        var desktopKeyOn = Prefs.showDesktopKeyOn
        var desktopKey = Prefs.showDesktopKey
    }

    private static var open: SetupPanel?
    let panel: NSPanel
    private let onSignIn: () -> Void
    private let onContinue: (Choice) -> Void
    private let signInButton = NSButton(title: L("Sign in"), target: nil, action: nil)
    private let signedInLabel = NSTextField(labelWithString: L("Signed in"))
    private let calendarSwitch = NSSwitch()
    private let notesSwitch = NSSwitch()
    private let filesSwitch = NSSwitch()
    private let macSwitch = NSSwitch()
    private let loginSwitch = NSSwitch()
    /// The Show desktop shortcut: a switch, and a button that shows the keys
    /// and records new ones when pressed.
    private let keySwitch = NSSwitch()
    private let keyButton = NSButton(title: "", target: nil, action: nil)
    private let keyNote = NSTextField(wrappingLabelWithString: L("This shortcut is taken. Try another."))
    private var desktopKey = Prefs.showDesktopKey
    private var recorder: Any?

    static var isOpen: Bool { open != nil }
    /// Live preview (his ask, 18 Dec: "can it show a preview of what would
    /// happen? Like when I click to not show the calendar on desktop?"): the
    /// calendar and notes switches show their effect at once; closing
    /// without Save puts back what was there.
    static var onPreview: ((_ calendar: Bool, _ notes: Bool) -> Void)?
    static var onRevert: (() -> Void)?
    private var saved = false

    /// first: the recommended switches; later: what is on now.
    static func show(first: Bool, signedIn: Bool, onSignIn: @escaping () -> Void, onContinue: @escaping (Choice) -> Void) {
        if let o = open { NSApp.activate(); o.panel.makeKeyAndOrderFront(nil); o.setSignedIn(signedIn); return }
        let choice = first
            ? Choice(calendar: true, notes: true, files: true, macCalendars: false, login: true)
            : Choice(calendar: Prefs.calendarOn, notes: Prefs.notesOn, files: Prefs.filesOn, macCalendars: !Prefs.macCalendarIds.isEmpty, login: LoginItem.isOn)
        let p = SetupPanel(choice: choice, first: first, onSignIn: onSignIn, onContinue: onContinue)
        open = p
        p.setSignedIn(signedIn)
        p.clearDesktop()
        p.placeBesideDesktop()
        NSApp.activate()
        p.panel.makeKeyAndOrderFront(nil)
        Log.write("setup: shown (\(first ? "first run" : "from the menu"))")
    }

    /// The other apps' windows go while setup is open, so the whole desktop
    /// shows behind it (his ask, 17 Dec: "it shows the whole home screen").
    private func clearDesktop() { DesktopReveal.begin("settings") }
    private func restoreApps() { DesktopReveal.end("settings") }

    /// Off to the left of the screen, so the calendar and the icons (which
    /// Finder lines up from the right) stay in view while the switches change.
    private func placeBesideDesktop() {
        guard let screen = NSScreen.main else { panel.center(); return }
        let area = screen.visibleFrame
        let size = panel.frame.size
        let x = area.minX + min(64, max(16, (area.width - size.width) / 2))
        let y = area.minY + (area.height - size.height) / 2
        panel.setFrameOrigin(NSPoint(x: x, y: max(area.minY, y)))
    }

    /// Testing (-snapshotDir): the settings window's content drawn to files
    /// without showing it (showing it would move the other apps' windows
    /// aside): as it opens, and with the shortcut button recording and the
    /// taken note showing.
    static func drawForTest(to dir: String) {
        let p = SetupPanel(choice: Choice(calendar: Prefs.calendarOn, notes: Prefs.notesOn, files: Prefs.filesOn, macCalendars: false, login: false),
                           first: false, onSignIn: {}, onContinue: { _ in })
        func draw(_ name: String) {
            guard let v = p.panel.contentView else { return }
            v.layoutSubtreeIfNeeded()
            v.setFrameSize(v.fittingSize)
            v.layoutSubtreeIfNeeded()
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
        draw("desk-settings.png")
        p.keyButton.title = L("Type the new shortcut")
        p.keyNote.isHidden = false
        draw("desk-settings-recording.png")
        p.panel.delegate = nil
    }

    /// The page said who is signed in: the button becomes "Signed in".
    static func signedInChanged(_ s: Bool) { open?.setSignedIn(s) }

    /// The first run says "Set up Desk" and Continue; later (the menu's
    /// Settings..., the calendar's cog) the same switches are Desk's settings.
    static func title(first: Bool) -> String { first ? L("Set up Desk") : L("Desk settings") }

    private init(choice: Choice, first: Bool, onSignIn: @escaping () -> Void, onContinue: @escaping (Choice) -> Void) {
        self.onSignIn = onSignIn
        self.onContinue = onContinue
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 440),
                        styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.title = Self.title(first: first)
        panel.delegate = self

        let heading = NSTextField(labelWithString: Self.title(first: first))
        heading.font = .boldSystemFont(ofSize: 17)

        signInButton.target = self
        signInButton.action = #selector(signInPressed)
        signInButton.bezelStyle = .rounded
        signedInLabel.textColor = .systemGreen
        signedInLabel.font = .systemFont(ofSize: 13, weight: .medium)
        let account = NSStackView(views: [signInButton, signedInLabel])
        account.spacing = 10

        calendarSwitch.target = self
        calendarSwitch.action = #selector(previewChanged)
        notesSwitch.target = self
        notesSwitch.action = #selector(previewChanged)
        calendarSwitch.state = choice.calendar ? .on : .off
        notesSwitch.state = choice.notes ? .on : .off
        filesSwitch.state = choice.files ? .on : .off
        macSwitch.state = choice.macCalendars ? .on : .off
        loginSwitch.state = choice.login ? .on : .off
        keySwitch.state = choice.desktopKeyOn ? .on : .off
        keySwitch.target = self
        keySwitch.action = #selector(keySwitchChanged)
        desktopKey = choice.desktopKey
        keyButton.bezelStyle = .rounded
        keyButton.target = self
        keyButton.action = #selector(keyButtonPressed)
        keyButton.title = HotKeys.label(desktopKey)
        keyButton.setAccessibilityLabel(L("Show desktop shortcut"))
        keyNote.font = .systemFont(ofSize: 11)
        keyNote.textColor = .systemRed
        keyNote.isHidden = !(choice.desktopKeyOn && Prefs.showDesktopKeyTaken)
        keyButton.isHidden = !choice.desktopKeyOn

        let rows = [
            Self.row(L("Show calendar on desktop"), L("This month's dates under your desktop icons."), calendarSwitch),
            Self.row(L("Show sticky notes"), L("Notes on the desktop, saved to your account."), notesSwitch),
            Self.row(L("Snap files to dates"), L("Allow Desk to control your Finder when prompted."), filesSwitch),
            Self.row(L("Mac calendars"), L("Sync Apple's Calendar app with the site and your desktop calendar. Allow Desk full access to your calendars when prompted."), macSwitch),
            Self.row(L("Open at login"), L("Desk starts when you log in to this Mac."), loginSwitch),
            Self.row(L("Show desktop shortcut"), L("Moves your windows aside and back again."), keySwitch, extra: keyLine()),
        ]

        let cont = NSButton(title: first ? L("Continue") : L("Save"), target: self, action: #selector(continuePressed))
        cont.keyEquivalent = "\r"
        cont.bezelColor = .systemGreen
        let buttons = NSStackView(views: [NSView(), cont])

        let stack = NSStackView(views: [heading, account] + rows + [buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.setCustomSpacing(18, after: account)
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        var cons = [
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            buttons.widthAnchor.constraint(equalToConstant: 380),
        ]
        cons += rows.map { $0.widthAnchor.constraint(equalToConstant: 380) }
        NSLayoutConstraint.activate(cons)
        panel.contentView = content
        panel.initialFirstResponder = cont
    }

    /// A switch row: the name, a one-line hint under it, the switch on the right.
    private static func row(_ title: String, _ hint: String, _ sw: NSSwitch, extra: NSView? = nil) -> NSView {
        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 13, weight: .medium)
        let h = NSTextField(wrappingLabelWithString: hint)
        h.font = .systemFont(ofSize: 11)
        h.textColor = .secondaryLabelColor
        h.preferredMaxLayoutWidth = 310
        sw.setAccessibilityLabel(title)
        let words = NSStackView(views: [t, h] + (extra.map { [$0] } ?? []))
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 2
        let row = NSStackView(views: [words, NSView(), sw])
        row.alignment = .centerY
        h.widthAnchor.constraint(equalToConstant: 310).isActive = true
        return row
    }

    /// The keys' button under the hint, and the note under the button.
    private func keyLine() -> NSView {
        keyNote.preferredMaxLayoutWidth = 310
        let line = NSStackView(views: [keyButton, keyNote])
        line.orientation = .vertical
        line.alignment = .leading
        line.spacing = 4
        return line
    }

    @objc private func keySwitchChanged() {
        let on = keySwitch.state == .on
        if !on { stopRecording() }
        keyButton.isHidden = !on
        keyNote.isHidden = true
    }

    /// Pressed: the next key press with Command, Control or Option becomes
    /// the shortcut. Escape (or a press of the button again) keeps the old one.
    @objc private func keyButtonPressed() {
        if recorder != nil { stopRecording(); return }
        keyNote.isHidden = true
        keyButton.title = L("Type the new shortcut")
        HotKeys.pauseAll()
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.recorded(e) }
            return nil
        }
    }

    private func recorded(_ e: NSEvent) {
        if Int(e.keyCode) == kVK_Escape { stopRecording(); return }
        let mods = HotKeys.carbonMods(e.modifierFlags.intersection(.deviceIndependentFlagsMask))
        guard HotKeys.usable(mods) else { NSSound.beep(); return }
        let c = HotKeys.Combo(keyCode: Int(e.keyCode), mods: mods)
        if HotKeys.isFree(c, except: AppDelegate.showDesktopKeyId) {
            desktopKey = c
        } else {
            keyNote.isHidden = false
            Log.write("setup: shortcut \(HotKeys.label(c)) is taken")
        }
        stopRecording()
    }

    private func stopRecording() {
        guard let r = recorder else { return }
        NSEvent.removeMonitor(r)
        recorder = nil
        HotKeys.resumeAll()
        keyButton.title = HotKeys.label(desktopKey)
    }

    func windowDidResignKey(_ notification: Notification) { stopRecording() }

    private func setSignedIn(_ s: Bool) {
        signInButton.isHidden = s
        signedInLabel.isHidden = !s
    }

    @objc private func signInPressed() { onSignIn() }

    @objc private func previewChanged() {
        Self.onPreview?(calendarSwitch.state == .on, notesSwitch.state == .on)
    }

    @objc private func continuePressed() {
        stopRecording()
        let c = Choice(calendar: calendarSwitch.state == .on, notes: notesSwitch.state == .on,
                       files: filesSwitch.state == .on, macCalendars: macSwitch.state == .on,
                       login: loginSwitch.state == .on, desktopKeyOn: keySwitch.state == .on, desktopKey: desktopKey)
        Prefs.setupDone = true
        saved = true
        Log.write("setup: continue (calendar \(c.calendar), notes \(c.notes), snap files \(c.files), Mac calendars \(c.macCalendars), open at login \(c.login), show desktop key \(c.desktopKeyOn ? HotKeys.label(c.desktopKey) : "off"))")
        panel.close()
        onContinue(c)
    }

    func windowWillClose(_ notification: Notification) {
        stopRecording()
        if !Prefs.setupDone { Prefs.setupDone = true; Log.write("setup: closed, settings kept") }
        if !saved { Self.onRevert?() }
        restoreApps()
        if SetupPanel.open === self { SetupPanel.open = nil }
    }
}

extension Prefs {
    /// The first-run window has been answered (Continue or closed).
    static var setupDone: Bool {
        get { d.bool(forKey: "setupDone") }
        set { d.set(newValue, forKey: "setupDone") }
    }
}
