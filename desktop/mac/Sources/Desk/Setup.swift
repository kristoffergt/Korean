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
        var quickKeyOn = Prefs.quickAddKeyOn
        var quickKey = Prefs.quickAddKey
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
    /// The quick add shortcut, the same way.
    private let quickKey = ShortcutControls(id: AppDelegate.quickAddKeyId, on: Prefs.quickAddKeyOn, combo: Prefs.quickAddKey,
                                            taken: Prefs.quickAddKeyTaken, name: L("Quick add shortcut"))

    static var isOpen: Bool { open != nil }
    /// Live preview (his ask, 18 Dec: "can it show a preview of what would
    /// happen? Like when I click to not show the calendar on desktop?"): the
    /// calendar and notes switches show their effect at once; closing
    /// without Save puts back what was there.
    static var onPreview: ((_ calendar: Bool, _ notes: Bool) -> Void)?
    static var onRevert: (() -> Void)?
    /// The calendar's look while it changes (layout tiles, opacity, appearance).
    static var onLook: ((Prefs.Look) -> Void)?
    /// The look on screen while the window is open (a page reload keeps it).
    static var previewLook: Prefs.Look? { open?.look }
    private var saved = false
    private var look = Prefs.look
    private static let layouts = ["glass", "lines", "minimal"]
    private static let themes = ["auto", "light", "dark"]
    private var tiles: [NSButton] = []
    private let opacitySlider = NSSlider(value: 0.62, minValue: 0.05, maxValue: 1, target: nil, action: nil)
    private let themeControl = NSSegmentedControl(labels: [L("Automatic"), L("Light"), L("Dark")], trackingMode: .selectOne, target: nil, action: nil)
    private static let modes = ["month", "week"]
    private let modeControl = NSSegmentedControl(labels: [L("Month"), L("Week")], trackingMode: .selectOne, target: nil, action: nil)
    /// Where the calendar sits (Desk 0.31).
    private var place = Prefs.place
    private let sidePopup = NSPopUpButton()
    private let sizePopup = NSPopUpButton()
    private static let sides = ["centre", "left", "right", "custom"]
    private static let sizes: [(Int, Int)] = [(0, 0), (1, 1), (2, 1), (3, 1), (1, 2), (2, 2), (3, 2)]
    /// A file dropped on a date: ask, put it in, keep it on the desktop.
    private let intoPopup = NSPopUpButton()
    private static let intos: [String?] = [nil, "move", "link", "none"]
    private let shelfSwitch = NSSwitch()
    /// Position and Date size while they change; nil puts back what is saved.
    static var onPlacePreview: ((Prefs.Place?) -> Void)?
    /// Place on screen pressed: settings saved and closed, then the frame.
    static var onPlace: (() -> Void)?
    /// The shelf switched on or off with Save.
    static var onShelf: ((Bool) -> Void)?
    /// The calendar was placed by hand: Position says so.
    static func placeChanged() { open?.place = Prefs.place; open?.syncPlace() }

    /// Month or Week was switched on the calendar itself while this is open.
    static func modeChanged(_ m: String) {
        guard let o = open else { return }
        o.look.mode = m
        o.modeControl.selectedSegment = modes.firstIndex(of: m) ?? 0
    }

    /// first: the recommended switches; later: what is on now.
    static func show(first: Bool, signedIn: Bool, onSignIn: @escaping () -> Void, onContinue: @escaping (Choice) -> Void) {
        if let o = open { NSApp.activate(); o.panel.makeKeyAndOrderFront(nil); o.setSignedIn(signedIn); return }
        let choice = first
            ? Choice(calendar: true, notes: true, files: true, macCalendars: false, login: true)
            : Choice(calendar: Prefs.calendarOn, notes: Prefs.notesOn, files: Prefs.filesOn, macCalendars: !Prefs.macCalendarIds.isEmpty, login: LoginItem.isOn)
        let p = SetupPanel(choice: choice, first: first, onSignIn: onSignIn, onContinue: onContinue)
        open = p
        p.setSignedIn(signedIn)
        p.placeBesideDesktop()
        DesktopReveal.begin("settings") {
            NSApp.activate()
            p.panel.makeKeyAndOrderFront(nil)
        }
        Log.write("setup: shown (\(first ? "first run" : "from the menu"))")
    }

    /// The other apps' windows go while setup is open, so the whole desktop
    /// shows behind it (his ask, 17 Dec: "it shows the whole home screen").
    private func restoreApps() { DesktopReveal.end("settings") }

    /// Off to the left of the screen, so the calendar and the icons (which
    /// Finder lines up from the right) stay in view while the switches change.
    /// The window as tall as its content, never taller than the screen.
    private func fitToScreen() {
        guard let scroll = panel.contentView as? NSScrollView, let content = scroll.documentView else { return }
        let width: CGFloat = 420
        panel.setContentSize(NSSize(width: width, height: panel.contentRect(forFrameRect: panel.frame).height))
        scroll.layoutSubtreeIfNeeded()
        content.layoutSubtreeIfNeeded()
        let need = max(content.frame.height, content.fittingSize.height)
        let room = (panel.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
        let titleBar = panel.frame.height - panel.contentRect(forFrameRect: panel.frame).height
        panel.setContentSize(NSSize(width: width, height: min(need, room - titleBar - 16)))
    }

    private func placeBesideDesktop() {
        fitToScreen()
        guard let screen = NSScreen.main else { panel.center(); return }
        let area = screen.visibleFrame
        let size = panel.frame.size
        let x = area.minX + min(64, max(16, (area.width - size.width) / 2))
        let y = area.minY + (area.height - size.height) / 2
        // Never below the bottom or above the top of the usable screen.
        panel.setFrameOrigin(NSPoint(x: x, y: min(max(area.minY, y), area.maxY - size.height)))
    }

    /// Testing (-snapshotDir): the settings window's content drawn to files
    /// without showing it (showing it would move the other apps' windows
    /// aside): as it opens, and with the shortcut button recording and the
    /// taken note showing.
    static func drawForTest(to dir: String) {
        let p = SetupPanel(choice: Choice(calendar: Prefs.calendarOn, notes: Prefs.notesOn, files: Prefs.filesOn, macCalendars: false, login: false),
                           first: false, onSignIn: {}, onContinue: { _ in })
        func draw(_ name: String) {
            // The rows sit in a scroll view, which has no size of its own.
            let all = p.panel.contentView, scroll = all as? NSScrollView ?? all?.subviews.compactMap { $0 as? NSScrollView }.first
            guard let v = scroll?.documentView ?? all else { return }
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
        quickKey.onRecord = { [weak self] in self?.stopRecording() }
        quickKey.alsoTaken = { [weak self] c in self?.keySwitch.state == .on && self?.desktopKey == c }
        intoPopup.addItems(withTitles: [L("Ask each time"), L("Put it in the date"), L("Keep it on the desktop"), L("Don't add it to the calendar")])
        intoPopup.selectItem(at: Self.intos.firstIndex(where: { $0 == Prefs.fileIntoChoice }) ?? 0)
        intoPopup.setAccessibilityLabel(L("A file dropped on a date"))
        shelfSwitch.state = Prefs.shelfOn ? .on : .off

        let rows = [
            Self.row(L("Show calendar on desktop"), L("This month's dates under your desktop icons."), calendarSwitch),
            Self.row(L("Show sticky notes"), L("Notes on the desktop, saved to your account."), notesSwitch),
            Self.row(L("Snap files to dates"), L("Allow Desk to control your Finder when prompted."), filesSwitch, extra: intoLine()),
            Self.row(L("Shelf"), L("A place on the screen's right edge for desktop files. They move into Documents > Desk > Shelf."), shelfSwitch),
            Self.row(L("Mac calendars"), L("Sync Apple's Calendar app with the site and your desktop calendar. Allow Desk full access to your calendars when prompted."), macSwitch),
            Self.row(L("Open at login"), L("Desk starts when you log in to this Mac."), loginSwitch),
            Self.row(L("Show desktop shortcut"), L("Moves your windows aside and back again."), keySwitch, extra: keyLine()),
            Self.row(L("Quick add shortcut"), L("Add a to-do or event from any app."), quickKey.sw, extra: quickKey.line),
        ]

        let cont = NSButton(title: first ? L("Continue") : L("Save"), target: self, action: #selector(continuePressed))
        cont.keyEquivalent = "\r"
        cont.bezelColor = .systemGreen
        let buttons = NSStackView(views: [NSView(), cont])

        let lookView = lookSection()
        let stack = NSStackView(views: [heading, account] + rows + [lookView, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.setCustomSpacing(18, after: account)
        if let last = rows.last { stack.setCustomSpacing(22, after: last) }
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 18, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = SetupFlippedView()
        content.addSubview(stack)
        var cons = [
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            buttons.widthAnchor.constraint(equalToConstant: 380),
            lookView.widthAnchor.constraint(equalToConstant: 380),
        ]
        cons += rows.map { $0.widthAnchor.constraint(equalToConstant: 380) }
        NSLayoutConstraint.activate(cons)
        // Taller than the screen (the Calendar look section made it so: his
        // 19 Dec, settings "out of screen"): the content always sits in a
        // scroll view, measured after layout (a measure taken before the
        // wrapped lines were laid out came out short and the window then
        // grew off the bottom), and the window is no taller than the screen.
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = content
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        ])
        panel.contentView = scroll
        fitToScreen()
        panel.initialFirstResponder = cont
    }

    /// "Calendar look" (his picks, 19 Dec): three drawn tiles for the layout,
    /// the opacity slider, Automatic | Light | Dark. Each change shows on
    /// the desktop at once (onLook); Save keeps it, closing puts it back.
    private func lookSection() -> NSView {
        let title = NSTextField(labelWithString: L("Calendar look"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let names = [L("Glass boxes"), L("Thin lines"), L("Minimal")]
        tiles = Self.layouts.enumerated().map { i, layout in
            let b = NSButton(title: names[i], image: Self.tileImage(layout), target: self, action: #selector(tilePressed(_:)))
            b.tag = i
            b.imagePosition = .imageAbove
            b.isBordered = false
            b.font = .systemFont(ofSize: 11)
            b.wantsLayer = true
            b.layer?.cornerRadius = 9
            b.setAccessibilityLabel(names[i])
            b.widthAnchor.constraint(equalToConstant: 118).isActive = true
            b.heightAnchor.constraint(equalToConstant: 106).isActive = true
            return b
        }
        let tileRow = NSStackView(views: tiles)
        tileRow.spacing = 13
        tileRow.distribution = .fillEqually

        opacitySlider.target = self
        opacitySlider.action = #selector(lookChanged)
        opacitySlider.isContinuous = true
        opacitySlider.doubleValue = look.opacity
        opacitySlider.setAccessibilityLabel(L("Opacity"))
        opacitySlider.widthAnchor.constraint(equalToConstant: 250).isActive = true
        themeControl.target = self
        themeControl.action = #selector(lookChanged)
        themeControl.selectedSegment = Self.themes.firstIndex(of: look.theme) ?? 0
        themeControl.setAccessibilityLabel(L("Appearance"))
        modeControl.target = self
        modeControl.action = #selector(lookChanged)
        modeControl.selectedSegment = Self.modes.firstIndex(of: look.mode) ?? 0
        modeControl.setAccessibilityLabel(L("View"))

        func line(_ name: String, _ control: NSView) -> NSView {
            let t = NSTextField(labelWithString: name)
            t.font = .systemFont(ofSize: 13, weight: .medium)
            let r = NSStackView(views: [t, NSView(), control])
            r.alignment = .centerY
            r.widthAnchor.constraint(equalToConstant: 380).isActive = true
            return r
        }
        // Where it sits and how big a date is, in Finder's icon slots (Desk 0.31).
        sidePopup.addItems(withTitles: [L("Centre"), L("Left edge"), L("Right edge"), L("Where you put it")])
        sidePopup.target = self
        sidePopup.action = #selector(placePicked)
        sidePopup.setAccessibilityLabel(L("Position"))
        sizePopup.addItems(withTitles: [L("Automatic")] + Self.sizes.dropFirst().map { String(format: "%d x %d", $0.0, $0.1) })
        sizePopup.target = self
        sizePopup.action = #selector(placePicked)
        sizePopup.setAccessibilityLabel(L("Date size"))
        let placeButton = NSButton(title: L("Place on screen"), target: self, action: #selector(placePressed))
        placeButton.bezelStyle = .rounded
        let gridHint = NSTextField(wrappingLabelWithString: L("Dates line up with Finder's icon grid. Finder's View Options for the desktop set its spacing and icon size."))
        gridHint.font = .systemFont(ofSize: 11)
        gridHint.textColor = .secondaryLabelColor
        gridHint.preferredMaxLayoutWidth = 380
        gridHint.widthAnchor.constraint(equalToConstant: 380).isActive = true
        syncPlace()
        let box = NSStackView(views: [title, tileRow, line(L("Opacity"), opacitySlider), line(L("Appearance"), themeControl), line(L("View"), modeControl),
                                      line(L("Position"), sidePopup), line(L("Date size"), sizePopup), line("", placeButton), gridHint])
        box.orientation = .vertical
        box.alignment = .leading
        box.spacing = 10
        syncTiles()
        return box
    }

    private func syncPlace() {
        // "Where you put it" is there only once the calendar was placed by hand.
        sidePopup.item(at: 3)?.isHidden = place.side != "custom"
        sidePopup.selectItem(at: Self.sides.firstIndex(of: place.side) ?? 0)
        sizePopup.selectItem(at: Self.sizes.firstIndex(where: { $0.0 == place.cols && $0.1 == place.rows }) ?? 0)
    }

    @objc private func placePicked() {
        place.side = Self.sides[max(0, min(3, sidePopup.indexOfSelectedItem))]
        let sz = Self.sizes[max(0, min(Self.sizes.count - 1, sizePopup.indexOfSelectedItem))]
        place.cols = sz.0; place.rows = sz.1
        Self.onPlacePreview?(place)
    }

    @objc private func placePressed() {
        continuePressed()
        Self.onPlace?()
    }

    private func intoLine() -> NSView {
        let t = NSTextField(labelWithString: L("A file dropped on a date"))
        t.font = .systemFont(ofSize: 11)
        t.textColor = .secondaryLabelColor
        let r = NSStackView(views: [t, intoPopup])
        r.spacing = 6
        r.alignment = .centerY
        return r
    }

    private func syncTiles() {
        let pick = Self.layouts.firstIndex(of: look.layout) ?? 0
        for (i, b) in tiles.enumerated() {
            b.layer?.borderWidth = i == pick ? 2 : 1
            b.layer?.borderColor = (i == pick ? NSColor.controlAccentColor : NSColor.separatorColor).cgColor
            b.layer?.backgroundColor = (i == pick ? NSColor.controlAccentColor.withAlphaComponent(0.1) : NSColor.clear).cgColor
            b.contentTintColor = i == pick ? .labelColor : .secondaryLabelColor
        }
    }

    @objc private func tilePressed(_ b: NSButton) {
        look.layout = Self.layouts[max(0, min(2, b.tag))]
        syncTiles()
        Self.onLook?(look)
    }

    @objc private func lookChanged() {
        look.opacity = (opacitySlider.doubleValue * 100).rounded() / 100
        look.theme = Self.themes[max(0, min(2, themeControl.selectedSegment))]
        look.mode = Self.modes[max(0, min(1, modeControl.selectedSegment))]
        Self.onLook?(look)
    }

    /// A small month over a wallpaper, drawn in the layout's own way.
    static func tileImage(_ layout: String) -> NSImage {
        // 10 points of room above the picture: a button draws its image at its very top.
        NSImage(size: NSSize(width: 96, height: 66), flipped: true) { _ in
            let shift = NSAffineTransform()
            shift.translateX(by: 0, yBy: 10)
            shift.concat()
            let r = NSRect(x: 0, y: 0, width: 96, height: 56)
            let bg = NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6)
            NSGradient(starting: NSColor(calibratedRed: 0.36, green: 0.55, blue: 0.62, alpha: 1),
                       ending: NSColor(calibratedRed: 0.55, green: 0.47, blue: 0.62, alpha: 1))?.draw(in: bg, angle: 35)
            let cols = 4, rows = 3, pad: CGFloat = 6
            let cw = (r.width - pad * 2) / CGFloat(cols), ch = (r.height - pad * 2) / CGFloat(rows)
            let ink = NSColor(calibratedWhite: 0.12, alpha: 0.85)
            for row in 0..<rows { for col in 0..<cols {
                let cell = NSRect(x: pad + CGFloat(col) * cw, y: pad + CGFloat(row) * ch, width: cw, height: ch)
                if layout == "glass" {
                    NSColor(calibratedWhite: 1, alpha: 0.62).setFill()
                    NSBezierPath(roundedRect: cell.insetBy(dx: 1.2, dy: 1.2), xRadius: 3, yRadius: 3).fill()
                }
                (layout == "minimal" ? NSColor.white : ink).setFill()
                NSBezierPath(roundedRect: NSRect(x: cell.minX + 3.5, y: cell.minY + 3, width: 4, height: 2.6), xRadius: 1, yRadius: 1).fill()
                if (row * cols + col) % 3 == 1 {
                    (layout == "minimal" ? NSColor.white.withAlphaComponent(0.85) : ink.withAlphaComponent(0.55)).setFill()
                    NSBezierPath(roundedRect: NSRect(x: cell.minX + 3.5, y: cell.minY + 8, width: cw - 8, height: 2), xRadius: 1, yRadius: 1).fill()
                }
            } }
            if layout == "lines" {
                NSColor(calibratedWhite: 1, alpha: 0.85).setStroke()
                let p = NSBezierPath()
                p.lineWidth = 0.8
                for c in 0...cols { let x = pad + CGFloat(c) * cw; p.move(to: NSPoint(x: x, y: pad)); p.line(to: NSPoint(x: x, y: r.height - pad)) }
                for rr in 0...rows { let y = pad + CGFloat(rr) * ch; p.move(to: NSPoint(x: pad, y: y)); p.line(to: NSPoint(x: r.width - pad, y: y)) }
                p.stroke()
            }
            return true
        }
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
        quickKey.stop()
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
        if HotKeys.isFree(c, except: AppDelegate.showDesktopKeyId), !(quickKey.on && quickKey.combo == c) {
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

    func windowDidResignKey(_ notification: Notification) { stopRecording(); quickKey.stop() }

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
        quickKey.stop()
        let c = Choice(calendar: calendarSwitch.state == .on, notes: notesSwitch.state == .on,
                       files: filesSwitch.state == .on, macCalendars: macSwitch.state == .on,
                       login: loginSwitch.state == .on, desktopKeyOn: keySwitch.state == .on, desktopKey: desktopKey,
                       quickKeyOn: quickKey.on, quickKey: quickKey.combo)
        Prefs.setupDone = true
        saved = true
        Prefs.look = look
        Prefs.place = place
        Self.onPlacePreview?(nil)
        Prefs.fileIntoChoice = Self.intos[max(0, min(3, intoPopup.indexOfSelectedItem))]
        if (shelfSwitch.state == .on) != Prefs.shelfOn { Prefs.shelfOn = shelfSwitch.state == .on; Self.onShelf?(Prefs.shelfOn) }
        Log.write("setup: continue (calendar \(c.calendar), notes \(c.notes), snap files \(c.files), Mac calendars \(c.macCalendars), open at login \(c.login), show desktop key \(c.desktopKeyOn ? HotKeys.label(c.desktopKey) : "off"))")
        panel.close()
        onContinue(c)
    }

    func windowWillClose(_ notification: Notification) {
        stopRecording()
        quickKey.stop()
        if !Prefs.setupDone { Prefs.setupDone = true; Log.write("setup: closed, settings kept") }
        if !saved { Self.onRevert?(); Self.onPlacePreview?(nil) }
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


/// Settings content laid out from the top, so a scrolled window starts there.
final class SetupFlippedView: NSView {
    override var isFlipped: Bool { true }
}
