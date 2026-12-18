import AppKit

/// The first-run window: sign in, and the switches with the recommended ones
/// on. Shown once, the first time Desk opens (Prefs.setupDone); "Settings..." in
/// the menu brings it back. Nothing asks macOS for a permission until
/// Continue: then Snap files to dates runs its first Finder read (macOS asks
/// to let Desk control Finder) and Mac calendars opens the chooser (whose
/// own step asks for the calendars). Closing the window keeps the settings
/// as they are.
@MainActor
final class SetupPanel: NSObject, NSWindowDelegate {
    struct Choice { var calendar: Bool; var notes: Bool; var files: Bool; var macCalendars: Bool; var login: Bool }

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

        let rows = [
            Self.row(L("Show calendar on desktop"), L("This month's dates under your desktop icons."), calendarSwitch),
            Self.row(L("Show sticky notes"), L("Notes on the desktop, saved to your account."), notesSwitch),
            Self.row(L("Snap files to dates"), L("Allow Desk to control your Finder when prompted."), filesSwitch),
            Self.row(L("Mac calendars"), L("Sync Apple's Calendar app with the site and your desktop calendar. Allow Desk full access to your calendars when prompted."), macSwitch),
            Self.row(L("Open at login"), L("Desk starts when you log in to this Mac."), loginSwitch),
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
    private static func row(_ title: String, _ hint: String, _ sw: NSSwitch) -> NSView {
        let t = NSTextField(labelWithString: title)
        t.font = .systemFont(ofSize: 13, weight: .medium)
        let h = NSTextField(wrappingLabelWithString: hint)
        h.font = .systemFont(ofSize: 11)
        h.textColor = .secondaryLabelColor
        h.preferredMaxLayoutWidth = 310
        sw.setAccessibilityLabel(title)
        let words = NSStackView(views: [t, h])
        words.orientation = .vertical
        words.alignment = .leading
        words.spacing = 2
        let row = NSStackView(views: [words, NSView(), sw])
        row.alignment = .centerY
        h.widthAnchor.constraint(equalToConstant: 310).isActive = true
        return row
    }

    private func setSignedIn(_ s: Bool) {
        signInButton.isHidden = s
        signedInLabel.isHidden = !s
    }

    @objc private func signInPressed() { onSignIn() }

    @objc private func previewChanged() {
        Self.onPreview?(calendarSwitch.state == .on, notesSwitch.state == .on)
    }

    @objc private func continuePressed() {
        let c = Choice(calendar: calendarSwitch.state == .on, notes: notesSwitch.state == .on,
                       files: filesSwitch.state == .on, macCalendars: macSwitch.state == .on,
                       login: loginSwitch.state == .on)
        Prefs.setupDone = true
        saved = true
        Log.write("setup: continue (calendar \(c.calendar), notes \(c.notes), snap files \(c.files), Mac calendars \(c.macCalendars), open at login \(c.login))")
        panel.close()
        onContinue(c)
    }

    func windowWillClose(_ notification: Notification) {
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
