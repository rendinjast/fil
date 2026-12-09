import Foundation
import Testing

@testable import FilCore

private let redirectURI = URL(string: "http://127.0.0.1:51234/")!

/// Answers the token and account calls the way Lichess would.
private func lichessStub(
    recorder: RequestRecorder = RequestRecorder(),
    tokenStatus: Int = 200,
    accountStatus: Int = 200
) -> StubTransport {
    StubTransport(recorder: recorder) { request in
        switch request.url?.path {
        case "/api/token":
            if request.httpMethod == "DELETE" {
                return stubResponse(204, "", for: request)
            }
            return tokenStatus == 200
                ? stubResponse(200, #"{"token_type":"Bearer","access_token":"lip_new","expires_in":31536000}"#, for: request)
                : stubResponse(400, #"{"error":"invalid_grant","error_description":"authorization code invalid, expired or consumed"}"#, for: request)

        case "/api/account":
            return accountStatus == 200
                ? stubResponse(200, #"{"id":"abc123","username":"thibault"}"#, for: request)
                : stubResponse(accountStatus, "", for: request)

        default:
            return stubResponse(404, "", for: request)
        }
    }
}

@MainActor
private func makeSession(
    transport: StubTransport,
    store: InMemoryTokenStore = InMemoryTokenStore(),
    box: FlowBox = FlowBox(),
    redirect: RedirectResult? = nil,
    echoState: Bool = true
) -> AccountSession {
    AccountSession(
        client: LichessClient(transport: transport),
        store: store,
        listener: StubRedirectListener(redirectURI: redirectURI, box: box),
        redirectTimeout: .seconds(5),
        openURL: { url in
            box.open(url)

            if let redirect {
                box.setRedirect(redirect)
            } else if echoState {
                let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?
                    .first { $0.name == "state" }?
                    .value
                box.setRedirect(RedirectResult(code: "liu_code", state: state, error: nil))
            } else {
                box.setRedirect(RedirectResult(code: "liu_code", state: "someone-elses-state", error: nil))
            }
        }
    )
}

@MainActor
@Test func connectsAndShowsTheUsername() async throws {
    let recorder = RequestRecorder()
    let store = InMemoryTokenStore()
    let box = FlowBox()
    let session = makeSession(transport: lichessStub(recorder: recorder), store: store, box: box)

    session.connect()
    await session.flowTask?.value

    #expect(session.state == .connected(LichessClient.Account(id: "abc123", username: "thibault")))
    #expect(session.token == "lip_new")
    #expect(session.username == "thibault")
    #expect(store.current == "lip_new")
    #expect(box.openedURL?.host == "lichess.org")
    #expect(box.stops >= 1)

    let exchange = try #require(recorder.requests.first { $0.httpMethod == "POST" })
    #expect(exchange.url?.path == "/api/token")
}

@MainActor
@Test func refusesARedirectWithTheWrongState() async throws {
    let store = InMemoryTokenStore()
    let session = makeSession(transport: lichessStub(), store: store, echoState: false)

    session.connect()
    await session.flowTask?.value

    if case .failed(let reason) = session.state {
        #expect(reason.contains("did not match"))
    } else {
        Issue.record("Expected a failure, got \(session.state)")
    }
    #expect(store.current == nil)
}

@MainActor
@Test func reportsADeclinedLogin() async throws {
    let store = InMemoryTokenStore()
    let session = makeSession(
        transport: lichessStub(),
        store: store,
        redirect: RedirectResult(code: nil, state: nil, error: "access_denied")
    )

    session.connect()
    await session.flowTask?.value

    if case .failed(let reason) = session.state {
        #expect(reason.contains("access_denied"))
    } else {
        Issue.record("Expected a failure, got \(session.state)")
    }
    #expect(store.current == nil)
}

@MainActor
@Test func keepsTheTokenOutOfTheStoreWhenTheExchangeFails() async throws {
    let store = InMemoryTokenStore()
    let session = makeSession(transport: lichessStub(tokenStatus: 400), store: store)

    session.connect()
    await session.flowTask?.value

    if case .failed(let reason) = session.state {
        #expect(reason.contains("authorization code invalid"))
    } else {
        Issue.record("Expected a failure, got \(session.state)")
    }
    #expect(store.current == nil)
    #expect(store.writes == 0)
}

@MainActor
@Test func restoresAStoredToken() async throws {
    let store = InMemoryTokenStore(token: "lip_stored")
    let session = makeSession(transport: lichessStub(), store: store)

    await session.restore()

    #expect(session.state == .connected(LichessClient.Account(id: "abc123", username: "thibault")))
}

@MainActor
@Test func dropsAStoredTokenLichessNoLongerAccepts() async throws {
    let store = InMemoryTokenStore(token: "lip_stored")
    let session = makeSession(transport: lichessStub(accountStatus: 401), store: store)

    await session.restore()

    #expect(session.state == .disconnected)
    #expect(store.current == nil)
}

@MainActor
@Test func disconnectRevokesAndRemovesTheToken() async throws {
    let recorder = RequestRecorder()
    let store = InMemoryTokenStore(token: "lip_stored")
    let session = makeSession(transport: lichessStub(recorder: recorder), store: store)

    await session.disconnect()

    #expect(session.state == .disconnected)
    #expect(session.token == nil)
    #expect(store.current == nil)

    let revoke = try #require(recorder.requests.first { $0.httpMethod == "DELETE" })
    #expect(revoke.value(forHTTPHeaderField: "Authorization") == "Bearer lip_stored")
}

@MainActor
@Test func cancelStopsTheFlowAndLeavesNothingStored() async throws {
    let store = InMemoryTokenStore()
    let listener = BlockingRedirectListener(redirectURI: redirectURI)
    let session = AccountSession(
        client: LichessClient(transport: lichessStub()),
        store: store,
        listener: listener,
        redirectTimeout: .seconds(5),
        openURL: { _ in }
    )

    session.connect()
    let flow = session.flowTask
    try await Task.sleep(for: .milliseconds(50))
    #expect(session.state == .connecting)

    session.cancel()
    await flow?.value

    #expect(session.state == .disconnected)
    #expect(store.current == nil)
    #expect(listener.stops >= 1)
}
