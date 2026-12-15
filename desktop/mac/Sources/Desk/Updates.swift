import AppKit
import Sparkle

/// Updates through Sparkle 2: once a day Desk reads the feed in Info.plist
/// (SUFeedURL, kristoffergt.com/desk/appcast.xml), and a newer version signed
/// with the EdDSA key (SUPublicEDKey) is offered in Sparkle's own window,
/// which asks before it installs. "Check for updates..." in the menu does
/// the same at once.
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
        MainActor.assumeIsolated { Log.write("updates: extracted and verified \(v)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        let v = item.displayVersionString
        MainActor.assumeIsolated { Log.write("updates: installing \(v)") }
    }

    nonisolated func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock immediateInstallHandler: @escaping () -> Void) -> Bool {
        let v = item.displayVersionString
        return MainActor.assumeIsolated {
            guard LoginItem.isTestCopy && Prefs.d.bool(forKey: "updateInstallNow") else {
                Log.write("updates: \(v) installs when Desk quits")
                return false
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
