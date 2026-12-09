import Foundation
import Testing

@testable import FilCore

@Test func parsesTheRedirectRequestLine() {
    let result = LoopbackRedirectListener.parse("GET /?code=liu_1&state=s1 HTTP/1.1\r\nHost: 127.0.0.1\r\n")

    #expect(result == RedirectResult(code: "liu_1", state: "s1", error: nil))
}

@Test func loopbackListenerCapturesTheRedirect() async throws {
    let listener = LoopbackRedirectListener()
    let redirectURI = try await listener.start()

    #expect(redirectURI.scheme == "http")
    #expect(redirectURI.host == "127.0.0.1")

    async let redirect = listener.waitForRedirect(timeout: .seconds(5))

    var components = try #require(URLComponents(url: redirectURI, resolvingAgainstBaseURL: false))
    components.queryItems = [
        URLQueryItem(name: "code", value: "liu_abc"),
        URLQueryItem(name: "state", value: "state-123")
    ]
    let (data, response) = try await URLSession.shared.data(from: try #require(components.url))
    let page = String(decoding: data, as: UTF8.self)

    #expect((response as? HTTPURLResponse)?.statusCode == 200)
    #expect(page.contains("Fil is connected"))

    let result = try await redirect
    #expect(result.code == "liu_abc")
    #expect(result.state == "state-123")
    #expect(result.error == nil)
}

@Test func loopbackListenerCapturesADecline() async throws {
    let listener = LoopbackRedirectListener()
    let redirectURI = try await listener.start()

    async let redirect = listener.waitForRedirect(timeout: .seconds(5))

    var components = try #require(URLComponents(url: redirectURI, resolvingAgainstBaseURL: false))
    components.queryItems = [URLQueryItem(name: "error", value: "access_denied")]
    _ = try await URLSession.shared.data(from: try #require(components.url))

    let result = try await redirect
    #expect(result.error == "access_denied")
    #expect(result.code == nil)
}

@Test func stoppingTheListenerReleasesTheWait() async throws {
    let listener = LoopbackRedirectListener()
    _ = try await listener.start()

    async let redirect = listener.waitForRedirect(timeout: .seconds(5))
    try await Task.sleep(for: .milliseconds(50))
    await listener.stop()

    do {
        _ = try await redirect
        Issue.record("Expected the wait to be released")
    } catch let error as RedirectListenerError {
        #expect(error == .cancelled)
    }
}

@Test func theListenerGivesUpAfterTheTimeout() async throws {
    let listener = LoopbackRedirectListener()
    _ = try await listener.start()

    do {
        _ = try await listener.waitForRedirect(timeout: .milliseconds(100))
        Issue.record("Expected a timeout")
    } catch let error as RedirectListenerError {
        #expect(error == .timedOut)
    }
}
