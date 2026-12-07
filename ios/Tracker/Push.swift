import UIKit
import UserNotifications

/// Push through Apple. Once notifications are allowed the app asks Apple for
/// its device token (on every launch and return, since a token can change)
/// and hands it to the page (`apnsToken`), which registers it with the server
/// for whoever is signed in. The server sends everything but reminders this
/// way; reminders stay the phone's own (Reminders), to the minute and offline.
final class Push {
    static let shared = Push()

    /// Builds run from Xcode reach Apple's sandbox; TestFlight and App Store
    /// builds reach production. A token is only good for its own one.
    #if DEBUG
    static let env = "sandbox"
    #else
    static let env = "production"
    #endif

    private(set) var token: String?
    var onToken: ((String) -> Void)?

    func registerIfAllowed() {
        Task {
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional || status == .ephemeral else { return }
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    func received(_ deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        token = hex
        onToken?(hex)
    }
}
