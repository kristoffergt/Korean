import AppKit
import Sparkle

/// Updates through Sparkle 2: once a day Desk reads the feed in Info.plist
/// (SUFeedURL, kristoffergt.com/desk/appcast.xml), and a newer version signed
/// with the EdDSA key (SUPublicEDKey) is downloaded and, once nobody has
/// touched the Mac for five minutes, installed: Desk starts again without a
/// word (Desk 0.37, his yes to "Desk would restart into the new version when
/// you're not using it"). With "Install updates automatically" off it is
/// offered in Sparkle's own window instead, as "Check for updates..." does.
///
/// A test copy (bundle id ending in .test) never reads the real feed: it
/// checks only when the pref updateFeedURL points it at a feed, e.g.
///   defaults write com.kristoffergt.desk.test updateFeedURL http://127.0.0.1:8790/appcast.xml
/// and two more prefs help a test without a click:
///   updateCheckNow YES   checks in the background right after launch
///   updateInstallNow YES installs a downloaded update at once and relaunches
///                        (with Sparkle's own SUAutomaticallyUpdate YES)
@MainActor
final class Updates: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private var controller: SPUStandardUpdaterController!
    private(set) var started = false

    private static var testFeed: String? {
        guard LoginItem.isTestCopy, let s = Prefs.d.string(forKey: "updateFeedURL"), URL(string: s)?.scheme != nil else { return nil }
        return s
    }

    /// Something of Desk's is open that a restart would close.
    var busy: () -> Bool = { false }
    private var waiting: (version: String, install: () -> Void)?
    private var idleTimer: Timer?
    static let idleNeeded = 300.0

    var automatic: Bool {
        get { started ? controller.updater.automaticallyDownloadsUpdates : false }
        set {
            controller.updater.automaticallyDownloadsUpdates = newValue
            Log.write("updates: install by themselves \(newValue ? "on" : "off")")
        }
    }

    /// Seconds since the last key, click, move or scroll on this Mac.
    static var idle: Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    private func installWhenIdle() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let w = self.waiting, self.automatic, Prefs.setupDone, !self.busy(), Self.idle >= Self.idleNeeded else { return }
                Log.write("updates: nobody has used the Mac for \(Int(Self.idle)) s, installing \(w.version)")
                Prefs.d.set(Date().timeIntervalSince1970, forKey: "quietRestart")
                self.idleTimer?.invalidate(); self.idleTimer = nil
                w.install()
            }
        }
    }

    /// Whether this start follows an update that installed itself.
    static func restartedQuietly() -> Bool {
        let at = Prefs.d.double(forKey: "quietRestart")
        Prefs.d.removeObject(forKey: "quietRestart")
        return at > 0 && Date().timeIntervalSince1970 - at < 300
    }

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    }

    func start() {
        if LoginItem.isTestCopy && Self.testFeed == nil {
            Log.write("updates: test copy without updateFeedURL, off")
            return
        }
        do {
            try controller.updater.start()
            started = true
            let u = controller.updater
            Log.write("updates: on, feed \(Self.testFeed ?? u.feedURL?.absoluteString ?? "?"), automatic checks \(u.automaticallyChecksForUpdates ? "on" : "off") every \(Int(u.updateCheckInterval / 3600)) h, last check \(u.lastUpdateCheckDate.map { "\($0)" } ?? "never")")
        } catch {
            Log.write("updates: Sparkle did not start: \(error.localizedDescription)")
            return
        }
        if LoginItem.isTestCopy && Prefs.d.bool(forKey: "updateCheckNow") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                Log.write("updates: test check in the background")
                self?.controller.updater.checkForUpdatesInBackground()
            }
        }
    }

    var canCheck: Bool { started && controller.updater.canCheckForUpdates }

    func checkNow() {
        guard started else { Log.write("updates: check asked, updater off"); return }
        Log.write("updates: check from the menu")
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    // MARK: SPUUpdaterDelegate

    nonisolated func feedURLString(for updater: SPUUpdater) -> String? {
        MainActor.assumeIsolated { Self.testFeed }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let v = item.displayVersionString
        let b = item.versionString
        MainActor.assumeIsolated { Log.write("updates: found \(v) (\(b))") }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        let reason = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey].map { "\($0)" } ?? ""
        MainActor.assumeIsolated { Log.write("updates: none newer \(reason)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, didDownloadUpdate item: SUAppcastItem) {
        let v = item.displayVersionString
        MainActor.assumeIsolated { Log.write("updates: downloaded \(v)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, didExtractUpdate item: SUAppcastItem) {
        let v = item.displayVersionString
        MainActor.assumeIsolated { Log.write("updates: extracted \(v)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        let v = item.displayVersionString
        MainActor.assumeIsolated { Log.write("updates: installing \(v)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        let v = item.displayVersionString
        return MainActor.assumeIsolated {
            guard LoginItem.isTestCopy && Prefs.d.bool(forKey: "updateInstallNow") else {
                Log.write("updates: \(v) is ready, installs when the Mac is not in use or Desk quits")
                self.waiting = (v, immediateInstallHandler)
                self.installWhenIdle()
                return true
            }
            Log.write("updates: test install of \(v) now")
            immediateInstallHandler()
            return true
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        let e = error as NSError
        MainActor.assumeIsolated { Log.write("updates: stopped, \(e.domain) \(e.code) \(e.localizedDescription)") }
    }

    // MARK: SPUStandardUserDriverDelegate

    /// Desk lives in the menu bar: a scheduled update's window is brought
    /// to the front by Desk itself, so it is not left behind other apps.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        let user = state.userInitiated
        MainActor.assumeIsolated {
            if handleShowingUpdate && !user { NSApp.activate() }
        }
    }
}
