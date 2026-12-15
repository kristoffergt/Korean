import AuthenticationServices
import UIKit

/// Signing in with Google in the system's sign-in sheet (Google refuses its
/// sign-in inside an app's web view). The sheet ends on the site's
/// app-auth.html, which passes everything Supabase gave it on to
/// kristoffergt://auth; that closes the sheet and hands the address back here.
final class AuthSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// `completion` gets the kristoffergt://auth address, or nil when the
    /// reader closed the sheet.
    func start(url: URL, completion: @escaping (URL?) -> Void) {
        session?.cancel()
        let session = ASWebAuthenticationSession(url: url, callback: .customScheme(AppConfig.scheme)) { callback, _ in
            DispatchQueue.main.async { completion(callback) }
        }
        session.presentationContextProvider = self
        // Safari's own sign-ins (a Google account already signed in) count.
        session.prefersEphemeralWebBrowserSession = false
        self.session = session
        if !session.start() { completion(nil) }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        Presenter.window ?? ASPresentationAnchor()
    }
}

/// Sign in with Apple, asked of the system itself (its own sheet, with Face
/// ID). The page makes the nonce, keeps the raw one and sends its SHA-256,
/// which Apple signs into the identity token; the token goes back to the page,
/// which hands it to Supabase. Needs the Sign in with Apple capability
/// (Tracker.entitlements) on the App ID com.kristoffergt.tracker.
final class AppleSignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var controller: ASAuthorizationController?
    private var completion: (([String: Any]) -> Void)?

    /// `completion` gets `token` and `code` (and `name` the first time someone
    /// chooses this app; Apple never sends it again), or `error`: "canceled" when the
    /// reader closed the sheet.
    func start(nonce: String, completion: @escaping ([String: Any]) -> Void) {
        finish(["error": "canceled"])   // an earlier sheet that never answered
        self.completion = completion
        let request = ASAuthorizationAppleIDProvider().createRequest()
        request.requestedScopes = [.fullName, .email]
        request.nonce = nonce
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        controller.performRequests()
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let data = credential.identityToken,
              let token = String(data: data, encoding: .utf8) else {
            finish(["error": "failed"])
            return
        }
        var answer: [String: Any] = ["token": token]
        // The one-time code: the page hands it to the apple-token function,
        // which keeps what it needs to revoke this sign-in if the account is
        // deleted (App Review 5.1.1(v)).
        if let codeData = credential.authorizationCode, let code = String(data: codeData, encoding: .utf8) {
            answer["code"] = code
        }
        if let parts = credential.fullName {
            let name = PersonNameComponentsFormatter.localizedString(from: parts, style: .default)
            if !name.isEmpty { answer["name"] = name }
        }
        finish(answer)
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        let canceled = (error as? ASAuthorizationError)?.code == .canceled
        finish(["error": canceled ? "canceled" : "failed"])
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        Presenter.window ?? ASPresentationAnchor()
    }

    private func finish(_ answer: [String: Any]) {
        let done = completion
        completion = nil
        controller = nil
        done?(answer)
    }
}
