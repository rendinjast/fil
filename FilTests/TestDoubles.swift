import Foundation

@testable import FilCore

/// The daily puzzle Lichess served on 2026-12-09, kept as a real response fixture.
let dailyPuzzleJSON = """
{
  "game": { "id": "lVdZ7Ji4", "rated": true },
  "puzzle": {
    "id": "DNaRN",
    "rating": 1952,
    "plays": 28095,
    "solution": ["g2g1", "f1g1", "d3d1", "g1h2", "d1h1"],
    "themes": ["endgame", "operaMate", "attraction", "long", "mateIn3", "sacrifice"],
    "fen": "5k2/R2B4/1R1p4/3Pp3/4bp2/3r4/P4Pr1/5K2 b - - 0 1",
    "lastMove": "b2b6",
    "initialPly": 84
  }
}
"""

func dailyPuzzle() throws -> Puzzle {
    try JSONDecoder().decode(PuzzleResponse.self, from: Data(dailyPuzzleJSON.utf8)).puzzle
}

let promotionPuzzle = Puzzle(
    id: "promotion",
    rating: 1000,
    themes: [],
    fen: "8/P6k/8/8/8/8/8/K7 w - - 0 1",
    lastMove: nil,
    solution: ["a7a8q", "h7h6"]
)

/// Long enough for the 450 ms opponent reply to land.
let replyWait = Duration.milliseconds(700)

/// Records the requests a client makes.
final class RequestRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [URLRequest] = []

    var requests: [URLRequest] { lock.withLock { stored } }

    func record(_ request: URLRequest) {
        lock.withLock { stored.append(request) }
    }
}

/// Answers requests from a handler instead of the network.
struct StubTransport: HTTPTransport {
    let recorder: RequestRecorder
    let handler: @Sendable (URLRequest) -> (Data, HTTPURLResponse)
    private let lineHandler: (@Sendable (URLRequest) -> [String])?

    init(
        recorder: RequestRecorder = RequestRecorder(),
        handler: @escaping @Sendable (URLRequest) -> (Data, HTTPURLResponse)
    ) {
        self.recorder = recorder
        self.handler = handler
        self.lineHandler = nil
    }

    init(
        recorder: RequestRecorder = RequestRecorder(),
        lines: @escaping @Sendable (URLRequest) -> [String],
        handler: @escaping @Sendable (URLRequest) -> (Data, HTTPURLResponse)
    ) {
        self.recorder = recorder
        self.handler = handler
        self.lineHandler = lines
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recorder.record(request)
        return handler(request)
    }

    func lines(for request: URLRequest) -> AsyncThrowingStream<String, Error> {
        recorder.record(request)
        let lines = lineHandler?(request) ?? []
        return AsyncThrowingStream { continuation in
            for line in lines { continuation.yield(line) }
            continuation.finish()
        }
    }
}

/// A line stream a test can push into, for the NDJSON endpoints.
final class LineFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncThrowingStream<String, Error>.Continuation?
    private var buffered: [String] = []

    var stream: AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let pending: [String] = lock.withLock {
                self.continuation = continuation
                let pending = buffered
                buffered = []
                return pending
            }
            for line in pending { continuation.yield(line) }
        }
    }

    func send(_ line: String) {
        let continuation: AsyncThrowingStream<String, Error>.Continuation? = lock.withLock {
            if self.continuation == nil { buffered.append(line) }
            return self.continuation
        }
        continuation?.yield(line)
    }

    func finish() {
        let continuation = lock.withLock { self.continuation }
        continuation?.finish()
    }
}

/// Serves streams from `LineFeed`s keyed by path, so a test decides when each line arrives.
struct FeedTransport: HTTPTransport {
    let recorder: RequestRecorder
    let handler: @Sendable (URLRequest) -> (Data, HTTPURLResponse)
    let feeds: [String: LineFeed]

