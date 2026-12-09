import Foundation
import Network

/// What Lichess sent back on the redirect.
public struct RedirectResult: Sendable, Equatable {
    public let code: String?
    public let state: String?
    public let error: String?

    public init(code: String?, state: String?, error: String?) {
        self.code = code
        self.state = state
        self.error = error
    }
}

public enum RedirectListenerError: LocalizedError, Sendable, Equatable {
    case cancelled
    case noPort
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .cancelled: "The login was cancelled."
        case .noPort: "No local port was available for the login."
        case .timedOut: "The login timed out."
        }
    }
}

/// Receives the browser redirect that ends an authorization request.
public protocol RedirectListener: Sendable {
    /// Starts listening on loopback and returns the redirect URI to give Lichess.
    func start() async throws -> URL
    /// Waits for the redirect, then stops listening. Gives up after `timeout`.
    func waitForRedirect(timeout: Duration) async throws -> RedirectResult
    func stop() async
}

/// A one-shot HTTP listener on the IPv4 loopback address.
///
/// All mutable state is confined to `queue`, which is why this is `@unchecked Sendable`.
public final class LoopbackRedirectListener: RedirectListener, @unchecked Sendable {
    private let queue = DispatchQueue(label: "ee.erfan.fil.oauth.loopback")
    private var listener: NWListener?
    private var startContinuation: CheckedContinuation<URL, Error>?
    private var redirectContinuation: CheckedContinuation<RedirectResult, Error>?
    private var pendingResult: RedirectResult?
    private var pendingFailure: Error?

    public init() {}

    public func start() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let parameters = NWParameters.tcp
                    parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)

                    let listener = try NWListener(using: parameters)
                    self.listener = listener
                    self.startContinuation = continuation

                    listener.newConnectionHandler = { [weak self] connection in
                        guard let self else { return }
                        self.queue.async { self.accept(connection) }
                    }
                    listener.stateUpdateHandler = { [weak self] state in
                        guard let self else { return }
                        self.queue.async { self.handle(state) }
                    }
                    listener.start(queue: self.queue)
                } catch {
                    self.startContinuation = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func waitForRedirect(timeout: Duration) async throws -> RedirectResult {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if let result = self.pendingResult {
                    self.pendingResult = nil
                    continuation.resume(returning: result)
                    return
                }

                if let failure = self.pendingFailure {
                    self.pendingFailure = nil
                    continuation.resume(throwing: failure)
                    return
                }

                self.redirectContinuation = continuation
                let seconds = Double(timeout.components.seconds)
                    + Double(timeout.components.attoseconds) / 1_000_000_000_000_000_000
                self.queue.asyncAfter(deadline: .now() + seconds) { [weak self] in
                    self?.expire()
                }
            }
        }
    }

    public func stop() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.stopListening()
                if let pending = self.redirectContinuation {
                    self.redirectContinuation = nil
                    pending.resume(throwing: RedirectListenerError.cancelled)
                }
                continuation.resume()
            }
        }
    }

    // MARK: - Listener state

    private func handle(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard let continuation = startContinuation else { return }
            startContinuation = nil

            guard let port = listener?.port?.rawValue, let url = URL(string: "http://127.0.0.1:\(port)/") else {
                stopListening()
                continuation.resume(throwing: RedirectListenerError.noPort)
                return
            }
            continuation.resume(returning: url)

        case .failed(let error):
            stopListening()
            if let continuation = startContinuation {
                startContinuation = nil
                continuation.resume(throwing: error)
            }
            if let pending = redirectContinuation {
                redirectContinuation = nil
                pending.resume(throwing: error)
            } else {
                pendingFailure = error
            }

        default:
            break
        }
    }

    private func expire() {
        guard let continuation = redirectContinuation else { return }
        redirectContinuation = nil
        stopListening()
        continuation.resume(throwing: RedirectListenerError.timedOut)
    }

    private func stopListening() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - Connection handling

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(from: connection, buffer: Data())
    }

    private func receive(from connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else { return }

            self.queue.async {
                var buffer = buffer
                if let data { buffer.append(data) }

                if let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                    let head = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
                    self.respond(to: connection, with: Self.parse(head))
                } else if isComplete || error != nil {
                    connection.cancel()
                } else {
                    self.receive(from: connection, buffer: buffer)
                }
            }
        }
    }

    private func respond(to connection: NWConnection, with result: RedirectResult) {
        let body = """
        <!doctype html><html><head><meta charset="utf-8"><title>Fil</title></head>\
        <body style="font-family:system-ui;padding:2rem"><h1>Fil is connected</h1>\
        <p>You can close this tab.</p></body></html>
        """
        let head = """
        HTTP/1.1 200 OK\r
        Content-Type: text/html; charset=utf-8\r
        Content-Length: \(body.utf8.count)\r
        Connection: close\r
        \r

        """

        connection.send(content: Data((head + body).utf8), completion: .contentProcessed { [weak self] _ in
            connection.cancel()
            guard let self else { return }
            self.queue.async { self.finish(with: result) }
        })
    }

    private func finish(with result: RedirectResult) {
        stopListening()

        if let continuation = redirectContinuation {
            redirectContinuation = nil
            continuation.resume(returning: result)
        } else {
            pendingResult = result
        }
    }

    /// Reads `code`, `state` and `error` out of the request line of a `GET /?…` request.
    static func parse(_ head: String) -> RedirectResult {
        guard let requestLine = head.split(separator: "\r\n").first,
              let target = requestLine.split(separator: " ").dropFirst().first,
              let components = URLComponents(string: String(target))
        else {
            return RedirectResult(code: nil, state: nil, error: nil)
        }

        let items = components.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        return RedirectResult(code: value("code"), state: value("state"), error: value("error"))
    }
}
