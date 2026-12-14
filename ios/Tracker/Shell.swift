import SwiftUI
import UIKit
import UserNotifications
import WebKit
import WidgetKit

/// One of the page's main tabs, as the app's bar shows it.
struct ShellTab: Identifiable, Equatable {
    let key: String
    let label: String
    /// The page's own icon, drawn by the page into a PNG; `iconOn` is the
    /// filled one it shows for the tab that is open (none for a solid mark).
    let icon: UIImage?
    let iconOn: UIImage?
    let iconID: String
    var id: String { key }

    static func == (a: ShellTab, b: ShellTab) -> Bool {
        a.key == b.key && a.label == b.label && a.iconID == b.iconID
    }
}

/// The app: one page (the whole site is one document holding every tab), kept
/// alive for as long as the app runs, and the system's tab bar over it,
/// which follows the page's tabs. Everything the page and the app say to
/// each other goes through here.
@Observable
final class Shell: NSObject {
    enum Phase: Equatable { case loading, ready, offline }

    /// The page's main tabs, in its order, without the ones it has hidden.
    /// Empty while signed out (or on a page that does not speak to the app):
    /// then there is no bar.
    var tabs: [ShellTab] = []
    var selected = ""
    /// The page has something over everything (a dialog, a settings page):
    /// the bar steps aside for it, as the page's own bar did.
    var barHidden = false
    /// Scrolled down the page: the bar gives way to a small pill naming the
    /// open tab (the page's own bar does the same in Safari). The bar itself
    /// keeps its place and size and only fades: scaling it with the page hung
    /// the whole app on 18 Nov. The page says when (one message each time the
    /// scroll turns), never while it scrolls.
    var barMini = false
    var phase: Phase = .loading
    /// Hidden until the page has drawn itself in its own theme, so a dark
    /// page never flashes light.
    var shown = false
    /// nil follows the phone (the page's "System" theme).
    var scheme: ColorScheme?
    var paper: UIColor
    var ink: UIColor
    var lang: String

    @ObservationIgnored let lock: AppLock
    @ObservationIgnored private var madeWebView: WKWebView?

    /// The one page. It is made the first time it is asked for (when its
    /// holder goes on screen), never in `init`: the app's `init` runs before
    /// UIKit has started, and a web view made then has touch handlers with
    /// nothing to report to, so the first finger on the page aborts the app.
    var webView: WKWebView {
        if let made = madeWebView { return made }
        let made = makeWebView()
        madeWebView = made
        made.load(URLRequest(url: AppConfig.baseURL))
        return made
    }
    /// The page has said hello since its document was loaded.
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var loadedOnce = false
    @ObservationIgnored private var outbox: [[String: Any]] = []
    @ObservationIgnored var downloads: [ObjectIdentifier: URL] = [:]
    @ObservationIgnored private var icons: [String: UIImage] = [:]
    @ObservationIgnored private let auth = AuthSession()
    @ObservationIgnored private let apple = AppleSignIn()
    @ObservationIgnored private var revealTask: Task<Void, Never>?
    /// How much of the screen's bottom the bar takes, bar and home indicator
    /// together (-1 until measured).
    @ObservationIgnored private var barInset: CGFloat = -1
    #if DEBUG
    @ObservationIgnored private var debugScriptRan = false
    #endif

    init(lock: AppLock) {
        self.lock = lock
        let store = UserDefaults.standard
        lang = L10n.lang(store.string(forKey: "trLang"))
        let choice = store.string(forKey: "trThemeChoice")
        scheme = choice == "dark" ? .dark : (choice == "light" ? .light : nil)
        let launch = UIColor(named: "LaunchBackground") ?? .systemBackground
        let accent = UIColor(named: "AccentColor") ?? .label
        if choice == "system" || choice == nil {
            paper = launch
            ink = accent
        } else {
            paper = UIColor(css: store.string(forKey: "trPaper")) ?? launch
            ink = UIColor(css: store.string(forKey: "trInk")) ?? accent
        }
        super.init()
        Reminders.shared.onOpen = { [weak self] go in self?.go(go) }
        Push.shared.onToken = { [weak self] _ in self?.sendPushToken() }
    }