    init(
        recorder: RequestRecorder = RequestRecorder(),
        feeds: [String: LineFeed] = [:],
        handler: @escaping @Sendable (URLRequest) -> (Data, HTTPURLResponse) = { request in
            stubResponse(200, "{}", for: request)
        }
    ) {
        self.recorder = recorder
        self.feeds = feeds
        self.handler = handler
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        recorder.record(request)
        return handler(request)
    }

    func lines(for request: URLRequest) -> AsyncThrowingStream<String, Error> {
        recorder.record(request)
        guard let feed = feeds[request.url?.path ?? ""] else {
            return AsyncThrowingStream { $0.finish() }
        }
        return feed.stream
    }
}

/// The form fields of a request body, percent decoding taken off.
func formFields(_ request: URLRequest) -> [String: String] {
    guard let body = request.httpBody else { return [:] }

    return Dictionary(
        uniqueKeysWithValues: String(decoding: body, as: UTF8.self)
            .split(separator: "&")
            .map { pair -> (String, String) in
                let parts = pair.split(separator: "=", maxSplits: 1)
                let value = parts.count > 1 ? String(parts[1]).removingPercentEncoding ?? "" : ""
                return (String(parts[0]), value)
            }
    )
}

func stubResponse(_ status: Int, _ body: String, for request: URLRequest) -> (Data, HTTPURLResponse) {
    let response = HTTPURLResponse(
        url: request.url ?? URL(string: "https://lichess.org")!,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: ["Content-Type": "application/json"]
    )!
    return (Data(body.utf8), response)
}

/// A token store that keeps everything in memory.
final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private(set) var writes = 0
    private(set) var deletes = 0

    init(token: String? = nil) {
        self.token = token
    }

    var current: String? { lock.withLock { token } }

    func read() throws -> String? { lock.withLock { token } }

    func write(_ newToken: String) throws {
        lock.withLock {
            token = newToken
            writes += 1
        }
    }

    func delete() throws {
        lock.withLock {
            token = nil
            deletes += 1
        }
    }
}

/// Shared state between the stub listener and the `openURL` closure of a login test.
final class FlowBox: @unchecked Sendable {
    private let lock = NSLock()
    private var opened: URL?
    private var redirect: RedirectResult?
    private var stopCount = 0

    var openedURL: URL? { lock.withLock { opened } }
    var stops: Int { lock.withLock { stopCount } }

    func open(_ url: URL) { lock.withLock { opened = url } }
    func setRedirect(_ result: RedirectResult) { lock.withLock { redirect = result } }
    func currentRedirect() -> RedirectResult? { lock.withLock { redirect } }
    func recordStop() { lock.withLock { stopCount += 1 } }
}

/// Answers the redirect immediately with whatever the box holds.
struct StubRedirectListener: RedirectListener {
    let redirectURI: URL
    let box: FlowBox

    func start() async throws -> URL { redirectURI }

    func waitForRedirect(timeout: Duration) async throws -> RedirectResult {
        box.currentRedirect() ?? RedirectResult(code: nil, state: nil, error: "no_result")
    }

    func stop() async { box.recordStop() }
}

/// Never answers the redirect, so a login stays open until it is stopped.
final class BlockingRedirectListener: RedirectListener, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<RedirectResult, Error>?
    private var stopped = false
    private(set) var stops = 0

    let redirectURI: URL

    init(redirectURI: URL) {
        self.redirectURI = redirectURI
    }

    func start() async throws -> URL { redirectURI }

    func waitForRedirect(timeout: Duration) async throws -> RedirectResult {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock {
                if stopped {
                    continuation.resume(throwing: RedirectListenerError.cancelled)
                } else {
                    self.continuation = continuation
                }
            }
        }
    }

    func stop() async {
        let pending: CheckedContinuation<RedirectResult, Error>? = lock.withLock {
            stops += 1
            stopped = true
            let pending = continuation
            continuation = nil
            return pending
        }
        pending?.resume(throwing: RedirectListenerError.cancelled)
    }
}
