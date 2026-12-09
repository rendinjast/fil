import Foundation
import Observation

/// The Lichess login: authorize in the browser, keep the token in the keychain, expose the account.
@MainActor
@Observable
public final class AccountSession {
    public enum State: Equatable {
        case disconnected
        case connecting
        case connected(LichessClient.Account)
        case failed(String)
    }

    public private(set) var state: State = .disconnected
    /// The access token, kept in memory for the duration of the app run.
    public private(set) var token: String?
    /// Whether the keychain has been read. Until it has, even a stored login looks like no login.
    public private(set) var hasRestored = false

    public var username: String? {
        if case .connected(let account) = state { return account.username }
        return nil
    }

    public var userID: String? {
        if case .connected(let account) = state { return account.id }
        return nil
    }

    private let client: LichessClient
    private let store: any TokenStore
    private let listener: any RedirectListener
    private let openURL: @MainActor @Sendable (URL) -> Void
    private let clientID: String
    private let scopes: [String]
    private let redirectTimeout: Duration

    /// The running login, so it can be cancelled and so tests can wait for it.
    var flowTask: Task<Void, Never>?

    public init(
        client: LichessClient = LichessClient(),
        store: any TokenStore = KeychainTokenStore(),
        listener: any RedirectListener = LoopbackRedirectListener(),
        clientID: String = "ee.erfan.fil",
        scopes: [String] = ["board:play", "puzzle:read", "puzzle:write", "challenge:read", "challenge:write"],
        redirectTimeout: Duration = .seconds(300),
        openURL: @escaping @MainActor @Sendable (URL) -> Void
    ) {
        self.client = client
        self.store = store
        self.listener = listener
        self.clientID = clientID
        self.scopes = scopes
        self.redirectTimeout = redirectTimeout
        self.openURL = openURL
    }

    /// Picks up a stored token, if it still works. A connected account is left alone.
    public func restore() async {
        if case .connected = state {
            hasRestored = true
            return
        }

        defer { hasRestored = true }

        guard let token = storedToken() else {
            state = .disconnected
            return
        }
        self.token = token

        do {
            state = .connected(try await client.account(token: token))
        } catch LichessClient.Failure.unexpectedStatus(401), LichessClient.Failure.unexpectedStatus(403) {
            try? store.delete()
            self.token = nil
            state = .disconnected
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Opens Lichess in the browser and waits for the redirect back to this app.
    public func connect() {
        switch state {
        case .disconnected, .failed:
            break
        case .connecting, .connected:
            return
        }

        state = .connecting
        flowTask = Task { await runFlow() }
    }

    public func cancel() {
        flowTask?.cancel()
        flowTask = nil
        state = .disconnected
        releaseListener()
    }

    /// Revokes the token on Lichess and removes it from the keychain.
    public func disconnect() async {
        flowTask?.cancel()
        flowTask = nil
        releaseListener()

        if let token = storedToken() {
            try? await client.revoke(token: token)
        }
        try? store.delete()
        self.token = nil
        state = .disconnected
    }

    private func runFlow() async {
        do {
            try await authorizeAndConnect()
        } catch is CancellationError {
            state = .disconnected
        } catch RedirectListenerError.cancelled {
            state = .disconnected
        } catch {
            state = .failed(error.localizedDescription)
        }

        // Close the loopback port before the flow is done, whatever the outcome.
        await listener.stop()
    }

    private func authorizeAndConnect() async throws {
        let redirectURI = try await listener.start()
        let pkce = PKCE()
        openURL(
            LichessClient.authorizeURL(
                clientID: clientID,
                redirectURI: redirectURI,
                challenge: pkce.challenge,
                state: pkce.state,
                scopes: scopes
            )
        )

        let redirect = try await listener.waitForRedirect(timeout: redirectTimeout)

        if let error = redirect.error {
            state = .failed("Lichess refused the login: \(error).")
            return
        }
        guard let code = redirect.code else {
            state = .failed("Lichess did not send an authorization code.")
            return
        }
        guard redirect.state == pkce.state else {
            state = .failed("The redirect did not match this login request.")
            return
        }

        let token = try await client.exchangeCode(
            code,
            verifier: pkce.verifier,
            redirectURI: redirectURI,
            clientID: clientID
        )
        guard !Task.isCancelled else { throw CancellationError() }
        let account = try await client.account(token: token)
        guard !Task.isCancelled else {
            state = .disconnected
            return
        }
        try store.write(token)
        self.token = token
        state = .connected(account)
    }

    private func storedToken() -> String? {
        (try? store.read()) ?? nil
    }

    private func releaseListener() {
        let listener = self.listener
        Task { await listener.stop() }
    }
}
