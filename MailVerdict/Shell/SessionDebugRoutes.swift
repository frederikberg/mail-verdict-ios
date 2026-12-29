#if DEBUG

    import Foundation
    import MailVerdictKit

    /// `POST /session/sign-in`, `POST /session/set-up`, `GET /session/state` and `POST /session/home`, for a walk against a
    /// real server (`Tooling/walk/`); each answers 404 unless the app was launched with `-MVWalk`.
    ///
    /// The sign-in is the app's own: the sign-in coordinator reads the server's sign-in config,
    /// discovers the provider, sends the authorization request with PKCE and state, checks the
    /// callback and exchanges the code, and `AppEnvironment.signIn` stores the tokens and connects,
    /// exactly as after the sheet. Only the sheet itself is replaced: the authorize page of the
    /// development issuer (mail-verdict's `tests/setup/auth.py`) is fetched and its
    /// "Sign in as <user>" link followed, the link a person taps there.
    ///
    ///     curl -X POST 127.0.0.1:8765/session/sign-in \
    ///       -d '{"backendURL":"http://127.0.0.1:18310","user":"owner"}'
    ///     curl -X POST 127.0.0.1:8765/session/set-up
    ///     curl 127.0.0.1:8765/session/state
    ///     curl -X POST 127.0.0.1:8765/session/home
    enum SessionDebugRoutes {
        static func register(_ router: inout DebugRouter) {
            router.register("GET", "/session/state") { _ in
                guard MVWalkLaunch.isEnabled() else { return notAWalk }
                return .encoding(DispatchQueue.main.sync { MainActor.assumeIsolated { SessionDebugState.snapshot() } })
            }
            router.register("POST", "/session/sign-in") { request in
                guard MVWalkLaunch.isEnabled() else { return notAWalk }
                guard let body = try? JSONDecoder().decode(SignInRequest.self, from: request.body) else {
                    return .message(#"the body is {"backendURL": "...", "user": "owner"}"#, status: 400)
                }
                DispatchQueue.main.sync { MainActor.assumeIsolated { SessionDebugState.startSignIn(body) } }
                return .message("signing in; /session/state reports the outcome")
            }
            // A person who is new gets a Mail Key to keep, which the walk has nowhere to keep: it goes on
            // as though the PDF had been saved.
            router.register("POST", "/session/set-up") { _ in
                guard MVWalkLaunch.isEnabled() else { return notAWalk }
                let isDone = DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        guard let setup = AppEnvironment.shared.deviceSetup else {
                            return AppEnvironment.shared.connection != nil
                        }
                        setup.savedAsPDF()
                        Task { await setup.finishWithMailKey() }
                        return false
                    }
                }
                return .message(isDone ? "set up" : "still at the set-up; ask again", status: isDone ? 200 : 409)
            }
            // Back to the area's root, so each step of a walk starts where a person would start it
            // and one step's leftover screen never becomes the next step's.
            router.register("POST", "/session/home") { _ in
                guard MVWalkLaunch.isEnabled() else { return notAWalk }
                DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        AppEnvironment.shared.presentedCompose = nil
                        AppEnvironment.shared.navigationPath = []
                    }
                }
                return .message("home")
            }
        }

        private static let notAWalk = DebugRouter.Response.message(
            "only in a walk launch (-MVWalk)", status: 404)
    }

    struct SignInRequest: Decodable, Sendable {
        let backendURL: String
        /// The label of the development issuer's link: `owner` or `second`.
        let user: String
    }

    @MainActor
    enum SessionDebugState {
        /// `idle`, `running`, `signed-in`, or `failed: <why>`.
        private static var signIn = "idle"

        static func startSignIn(_ request: SignInRequest) {
            signIn = "running"
            Task { @MainActor in
                let coordinator = OidcSignInCoordinator()
                coordinator.debugBrowser = { url in try await followIssuerLink(url, user: request.user) }
                do {
                    switch try await coordinator.signIn(backendURL: request.backendURL) {
                    case .signedIn(let tokens):
                        signIn =
                            AppEnvironment.shared.signIn(backendURL: request.backendURL, tokens: tokens)
                            ? "signed-in" : "failed: the app did not keep the sign-in"
                    case .cancelled:
                        signIn = "failed: cancelled"
                    }
                } catch let failure as OidcSignInCoordinator.Failure {
                    signIn = "failed: \(failure.message)"
                } catch {
                    signIn = "failed: \(error)"
                }
            }
        }

        /// The redirect the development issuer's authorize page links for `user`.
        private static func followIssuerLink(_ url: URL, user: String) async throws -> URL? {
            let (data, _) = try await URLSession.shared.data(from: url)
            let page = String(decoding: data, as: UTF8.self)
            let pattern = #"href="([^"]*)"[^>]*>Sign in as "# + NSRegularExpression.escapedPattern(for: user) + "<"
            guard
                let match = try NSRegularExpression(pattern: pattern).firstMatch(
                    in: page, range: NSRange(page.startIndex..., in: page)),
                let range = Range(match.range(at: 1), in: page),
                let callback = URL(string: page[range].replacingOccurrences(of: "&amp;", with: "&"))
            else {
                throw OidcSignInCoordinator.Failure(message: "the authorize page offers no link for \(user)")
            }
            return callback
        }

        static func snapshot() -> SessionSnapshot {
            let environment = AppEnvironment.shared
            return SessionSnapshot(
                gate: String(describing: environment.router.gate),
                connected: environment.connection != nil,
                backendURL: environment.backendURL,
                lastAuthFailure: environment.lastAuthFailure,
                signIn: signIn,
                credential: MVKeychainCredentialStore.walkCredentialReport())
        }
    }

    struct SessionSnapshot: Encodable {
        let gate: String
        let connected: Bool
        let backendURL: String
        let lastAuthFailure: String?
        let signIn: String
        let credential: MVKeychainCredentialStore.WalkCredentialReport
    }

#endif
