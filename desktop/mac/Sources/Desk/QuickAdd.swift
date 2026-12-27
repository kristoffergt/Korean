import AppKit
import Carbon.HIToolbox

/// Quick add from anywhere (his "sure", 27 Dec: "Press a shortcut in any app,
/// type \"essay draft friday 3pm\", and it lands on the right date"): one line
/// over whatever app is in front. The calendar page reads it (deskQuickRead,
/// the chat reminders' own reader) and what will be saved shows under it as
/// it is typed. Enter saves, Escape or a click elsewhere closes. The panel
/// takes the keyboard without making Desk the active app, so the app that
/// was in front stays there, and Show Desktop is never involved.
@MainActor
final class QuickAdd: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private static var open: QuickAdd?
    private let calendar: CalendarController
    private let onSignIn: () -> Void
    private let panel: EntryWebPanel
    private let field = NSTextField()
    private let line = NSTextField(labelWithString: "")
    private let signIn = NSButton(title: L("Sign in"), target: nil, action: nil)
    private let under = NSStackView()
    private var asked = 0
    private var saving = false
    private static let width: CGFloat = 520

    /// The shortcut, or the menu: opens the line, or closes the open one.
    static func toggle(calendar: CalendarController, onSignIn: @escaping () -> Void) {
        if let o = open { o.close(); return }
        let q = QuickAdd(calendar: calendar, onSignIn: onSignIn)
        open = q
        q.place()
        q.panel.orderFrontRegardless()
        q.panel.makeKey()
        q.panel.makeFirstResponder(q.field)
        q.read()
    }

    private init(calendar: CalendarController, onSignIn: @escaping () -> Void) {
        self.calendar = calendar
        self.onSignIn = onSignIn
        panel = EntryWebPanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 56),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .floating
        // Over a full-screen app too.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.title = L("Quick add")
        panel.delegate = self

        field.placeholderString = L("To-do or event")
        field.font = .systemFont(ofSize: 20)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel(L("Quick add"))
        line.font = .systemFont(ofSize: 13)
        line.lineBreakMode = .byTruncatingTail
        line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        signIn.bezelStyle = .rounded
        signIn.target = self
        signIn.action = #selector(signInPressed)
        signIn.isHidden = true
        under.setViews([line, signIn], in: .leading)
        under.spacing = 12
        under.isHidden = true

        let stack = NSStackView(views: [field, under])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 15, left: 18, bottom: 15, right: 18)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let fx = NSVisualEffectView()
        fx.material = .popover
        fx.state = .active
        fx.wantsLayer = true
        fx.layer?.cornerRadius = 14
        fx.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: fx.leadingAnchor), stack.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            stack.topAnchor.constraint(equalTo: fx.topAnchor), stack.bottomAnchor.constraint(equalTo: fx.bottomAnchor),
            field.widthAnchor.constraint(equalToConstant: Self.width - 36),
            under.widthAnchor.constraint(lessThanOrEqualToConstant: Self.width - 36),
            fx.widthAnchor.constraint(equalToConstant: Self.width),
        ])
        panel.contentView = fx
    }

    /// In the upper part of the screen in use, growing downwards.
    private func place() {
        let vf = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let h = panel.contentView?.fittingSize.height ?? 56
        panel.setFrame(NSRect(x: vf.midX - Self.width / 2, y: vf.maxY - vf.height * 0.24 - h, width: Self.width, height: h), display: true)
    }

    private func fit() {
        guard let h = panel.contentView?.fittingSize.height else { return }
        var f = panel.frame
        guard abs(f.height - h) > 0.5 else { return }
        f.origin.y += f.height - h
        f.size.height = h
        panel.setFrame(f, display: true)
        panel.invalidateShadow()
    }

    private func close() {
        guard Self.open === self else { return }
        Self.open = nil
        panel.delegate = nil
        panel.orderOut(nil)
    }

    // MARK: reading

    func controlTextDidChange(_ obj: Notification) { read() }

    private func act(_ a: [String: Any], _ done: @escaping ([String: Any]?) -> Void) {
        calendar.call("return typeof deskQuickRead === 'function' ? await deskEntryAct(a) : null", ["a": a]) { done($0 as? [String: Any]) }
    }

    private func read() {
        asked += 1
        let n = asked
        act(["action": "quickRead", "text": field.stringValue]) { [weak self] r in
            guard let self, n == self.asked, !self.saving else { return }
            guard let r else { self.say("", error: false); return }
            if r["signedIn"] as? Bool != true { self.say(r["msg"] as? String ?? "", error: false, signIn: true); return }
            self.preview(r)
        }
    }

    /// "To-do | essay draft | Friday, January 1 | 3:00 PM", the title in full ink.
    private func preview(_ r: [String: Any]) {
        guard !field.stringValue.trimmingCharacters(in: .whitespaces).isEmpty else { say("", error: false); return }
        let quiet: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor]
        let bar = NSAttributedString(string: " | ", attributes: quiet)
        let out = NSMutableAttributedString(string: r["kindText"] as? String ?? "", attributes: quiet)
        if let t = r["title"] as? String, !t.isEmpty {
            out.append(bar)
            out.append(NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor]))
        }
        if let w = r["when"] as? String, !w.isEmpty { out.append(bar); out.append(NSAttributedString(string: w, attributes: quiet)) }
        // A long title gives way in its middle, so the day and time stay in view.
        let ps = NSMutableParagraphStyle(); ps.lineBreakMode = .byTruncatingMiddle
        out.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: out.length))
        line.attributedStringValue = out
        signIn.isHidden = true
        under.isHidden = false
        fit()
    }

    private func say(_ text: String, error: Bool, signIn show: Bool = false) {
        line.attributedStringValue = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: error ? NSColor.systemRed : NSColor.labelColor])
        signIn.isHidden = !show
        under.isHidden = text.isEmpty && !show
        fit()
    }

    // MARK: keys

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) { save(); return true }
        if sel == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        return false
    }

    func windowDidResignKey(_ notification: Notification) { if !saving { close() } }

    @objc private func signInPressed() { close(); onSignIn() }

    private func save() {
        let text = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !saving, !text.isEmpty else { return }
        saving = true
        asked += 1
        act(["action": "quickAdd", "text": text]) { [weak self] r in
            guard let self else { return }
            self.saving = false
            if r?["ok"] as? Bool == true {
                self.close()
                Self.saved(r!, calendar: self.calendar)
                return
            }
            let why = r?["reason"] as? String
            Log.write("quick add: not saved (\(why ?? "no answer"))")
            if why == "empty" || why == "signedOut" { self.read() }
            else { self.say(L("That could not be saved. Try again."), error: true) }
            // Clicked away while it was saving: it stays, to be tried again.
            if self.panel.isVisible { self.panel.makeKey(); self.panel.makeFirstResponder(self.field) }
        }
    }

    private static func saved(_ r: [String: Any], calendar: CalendarController) {
        let title = r["title"] as? String ?? ""
        let short = title.count > 40 ? String(title.prefix(39)) + "\u{2026}" : title
        let id = r["id"] as? String ?? "", kind = r["kind"] as? String ?? "todo"
        Log.write("quick add: saved a \(kind)")
        Toast.show(String(format: L("Added \"%@\""), short) + " | " + (r["when"] as? String ?? ""), action: L("Undo")) {
            calendar.call("return typeof deskEntryAct === 'function' ? await deskEntryAct(a) : null", ["a": ["action": "quickUndo", "kind": kind, "id": id]]) { v in
                if (v as? [String: Any])?["ok"] as? Bool != true { Log.write("quick add: undo failed"); NSSound.beep() }
            }
        }
    }

    /// Testing (-snapshotQuick "text"): the line with that text, drawn to a
    /// file and never put on the screen; save: Enter pressed after it.
    static func test(_ text: String, calendar: CalendarController, to url: URL, save: Bool, done: @escaping () -> Void) {
        let q = QuickAdd(calendar: calendar, onSignIn: {})
        open = q
        q.field.stringValue = text
        q.read()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            q.fit()
            if let v = q.panel.contentView {
                v.layoutSubtreeIfNeeded()
                if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: url)
                }
            }
            if save { q.save() } else { q.close() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { open = nil; done() }
        }
    }
}

