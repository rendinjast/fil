import Foundation
import Testing

@testable import FilCore

@Test func codeChallengeMatchesTheRFCExample() {
    // RFC 7636, appendix B.
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    #expect(PKCE.challenge(for: verifier) == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
}

@Test func generatesValuesLichessAccepts() {
    let pkce = PKCE()
    let unreserved = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")

    // Lichess rejects a code verifier shorter than 43 characters.
    #expect(pkce.verifier.count >= 43)
    #expect(pkce.state.count >= 43)
    #expect(pkce.verifier.allSatisfy { unreserved.contains($0) })
    #expect(pkce.challenge == PKCE.challenge(for: pkce.verifier))
    #expect(!pkce.challenge.contains("="))
    #expect(pkce != PKCE())
}

@Test func authorizeURLCarriesThePKCEParameters() throws {
    let redirectURI = URL(string: "http://127.0.0.1:54321/")!

    let url = LichessClient.authorizeURL(
        clientID: "ee.erfan.fil",
        redirectURI: redirectURI,
        challenge: "challenge-value",
        state: "state-value",
        scopes: ["board:play", "puzzle:read"]
    )

    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(components.host == "lichess.org")
    #expect(components.path == "/oauth")

    let items = Dictionary(
        uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
    )
    #expect(items["response_type"] == "code")
    #expect(items["client_id"] == "ee.erfan.fil")
    #expect(items["redirect_uri"] == redirectURI.absoluteString)
    #expect(items["code_challenge_method"] == "S256")
    #expect(items["code_challenge"] == "challenge-value")
    #expect(items["scope"] == "board:play puzzle:read")
    #expect(items["state"] == "state-value")
}

@Test func exchangesTheCodeForAToken() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(recorder: recorder) { request in
        stubResponse(200, #"{"token_type":"Bearer","access_token":"lip_token","expires_in":31536000}"#, for: request)
    }
    let client = LichessClient(transport: transport)
    let redirectURI = URL(string: "http://127.0.0.1:5000/")!

    let token = try await client.exchangeCode(
        "liu_code",
        verifier: "verifier",
        redirectURI: redirectURI,
        clientID: "client"
    )

    #expect(token == "lip_token")

    let request = try #require(recorder.requests.first)
    #expect(request.httpMethod == "POST")
    #expect(request.url?.path == "/api/token")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")

    let body = try #require(request.httpBody)
    let fields = Dictionary(
        uniqueKeysWithValues: String(decoding: body, as: UTF8.self)
            .split(separator: "&")
            .map { pair -> (String, String) in
                let parts = pair.split(separator: "=", maxSplits: 1)
                return (String(parts[0]), String(parts.count > 1 ? parts[1] : ""))
            }
    )
    #expect(fields["grant_type"] == "authorization_code")
    #expect(fields["code"] == "liu_code")
    #expect(fields["code_verifier"] == "verifier")
    #expect(fields["client_id"] == "client")
    #expect(fields["redirect_uri"]?.removingPercentEncoding == redirectURI.absoluteString)
}

@Test func surfacesTheReasonLichessRefusedTheCode() async throws {
    let transport = StubTransport { request in
        stubResponse(
            400,
            #"{"error":"invalid_grant","error_description":"hash of code_verifier does not match code_challenge"}"#,
            for: request
        )
    }
    let client = LichessClient(transport: transport)

    do {
        _ = try await client.exchangeCode(
            "liu_code",
            verifier: "verifier",
            redirectURI: URL(string: "http://127.0.0.1:5000/")!,
            clientID: "client"
        )
        Issue.record("Expected the exchange to fail")
    } catch let failure as LichessClient.Failure {
        #expect(failure.errorDescription?.contains("code_verifier") == true)
    }
}

@Test func fetchesTheAccountWithTheToken() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(recorder: recorder) { request in
        stubResponse(200, #"{"id":"abc123","username":"thibault","perfs":{}}"#, for: request)
    }
    let client = LichessClient(transport: transport)

    let account = try await client.account(token: "lip_token")

    #expect(account.id == "abc123")
    #expect(account.username == "thibault")

    let request = try #require(recorder.requests.first)
    #expect(request.url?.path == "/api/account")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_token")
}

@Test func revokesTheToken() async throws {
    let recorder = RequestRecorder()
    let transport = StubTransport(recorder: recorder) { request in
        stubResponse(204, "", for: request)
    }
    let client = LichessClient(transport: transport)

    try await client.revoke(token: "lip_token")

    let request = try #require(recorder.requests.first)
    #expect(request.httpMethod == "DELETE")
    #expect(request.url?.path == "/api/token")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer lip_token")
}