    // MARK: Loading

    func load(_ url: URL) {
        if !loadedOnce { phase = .loading }
        webView.load(URLRequest(url: url))
    }

    func retry() {
        phase = .loading
        webView.load(URLRequest(url: AppConfig.baseURL))
    }

    /// iOS ended the page's process (memory, mostly): load it again, and if
    /// that fails (no network) say so, as on the first load, rather than
    /// leaving an empty page under the old bar.
    func reloadAfterCrash() {
        // The page that said hello is gone; what is sent waits for the next.
        ready = false
        loadedOnce = false
        if let url = madeWebView?.url, AppConfig.isAppDocument(url) {
            phase = .loading
            webView.reload()
        } else {
            load(AppConfig.baseURL)
        }
    }

    /// A new document: it has to say hello again before it is spoken to.
    func documentChanged() {
        ready = false
        loadedOnce = true
        phase = .ready
    }

    func documentFinished() {
        phase = .ready
        // A page that never says hello (the site before it knew about the
        // app) is shown anyway, a moment after it has loaded.
        revealTask?.cancel()
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.reveal()
        }
    }

    func documentFailed(_ error: Error) {
        let code = (error as NSError).code
        let domain = (error as NSError).domain
        // A navigation the app stopped itself (a link sent to the browser, a
        // download) is not a failure.
        if domain == NSURLErrorDomain && code == NSURLErrorCancelled { return }
        if domain == WKError.errorDomain && code == 102 { return }
        if !loadedOnce {
            phase = .offline
            reveal()
        }
    }

    func reveal() {
        guard !shown else { return }
        withAnimation(.easeOut(duration: 0.2)) { shown = true }
    }

    // MARK: The page's messages

    func handle(_ type: String, _ data: [String: Any]) {
        switch type {
        case "hello":
            ready = true
            if let theme = data["theme"] as? [String: Any] { applyTheme(theme) }
            applyLang(data["lang"] as? String)
            setTabs(data["tabs"] as? [[String: Any]] ?? [], active: data["active"] as? String)
            barHidden = data["barHidden"] as? Bool ?? false
            reveal()
            flush()
            sendSettings()
            sendInsets()
            sendTripTicks()
            sendPushToken()
            #if DEBUG
            // `-TRRunJS "<script>"` after the launch runs a line of the page's
            // script once the page is up (e.g. `enterGuestMode()`), for trying
            // the app on a simulator without typing into it.
            if !debugScriptRan, let script = UserDefaults.standard.string(forKey: "TRRunJS"), !script.isEmpty {
                debugScriptRan = true
                webView.evaluateJavaScript(script, completionHandler: nil)
            }
            #endif
        case "tabs":
            setTabs(data["tabs"] as? [[String: Any]] ?? [], active: data["active"] as? String)
        case "tab":
            if let key = data["key"] as? String, tabs.contains(where: { $0.key == key }), key != selected {
                selected = key
            }
        case "theme":
            applyTheme(data)
        case "lang":
            applyLang(data["lang"] as? String)
        case "chrome":
            let hide = data["barHidden"] as? Bool ?? false
            if hide != barHidden { barHidden = hide }
        case "barMini":
            let mini = data["on"] as? Bool ?? false
            if mini != barMini { barMini = mini }
        case "haptic":
            Haptics.play(data["style"] as? String ?? "light")
        case "oauth":
            startSignIn(data)
        case "appleSignIn":
            startAppleSignIn(data)
        case "reminders":
            Reminders.shared.sync(data["items"] as? [[String: Any]] ?? [], ask: data["ask"] as? Bool ?? false)
        case "today":
            saveSnapshot(data)
        case "tripTicksDone":
            tripTicksDone(data["items"] as? [[String: Any]] ?? [])
        case "badge":
            let count = max(0, (data["n"] as? NSNumber)?.intValue ?? 0)
            UNUserNotificationCenter.current().setBadgeCount(count, withCompletionHandler: nil)
        case "settings":
            sendSettings()
        case "setLock":
            setLock(data["on"] as? Bool ?? false)
        case "askNotifications":
            askNotifications()
        case "openSettings":
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        case "share":
            if let text = data["url"] as? String, let url = URL(string: text) { ExternalLinks.share([url]) }
        case "print":
            printPage(name: data["name"] as? String)
        case "brand":
            applyBrandIcon(data["brand"] as? String)
        case "lockPhoto":
            lockPhoto(data["action"] as? String)
        default:
            break
        }
    }

    /// The home screen icon follows the account's brand: a Yonsei workspace
    /// gets the Y GSIS hourglass (the alternate icon set AppIconYGSIS), every
    /// other account the default one. Only set when it differs, since iOS
    /// shows the person a notice each time the icon changes.
    func applyBrandIcon(_ brand: String?) {
        let want: String? = brand == "ygsis" ? "AppIconYGSIS" : nil
        DispatchQueue.main.async {
            let app = UIApplication.shared
            guard app.supportsAlternateIcons, app.alternateIconName != want else { return }
            app.setAlternateIconName(want) { _ in }
        }
    }

    /// The lock screen picture's photo, chosen here from Photos (the
    /// Shortcuts action's own Photo field opens Files). "pick" shows the
    /// picker, "clear" forgets the photo, "state" only asks. The answer is
    /// always `lockPhoto {has}`; after "pick" also `picked` (false when the
    /// picker was closed or the photo could not be read).
    private func lockPhoto(_ action: String?) {
        switch action {
        case "pick":
            LockPhoto.pick { [weak self] kept in
                self?.send("lockPhoto", ["has": LockPhoto.exists, "picked": kept])
            }
        case "clear":
            LockPhoto.clear()
            send("lockPhoto", ["has": LockPhoto.exists])
        default:
            send("lockPhoto", ["has": LockPhoto.exists])
        }
    }

    /// Something for the page: `trackerShell.receive({type, data})`. Before the
    /// page has said hello only what still matters later is kept.
    func send(_ type: String, _ data: [String: Any] = [:]) {
        let message: [String: Any] = ["type": type, "data": data]
        guard ready, let webView = madeWebView else {
            if type == "go" || type == "oauthCancel" {
                outbox.append(message)
                if outbox.count > 8 { outbox.removeFirst() }
            }
            return
        }
        webView.callAsyncJavaScript(
            "if (window.trackerShell && typeof window.trackerShell.receive === 'function') window.trackerShell.receive(m);",
            arguments: ["m": message],
            in: nil,
            in: .page,
            completionHandler: nil
        )
    }

    private func flush() {
        let waiting = outbox
        outbox.removeAll()
        for message in waiting {
            send(message["type"] as? String ?? "", message["data"] as? [String: Any] ?? [:])
        }
    }

    // MARK: The bar

    /// The room the bar takes, measured while it is showing (hidden, the
    /// number would only be the home indicator, and the page keeps its room
    /// for when the bar comes back).
    func setBarInset(_ value: CGFloat) {
        guard !barHidden, value >= 0, abs(value - barInset) > 0.5 else { return }
        barInset = value
        sendInsets()
    }

    /// `bar` is the room the page keeps clear at its foot. The bar keeps one
    /// size while the page scrolls: scaling it with the page's own dock hung
    /// the whole app on the first scroll on a real iPhone.
    private func sendInsets() {
        guard barInset >= 0 else { return }
        send("insets", ["bar": Double(barInset)])
    }

    /// The page's "Save as PDF": a web view in an app has no window.print, so
    /// the page asks for the phone's print sheet (which has Save to Files).
    private func printPage(name: String?) {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = (name?.isEmpty == false) ? name! : "kristoffergt"
        controller.printInfo = info
        controller.printFormatter = webView.viewPrintFormatter()
        controller.present(animated: true) { [weak self] _, _, _ in
            self?.send("printed")
        }
    }

    /// The pill pressed: the bar comes back, and the page hears so (it treats
    /// it as a press on its own bar).
    func growBar() {
        barMini = false
        send("barGrow")
    }

    /// A tab pressed in the bar. The one already open again: the page goes
    /// back to its top.
    func pick(_ key: String) {
        if key == selected {
            send("reselect", ["key": key])
        } else {
            selected = key
            send("tab", ["key": key])
        }
    }

    private func setTabs(_ list: [[String: Any]], active: String?) {
        var next: [ShellTab] = []
        for item in list {
            guard let key = item["key"] as? String, !key.isEmpty, !next.contains(where: { $0.key == key }) else { continue }
            let template = item["template"] as? Bool ?? true
            let icon = item["icon"] as? String
            let iconOn = item["iconOn"] as? String
            next.append(ShellTab(
                key: key,
                label: item["label"] as? String ?? key,
                icon: image(icon, template: template),
                iconOn: image(iconOn, template: template),
                iconID: "\(template)|\(icon?.hashValue ?? 0)|\(iconOn?.hashValue ?? 0)"
            ))
        }
        if next != tabs { tabs = next }
        // No tabs, no bar: nothing at the bottom for the page to keep clear of.
        if next.isEmpty && barInset != 0 {
            barInset = 0
            sendInsets()
        }
        if let active, next.contains(where: { $0.key == active }) {
            if selected != active { selected = active }
        } else if !next.contains(where: { $0.key == selected }) {
            selected = next.first?.key ?? ""
        }
    }

    /// A PNG data URL from the page, fitted into the bar's 25 point square.
    private func image(_ dataURL: String?, template: Bool) -> UIImage? {
        guard let dataURL, !dataURL.isEmpty else { return nil }
        let cacheKey = (template ? "t" : "o") + dataURL
        if let hit = icons[cacheKey] { return hit }
        guard dataURL.hasPrefix("data:image/"),
              let comma = dataURL.firstIndex(of: ","),
              dataURL[..<comma].hasSuffix(";base64"),
              let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...])),
              let source = UIImage(data: data)
        else { return nil }
        let side: CGFloat = 25
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 3
        let drawn = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let size = source.size
            let scale = min(side / max(size.width, 1), side / max(size.height, 1))
            let width = size.width * scale, height = size.height * scale
            source.draw(in: CGRect(x: (side - width) / 2, y: (side - height) / 2, width: width, height: height))
        }
        let result = drawn.withRenderingMode(template ? .alwaysTemplate : .alwaysOriginal)
        if icons.count > 40 { icons.removeAll() }
        icons[cacheKey] = result
        return result
    }

    // MARK: Theme and language

    /// `{choice: light|dark|system, paper, ink}` from the page's theme switch.
    /// "system" leaves the phone in charge, so the page's own follow-the-phone
    /// switch keeps working inside the app.
    private func applyTheme(_ data: [String: Any]) {
        let choice = data["choice"] as? String ?? ((data["dark"] as? Bool ?? false) ? "dark" : "light")
        let next: ColorScheme? = choice == "system" ? nil : (choice == "dark" ? .dark : .light)
        if scheme != next { scheme = next }
        if let color = UIColor(css: data["paper"] as? String) { paper = color }
        if let color = UIColor(css: data["ink"] as? String) { ink = color }
        madeWebView?.underPageBackgroundColor = paper
        let store = UserDefaults.standard
        store.set(choice, forKey: "trThemeChoice")
        store.set(data["paper"] as? String, forKey: "trPaper")
        store.set(data["ink"] as? String, forKey: "trInk")
    }

    private func applyLang(_ code: String?) {
        guard let code else { return }
        let next = L10n.lang(code)
        if next != lang { lang = next }
        UserDefaults.standard.set(next, forKey: "trLang")
    }

    // MARK: Sign-in

    /// Google will not sign in inside an app's web view, so the page hands
    /// over the address to start at and the round trip runs in the system's
    /// sign-in sheet, with Safari's sign-ins. With `reply` (Google, asked
    /// directly by the page for an ID token, as the website's own Google
    /// button does) the address the sheet ends on goes back to the page as it
    /// is, to the page that holds the nonce; without it (a provider through
    /// Supabase) the page is loaded again with it.
    private func startSignIn(_ data: [String: Any]) {
        guard let text = data["url"] as? String, let url = URL(string: text), url.scheme?.lowercased() == "https" else { return }
        let reply = data["reply"] as? Bool ?? false
        auth.start(url: url) { [weak self] callback in
            guard let self else { return }
            if let callback {
                if reply {
                    self.send("oauthResult", ["url": callback.absoluteString])
                } else {
                    self.finishSignIn(callback)
                }
            } else {
                self.send("oauthCancel")
            }
        }
    }

    /// Sign in with Apple: the system's own sheet, and its identity token back
    /// to the page with the state the page sent (the page holds the raw nonce
    /// that goes with it).
    private func startAppleSignIn(_ data: [String: Any]) {
        guard let nonce = data["nonce"] as? String, !nonce.isEmpty else { return }
        let state = data["state"] as? String ?? ""
        apple.start(nonce: nonce) { [weak self] answer in
            var answer = answer
            answer["state"] = state
            self?.send("appleResult", answer)
        }
    }

    /// `kristoffergt://auth?query#fragment` (passed on by the site's
    /// app-auth.html) becomes the app's page again with the same query and
    /// fragment, loaded afresh: the page then finishes the sign-in exactly as
    /// it does on the web, where supabase-js reads its tokens from the address
    /// as it starts, and the page reads an error the same way.
    private func finishSignIn(_ callback: URL) {
        guard var page = URLComponents(url: AppConfig.baseURL, resolvingAgainstBaseURL: false) else { return }
        let back = URLComponents(url: callback, resolvingAgainstBaseURL: false)
        var items = (back?.queryItems ?? []).filter { $0.name != "app" }
        // A query of its own, different every time, so this is a new document
        // and not a jump to an anchor in the one already open.
        items.insert(URLQueryItem(name: "app", value: String(Int(Date().timeIntervalSince1970))), at: 0)
        page.queryItems = items
        page.percentEncodedFragment = back?.percentEncodedFragment
        if page.path.isEmpty { page.path = "/" }
        if let url = page.url { load(url) }
    }

    // MARK: Links into the app

    /// kristoffergt://go?go=todos (a reminder, a widget) or an address on the
    /// site. kristoffergt://auth is only ever taken by the sign-in sheet: one
    /// arriving from anywhere else is ignored, so no link can sign the app
    /// into somebody else's account.
    func open(_ url: URL) {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == AppConfig.scheme {
            switch url.host?.lowercased() {
            case "go":
                go(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? "")
            case "directions":
                // A trip widget's Directions: Google Maps (its app when the
                // phone has it), built here from the place alone.
                if let maps = Directions.mapsURL(from: url) { UIApplication.shared.open(maps) }
            default:
                break
            }
            return
        }
        if AppConfig.isAppDocument(url) {
            // An email's link to the site (a universal link, ?go=... or
            // ?notif=...): the page takes the query as a widget's press does,
            // queued until it says hello, instead of loading again. A sign-in
            // email's link (?token_hash=...&type=recovery|email|email_change)
            // is loaded as a new page instead: the page redeems it as it
            // starts (redeemEmailLink), as it does in Safari.
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let query = parts?.percentEncodedQuery ?? ""
            let names = Set((parts?.queryItems ?? []).map(\.name))
            if names.contains("token_hash") { load(url) }
            else if names.contains("go") || names.contains("notif") { go(query) } else { load(url) }
        } else if AppConfig.isOwn(url) {
            ExternalLinks.showInApp(url)
        }
    }

    /// A query the page's start-up links understand (go=todos,
    /// go=calendar&date=..., notif=...).
    func go(_ query: String) {
        guard !query.isEmpty else { return }
        send("go", ["query": query])
    }

    func becameActive() {
        send("resume")
        sendSettings()
        sendTripTicks()
    }

    // MARK: Widgets

    private func saveSnapshot(_ data: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(data),
              let json = try? JSONSerialization.data(withJSONObject: data),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: json)
        else { return }
        if SharedStore.save(snapshot) {
            WidgetCenter.shared.reloadAllTimelines()
        }
        let cover = snapshot.trip?.cover
        Task {
            if await TripCover.sync(cover) {
                WidgetCenter.shared.reloadTimelines(ofKind: TripKinds.countdown)
            }
        }
    }

    /// Stops ticked on the Today's plan widget, for the page to send.
    private func sendTripTicks() {
        let ticks = TripTicks.load()
        guard !ticks.isEmpty else { return }
        send("tripTicks", ["items": ticks.map { ["id": $0.id, "v": $0.v, "at": $0.at] }])
    }

    /// The page sent them (or the server refused them): they stop waiting,
    /// and the widget draws from the page's data again.
    private func tripTicksDone(_ items: [[String: Any]]) {
        let sent = items.compactMap { item -> TripTicks.Tick? in
            guard let id = item["id"] as? String, let at = (item["at"] as? NSNumber)?.doubleValue else { return nil }
            return TripTicks.Tick(id: id, v: item["v"] as? Bool ?? false, at: at)
        }
        guard !sent.isEmpty else { return }
        TripTicks.remove(sent)
        WidgetCenter.shared.reloadTimelines(ofKind: TripKinds.today)
    }

    // MARK: Push

    /// The device token for the page to register (it waits for the page's
    /// hello, which sends it again).
    private func sendPushToken() {
        guard let token = Push.shared.token else { return }
        send("apnsToken", ["token": token, "env": Push.env])
    }

    // MARK: The page's "iPhone app" settings

    func sendSettings() {
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let status: String
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                status = "on"
                Push.shared.registerIfAllowed()
            case .denied: status = "off"
            default: status = "ask"
            }
            send("settings", [
                "lock": lock.enabled,
                "lockKind": lock.kind,
                "notifications": status,
                "version": "\(AppConfig.version) (\(AppConfig.build))",
                "widgets": SharedStore.defaults != nil,
            ])
        }
    }

    private func setLock(_ on: Bool) {
        Task {
            if on {
                if await lock.authenticate(reason: L10n.t("lockReason", lang)) { lock.enabled = true }
            } else {
                lock.enabled = false
            }
            sendSettings()
        }
    }

    private func askNotifications() {
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            sendSettings()
            send("resync")
        }
    }
}

extension UIColor {
    convenience init?(css: String?) {
        guard let rgba = CSSColor.parse(css) else { return nil }
        self.init(red: rgba.0, green: rgba.1, blue: rgba.2, alpha: rgba.3)
    }
}

/// The page's messages, from its own main frame only. The handler is held
/// weakly: the web view's content controller keeps it alive otherwise.
final class WeakScriptHandler: NSObject, WKScriptMessageHandler {
    weak var shell: Shell?

    init(_ shell: Shell) {
        self.shell = shell
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              AppConfig.isOwnHost(message.frameInfo.securityOrigin.host),
              let body = message.body as? [String: Any],
              let type = body["type"] as? String
        else { return }
        shell?.handle(type, body["data"] as? [String: Any] ?? [:])
    }
}