/// The quick add shortcut (Desk's settings): on by default, Control-Shift-
/// Command-T until changed, kept like the Show desktop one.
extension Prefs {
    static var quickAddKeyOn: Bool {
        get { d.object(forKey: "quickAddKeyOn") as? Bool ?? true }
        set { d.set(newValue, forKey: "quickAddKeyOn") }
    }
    static var quickAddKey: HotKeys.Combo {
        get {
            HotKeys.Combo(keyCode: d.object(forKey: "quickAddKeyCode") as? Int ?? kVK_ANSI_T,
                          mods: UInt32(d.object(forKey: "quickAddKeyMods") as? Int ?? Int(HotKeys.deskMods)))
        }
        set {
            d.set(newValue.keyCode, forKey: "quickAddKeyCode")
            d.set(Int(newValue.mods), forKey: "quickAddKeyMods")
        }
    }
    static var quickAddKeyTaken: Bool {
        get { d.bool(forKey: "quickAddKeyTaken") }
        set { d.set(newValue, forKey: "quickAddKeyTaken") }
    }
}

/// A shortcut's switch and recorder for a settings row, as the Show desktop
/// row has them (SetupPanel): the button shows the keys and, pressed, takes
/// the next press with Command, Control or Option. Escape keeps the old one.
@MainActor
final class ShortcutControls: NSObject {
    let sw = NSSwitch()
    let button = NSButton(title: "", target: nil, action: nil)
    let note = NSTextField(wrappingLabelWithString: L("This shortcut is taken. Try another."))
    private(set) var combo: HotKeys.Combo
    private let id: UInt32
    /// Taken in this window already, though not saved yet.
    var alsoTaken: (HotKeys.Combo) -> Bool = { _ in false }
    var onRecord: () -> Void = {}
    private var recorder: Any?

    init(id: UInt32, on: Bool, combo: HotKeys.Combo, taken: Bool, name: String) {
        self.id = id
        self.combo = combo
        super.init()
        sw.state = on ? .on : .off
        sw.target = self
        sw.action = #selector(switched)
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(pressed)
        button.title = HotKeys.label(combo)
        button.setAccessibilityLabel(name)
        button.isHidden = !on
        note.font = .systemFont(ofSize: 11)
        note.textColor = .systemRed
        note.preferredMaxLayoutWidth = 310
        note.isHidden = !(on && taken)
    }

    var on: Bool { sw.state == .on }

    var line: NSView {
        let v = NSStackView(views: [button, note])
        v.orientation = .vertical
        v.alignment = .leading
        v.spacing = 4
        return v
    }

    @objc private func switched() {
        if !on { stop() }
        button.isHidden = !on
        note.isHidden = true
    }

    @objc private func pressed() {
        if recorder != nil { stop(); return }
        onRecord()
        note.isHidden = true
        button.title = L("Type the new shortcut")
        HotKeys.pauseAll()
        recorder = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self?.typed(e) }
            return nil
        }
    }

    private func typed(_ e: NSEvent) {
        if Int(e.keyCode) == kVK_Escape { stop(); return }
        let mods = HotKeys.carbonMods(e.modifierFlags.intersection(.deviceIndependentFlagsMask))
        guard HotKeys.usable(mods) else { NSSound.beep(); return }
        let c = HotKeys.Combo(keyCode: Int(e.keyCode), mods: mods)
        if !alsoTaken(c), HotKeys.isFree(c, except: id) { combo = c } else {
            note.isHidden = false
            Log.write("setup: shortcut \(HotKeys.label(c)) is taken")
        }
        stop()
    }

    func stop() {
        guard let r = recorder else { return }
        NSEvent.removeMonitor(r)
        recorder = nil
        HotKeys.resumeAll()
        button.title = HotKeys.label(combo)
    }
}
